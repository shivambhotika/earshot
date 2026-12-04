import Foundation
import CryptoKit
import CoreGraphics
import Darwin

public enum NetworkAddressHelper {
    /// Returns the Mac's primary Wi-Fi IPv4 address (e.g., `192.168.0.8`) so QR codes work reliably on both iOS & Android.
    public static func localWiFiIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallbackIP: String?
        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isRunning = (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp && isRunning && !isLoopback, let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: hostname)
                    let iface = String(cString: current.pointee.ifa_name)
                    if iface == "en0" { return ip }
                    if fallbackIP == nil { fallbackIP = ip }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return fallbackIP
    }
}

public enum PresenceState: String, Codable, Equatable, Sendable {
    case atDesk = "AT DESK"
    case afk = "AFK → PHONE"
}

/// Computes local Mac presence using screen lock, keyboard, mouse movement, AND mouse clicks
/// so walking away with earbuds in or locking the screen reliably hands off to Phone.
public enum PresenceDetector {
    public static func isScreenLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (dict["CGSSessionScreenIsLocked"] as? Bool) == true
    }

    public static func systemIdleSeconds() -> TimeInterval {
        let keyIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        let mouseIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved)
        let clickIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown)
        return min(keyIdle, min(mouseIdle, clickIdle))
    }

    public static func evaluate(
        idleThresholdSeconds: TimeInterval = 120,
        earbudsConnectedToMac: Bool,
        forcePhoneMode: Bool
    ) -> PresenceState {
        if forcePhoneMode || isScreenLocked() { return .afk }
        let idle = systemIdleSeconds()
        // If user hasn't touched Mac for idleThresholdSeconds (even with buds still in range!), hand off to AFK.
        if idle >= idleThresholdSeconds {
            return .afk
        }
        return .atDesk
    }
}

/// Persistent per-install secrets (`0600` chmod) so local agent hooks and Phone Companion authenticate cleanly
/// and the QR code stays stable across app restarts.
public enum PilotSecretStore {
    public static var appSupportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("NothingPilot", isDirectory: true)
    }

    public static var agentTokenURL: URL {
        appSupportDir.appendingPathComponent("agent-token")
    }

    public static var pairingFileURL: URL {
        appSupportDir.appendingPathComponent("pairing.json")
    }

    /// Loads or creates the 256-bit local agent auth token (`chmod 600`), used by local hooks & MCP.
    public static func loadOrCreateAgentToken() -> String {
        let fm = FileManager.default
        try? fm.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
        if let existing = try? String(contentsOf: agentTokenURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           existing.count >= 32 {
            return existing
        }
        let key = SymmetricKey(size: .bits256)
        let token = key.withUnsafeBytes { Data($0).map { String(format: "%02x", $0) }.joined() }
        try? token.write(to: agentTokenURL, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: agentTokenURL.path)
        return token
    }

    /// Loads or creates persistent pairing credentials (stable QR code across launches, refreshed LAN IP).
    public static func loadOrCreatePairing(port: UInt16 = 47321) -> PairingCredentials {
        let fm = FileManager.default
        try? fm.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
        let currentIP = NetworkAddressHelper.localWiFiIPv4() ?? ProcessInfo.processInfo.hostName

        if let data = try? Data(contentsOf: pairingFileURL),
           let saved = try? JSONDecoder().decode(PairingCredentials.self, from: data),
           saved.symmetricKeyBase64.count >= 32 {
            // Keep stable deviceID & key, refresh current Wi-Fi IP
            return PairingCredentials(
                deviceID: saved.deviceID,
                symmetricKeyBase64: saved.symmetricKeyBase64,
                localHost: currentIP,
                port: port,
                relayURL: saved.relayURL
            )
        }

        let fresh = PairingCredentials(localHost: currentIP, port: port)
        if let encoded = try? JSONEncoder().encode(fresh) {
            try? encoded.write(to: pairingFileURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: pairingFileURL.path)
        }
        return fresh
    }

    /// Rotates the pairing key + deviceID, persists `0600` `pairing.json`, and returns the new credentials.
    public static func rotatePairing(port: UInt16 = 47321) -> PairingCredentials {
        let fm = FileManager.default
        try? fm.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
        let currentIP = NetworkAddressHelper.localWiFiIPv4() ?? ProcessInfo.processInfo.hostName
        let fresh = PairingCredentials(localHost: currentIP, port: port)
        if let encoded = try? JSONEncoder().encode(fresh) {
            try? encoded.write(to: pairingFileURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: pairingFileURL.path)
        }
        return fresh
    }
}

/// Zero-account QR pairing & E2EE credentials (`AES-256-GCM`) for Mac <-> Mobile Companion.
public struct PairingCredentials: Codable, Equatable, Sendable {
    public let deviceID: String
    public let symmetricKeyBase64: String
    public let localHost: String
    public let port: UInt16
    public let relayURL: String?

    public init(
        deviceID: String = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
        symmetricKeyBase64: String? = nil,
        localHost: String? = nil,
        port: UInt16 = 47321,
        relayURL: String? = nil
    ) {
        self.deviceID = deviceID
        if let symmetricKeyBase64 {
            self.symmetricKeyBase64 = symmetricKeyBase64
        } else {
            let key = SymmetricKey(size: .bits256)
            self.symmetricKeyBase64 = key.withUnsafeBytes { Data($0).base64EncodedString() }
        }
        self.localHost = localHost ?? NetworkAddressHelper.localWiFiIPv4() ?? ProcessInfo.processInfo.hostName
        self.port = port
        self.relayURL = relayURL
    }

    public var pairingURI: String {
        var components = URLComponents()
        components.scheme = "nothingpilot"
        components.host = "pair"
        var items = [
            URLQueryItem(name: "id", value: deviceID),
            URLQueryItem(name: "key", value: symmetricKeyBase64),
            URLQueryItem(name: "host", value: localHost),
            URLQueryItem(name: "port", value: String(port))
        ]
        if let relayURL, !relayURL.isEmpty {
            items.append(URLQueryItem(name: "relay", value: relayURL))
        }
        components.queryItems = items
        return components.string ?? "nothingpilot://pair?id=\(deviceID)"
    }

    /// Direct LAN web companion URL carrying the pairing key in the URL fragment (`#key=...`, never sent in HTTP logs).
    public var localCompanionURL: String {
        let encodedKey = symmetricKeyBase64.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return "http://\(localHost):\(port)/mobile#key=\(encodedKey)"
    }

    public func encrypt(_ plaintext: Data) throws -> Data {
        guard let keyData = Data(base64Encoded: symmetricKeyBase64) else {
            throw PairingCryptoError.invalidKey
        }
        let key = SymmetricKey(data: keyData)
        let sealed = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealed.combined else {
            throw PairingCryptoError.sealFailed
        }
        return combined
    }

    public func decrypt(_ combined: Data) throws -> Data {
        guard let keyData = Data(base64Encoded: symmetricKeyBase64) else {
            throw PairingCryptoError.invalidKey
        }
        let key = SymmetricKey(data: keyData)
        let box = try AES.GCM.SealedBox(combined: combined)
        return try AES.GCM.open(box, using: key)
    }
}

public enum PairingCryptoError: Error {
    case invalidKey
    case sealFailed
}
