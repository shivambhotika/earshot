import Foundation
import CryptoKit

// MARK: - Layer 3: External / Cloud Agent Webhook Bridge (Devin, Copilot Coding Agent, Custom Webhooks)

public enum ExternalWebhookTokenStore {
    public static var tokenFileURL: URL {
        PilotSecretStore.appSupportDir.appendingPathComponent("external-token")
    }

    public static func loadOrCreateToken(at url: URL = tokenFileURL) -> String {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if let existing = (try? String(contentsOf: url, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines),
           existing.hasPrefix("earshot_ext_"),
           existing.count >= 36 {
            return existing
        }
        return rotateToken(at: url)
    }

    @discardableResult
    public static func rotateToken(at url: URL = tokenFileURL) -> String {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let raw = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let token = "earshot_ext_\(raw)"
        try? token.write(to: url, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return token
    }

    /// Validates an optional HTTPS callback URL, blocking loopback, private LAN, and link-local SSRF targets.
    public static func isAllowedCallbackURL(_ raw: String?) -> Bool {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return false
        }
        guard let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), !host.isEmpty else {
            return false
        }
        let blockedPrefixes = ["localhost", "127.", "10.", "192.168.", "169.254.", "0.", "[::1]", "::1"]
        if blockedPrefixes.contains(where: { host == $0 || host.hasPrefix($0) }) {
            return false
        }
        // Block 172.16.0.0/12
        if host.hasPrefix("172.") {
            let parts = host.split(separator: ".")
            if parts.count >= 2, let second = Int(parts[1]), (16...31).contains(second) {
                return false
            }
        }
        return true
    }
}

public struct ExternalApprovalWebhookPayload: Codable, Equatable, Sendable {
    public let sessionID: String?
    public let harness: String
    public let repo: String?
    public let toolName: String?
    public let command: String
    public let filePath: String?
    public let diffPreview: String?
    public let callbackUrl: String?
    public let blocking: Bool?

    public init(
        sessionID: String? = nil,
        harness: String,
        repo: String? = nil,
        toolName: String? = nil,
        command: String,
        filePath: String? = nil,
        diffPreview: String? = nil,
        callbackUrl: String? = nil,
        blocking: Bool? = true
    ) {
        self.sessionID = sessionID
        self.harness = harness
        self.repo = repo
        self.toolName = toolName
        self.command = command
        self.filePath = filePath
        self.diffPreview = diffPreview
        self.callbackUrl = callbackUrl
        self.blocking = blocking
    }
}
