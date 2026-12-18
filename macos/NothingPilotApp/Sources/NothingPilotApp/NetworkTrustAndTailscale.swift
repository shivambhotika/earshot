import Foundation
import AppKit
import CryptoKit
import AgentBridge

/// Part 2.2 & Part 2.4:
/// - Detects Tailscale MagicDNS hostname (`tailscale status --json`) and provides `tailscale serve` helper command.
/// - Computes a stable, zero-Location-permission network fingerprint `sha256(gatewayMAC + subnet)` using BSD routing/ARP.
/// - Stores user-assigned network trust labels (`HOME`, `WORK`, `PUBLIC`); unknown networks always default to `PUBLIC`.
public final class NetworkTrustManager: @unchecked Sendable {
    public struct NetworkInfo: Equatable, Sendable {
        public var fingerprint: String
        public var gatewayIP: String?
        public var gatewayMAC: String?
        public var subnet: String?
        public var trust: NetworkTrustLevel
    }

    private let trustKey = "np_network_trust_map"
    private let advertiseKey = "np_network_advertise_map"

    public init() {}

    public func currentNetworkInfo() -> NetworkInfo {
        let gw = Self.defaultGatewayIP()
        let mac = gw.flatMap { Self.arpMAC(for: $0) }
        let localIP = NetworkAddressHelper.localWiFiIPv4()
        let subnet = localIP.map { ip -> String in
            let parts = ip.split(separator: ".")
            return parts.count == 4 ? "\(parts[0]).\(parts[1]).\(parts[2]).0/24" : ip
        }
        let fingerprint = Self.computeFingerprint(gatewayMAC: mac, subnet: subnet)
        let trust = trustLevel(for: fingerprint)
        return NetworkInfo(
            fingerprint: fingerprint,
            gatewayIP: gw,
            gatewayMAC: mac,
            subnet: subnet,
            trust: trust
        )
    }

    public static func computeFingerprint(gatewayMAC: String?, subnet: String?) -> String {
        let raw = "\(gatewayMAC?.lowercased() ?? "unknown-gw")|\(subnet ?? "unknown-subnet")"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public func trustLevel(for fingerprint: String) -> NetworkTrustLevel {
        guard !fingerprint.isEmpty,
              let map = UserDefaults.standard.dictionary(forKey: trustKey) as? [String: String],
              let raw = map[fingerprint],
              let level = NetworkTrustLevel(rawValue: raw) else {
            return .public // Unknown networks ALWAYS default to PUBLIC (S4/Part 2.4)
        }
        return level
    }

    public func setTrustLevel(_ level: NetworkTrustLevel, for fingerprint: String) {
        var map = (UserDefaults.standard.dictionary(forKey: trustKey) as? [String: String]) ?? [:]
        map[fingerprint] = level.rawValue
        UserDefaults.standard.set(map, forKey: trustKey)
    }

    public func advertiseOverride(for fingerprint: String) -> Bool? {
        guard let map = UserDefaults.standard.dictionary(forKey: advertiseKey) as? [String: Bool] else {
            return nil
        }
        return map[fingerprint]
    }

    public func setAdvertiseOverride(_ enabled: Bool, for fingerprint: String) {
        var map = (UserDefaults.standard.dictionary(forKey: advertiseKey) as? [String: Bool]) ?? [:]
        map[fingerprint] = enabled
        UserDefaults.standard.set(map, forKey: advertiseKey)
    }

    /// Returns true only when Tailscale actually has an active tunnel interface (`100.64.0.0/10` on `utun*`)
    /// without spawning any subprocesses or waking Tailscale.app / IPNExtension.
    public static func isTailscaleRunning() -> Bool {
        NetworkAddressHelper.tailscaleIPv4() != nil
    }

    private static let tailscaleAppBundleIDs: Set<String> = [
        "io.tailscale.ipn.macsys",
        "io.tailscale.ipn.macos",
    ]

    private static func isTailscaleAppProcessRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            guard let bid = app.bundleIdentifier else { return false }
            return tailscaleAppBundleIDs.contains(bid)
        }
    }

    /// Resolves a Tailscale CLI binary only when Tailscale is actually running.
    /// Never returns `/Applications/Tailscale.app/Contents/MacOS/Tailscale` unless the GUI app is already running,
    /// because invoking the app bundle binary while Tailscale is quit wakes `IPNExtension` and can hang.
    private static func activeTailscaleBinary() -> String? {
        guard isTailscaleRunning() else { return nil }
        for cli in ["/usr/local/bin/tailscale", "/opt/homebrew/bin/tailscale"] {
            if FileManager.default.isExecutableFile(atPath: cli) {
                return cli
            }
        }
        let appBin = "/Applications/Tailscale.app/Contents/MacOS/Tailscale"
        if isTailscaleAppProcessRunning(), FileManager.default.isExecutableFile(atPath: appBin) {
            return appBin
        }
        return nil
    }

    /// Runs the Tailscale CLI with a strict wall-clock timeout so a stalled IPC call can never hang a worker thread.
    private static func runTailscaleCLI(
        binary: String,
        arguments: [String],
        timeout: TimeInterval = 3.0
    ) -> (exitCode: Int32, stdout: Data, stderr: Data)? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binary)
        proc.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        let done = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in done.signal() }

        do {
            try proc.run()
        } catch {
            return nil
        }

        if done.wait(timeout: .now() + timeout) == .timedOut {
            proc.terminate()
            _ = done.wait(timeout: .now() + 0.5)
            return nil
        }

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        return (proc.terminationStatus, outData, errData)
    }

    /// Detect Tailscale MagicDNS hostname (e.g. `macbook.tail1234.ts.net`) via `tailscale status --json`.
    /// No-ops immediately (zero subprocesses) when Tailscale is not running.
    public static func detectTailscaleMagicDNS() -> String? {
        guard let bin = activeTailscaleBinary() else {
            return nil
        }
        guard let res = runTailscaleCLI(binary: bin, arguments: ["status", "--json"]),
              res.exitCode == 0 else {
            return nil
        }
        guard let json = try? JSONSerialization.jsonObject(with: res.stdout) as? [String: Any],
              let selfNode = json["Self"] as? [String: Any],
              let dnsRaw = selfNode["DNSName"] as? String else { return nil }
        let trimmed = dnsRaw.trimmingCharacters(in: CharacterSet(charactersIn: ". \n\r\t"))
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func tailscaleServeCommand(port: UInt16 = 47321) -> String {
        "tailscale serve --bg https / http://127.0.0.1:\(port)"
    }

    /// Checks whether `tailscale serve` is forwarding HTTPS to the local bridge port.
    /// No-ops immediately (zero subprocesses) when Tailscale is not running.
    public static func isTailscaleServeActive(port: UInt16 = 47321) -> Bool {
        guard let bin = activeTailscaleBinary() else {
            return false
        }
        guard let res = runTailscaleCLI(binary: bin, arguments: ["serve", "status", "--json"]),
              res.exitCode == 0 else {
            return false
        }
        let out = String(data: res.stdout, encoding: .utf8) ?? ""
        return out.contains("127.0.0.1:\(port)")
    }

    @discardableResult
    public static func enableTailscaleServe(port: UInt16 = 47321) -> (ok: Bool, message: String) {
        guard isTailscaleRunning() else {
            return (false, "Tailscale isn't running — open Tailscale first.")
        }
        guard let bin = activeTailscaleBinary() else {
            return (false, "Tailscale CLI not found — copy command instead.")
        }
        guard let res = runTailscaleCLI(
            binary: bin,
            arguments: ["serve", "--bg", "https", "/", "http://127.0.0.1:\(port)"],
            timeout: 8.0
        ) else {
            return (false, "Tailscale timed out — check that Tailscale is connected.")
        }
        if res.exitCode == 0 {
            return (true, "Tailscale HTTPS active (443 → 127.0.0.1:\(port))")
        }
        let err = String(data: res.stderr, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (false, err.isEmpty ? "Enable HTTPS certificates in Tailscale admin first." : String(err.prefix(90)))
    }

    // MARK: - BSD route & arp lookup (zero Location permission!)

    private static func defaultGatewayIP() -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/sbin/route")
        proc.arguments = ["-n", "get", "default"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            for line in out.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("gateway:") {
                    let gw = trimmed.replacingOccurrences(of: "gateway:", with: "").trimmingCharacters(in: .whitespaces)
                    if !gw.isEmpty { return gw }
                }
            }
        } catch {}
        return nil
    }

    private static func arpMAC(for ip: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/arp")
        proc.arguments = ["-n", ip]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            // Format: `? (192.168.1.1) at aa:bb:cc:dd:ee:ff on en0 ...`
            if let atRange = out.range(of: " at ") {
                let rest = out[atRange.upperBound...]
                if let mac = rest.split(separator: " ").first {
                    let s = String(mac).lowercased()
                    if s.contains(":") && s != "(incomplete)" { return s }
                }
            }
        } catch {}
        return nil
    }
}
