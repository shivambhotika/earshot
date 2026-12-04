import Foundation
import CryptoKit
import CoreGraphics

public enum PresenceState: String, Codable, Equatable, Sendable {
    case atDesk = "AT DESK"
    case afk = "AFK → PHONE"
}

/// Computes local Mac presence (idle time + earbud link) so Mac & Phone never double-notify.
public enum PresenceDetector {
    /// Seconds since last keyboard or mouse input on macOS.
    public static func systemIdleSeconds() -> TimeInterval {
        let keyIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        let mouseIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved)
        return min(keyIdle, mouseIdle)
    }

    public static func evaluate(
        idleThresholdSeconds: TimeInterval = 120,
        earbudsConnectedToMac: Bool,
        forcePhoneMode: Bool
    ) -> PresenceState {
        if forcePhoneMode { return .afk }
        let idle = systemIdleSeconds()
        if idle >= idleThresholdSeconds && !earbudsConnectedToMac {
            return .afk
        }
        return .atDesk
    }
}

/// Zero-account QR E2EE pairing credentials (`AES-256-GCM`) for Mac <-> Mobile Companion.
public struct PairingCredentials: Codable, Equatable, Sendable {
    public let deviceID: String
    public let symmetricKeyBase64: String
    public let localHost: String
    public let port: UInt16
    public let relayURL: String?

    public init(
        deviceID: String = UUID().uuidString.prefix(8).lowercased(),
        symmetricKeyBase64: String? = nil,
        localHost: String = ProcessInfo.processInfo.hostName,
        port: UInt16 = 47321,
        relayURL: String? = nil
    ) {
        self.deviceID = String(deviceID)
        if let symmetricKeyBase64 {
            self.symmetricKeyBase64 = symmetricKeyBase64
        } else {
            let key = SymmetricKey(size: .bits256)
            self.symmetricKeyBase64 = key.withUnsafeBytes { Data($0).base64EncodedString() }
        }
        self.localHost = localHost
        self.port = port
        self.relayURL = relayURL
    }

    /// Compact URI encoded into the Notch QR code for 10-second mobile pairing.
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

    /// Direct LAN web companion URL (works immediately in iOS Safari / Android Chrome on same Wi-Fi).
    public var localCompanionURL: String {
        "http://\(localHost):\(port)/mobile#key=\(symmetricKeyBase64.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")"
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
