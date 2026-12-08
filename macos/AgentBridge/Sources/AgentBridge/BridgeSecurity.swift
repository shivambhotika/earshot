import Foundation
import CryptoKit

/// Pure, unit-testable security primitives for `AgentBridgeServer`.
public enum BridgeSecurity {
    public static let maxHeaderBytes: Int = 16 * 1024   // 16 KB
    public static let maxBodyBytes: Int = 256 * 1024    // 256 KB

    /// Computes lowercase hex `HMAC-SHA256(key, method + path + timestamp + [channel] + body)`.
    /// When `channel` is nil/empty (v0.1.0 phone compatibility), omits channel from the canonical string.
    public static func hmacSignatureHex(
        key: String,
        method: String,
        path: String,
        timestamp: String,
        body: Data,
        channel: String? = nil
    ) -> String {
        let symKey = SymmetricKey(data: Data(key.utf8))
        var msg = Data()
        msg.append(Data(method.uppercased().utf8))
        msg.append(Data(path.utf8))
        msg.append(Data(timestamp.utf8))
        if let channel, !channel.isEmpty {
            msg.append(Data(channel.lowercased().utf8))
        }
        msg.append(body)
        let mac = HMAC<SHA256>.authenticationCode(for: msg, using: symKey)
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    /// Constant-time string comparison to prevent timing side-channels on bearer tokens / HMACs.
    public static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let aBytes = Array(a.utf8)
        let bBytes = Array(b.utf8)
        guard aBytes.count == bBytes.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<aBytes.count {
            diff |= aBytes[i] ^ bBytes[i]
        }
        return diff == 0
    }

    /// Recognizes IPv4 loopback, localhost, and IPv6 loopback including scoped/zoned forms (`::1%lo0`, `[::1]`, `::ffff:127.0.0.1`).
    public static func isLoopbackHost(_ rawHost: String) -> Bool {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if let pct = host.firstIndex(of: "%") {
            host = String(host[..<pct])
        }
        return host == "127.0.0.1"
            || host == "::1"
            || host == "0:0:0:0:0:0:0:1"
            || host == "::ffff:127.0.0.1"
            || host == "localhost"
    }
}

/// Sliding-window failed-authentication rate limiter (10 failures per IP per 60 seconds → 429).
public final class AuthRateLimiter {
    private let maxFailures: Int
    private let windowSeconds: TimeInterval
    private var failuresByIP: [String: [Date]] = [:]

    public init(maxFailures: Int = 10, windowSeconds: TimeInterval = 60.0) {
        self.maxFailures = maxFailures
        self.windowSeconds = windowSeconds
    }

    public func isRateLimited(ip: String, now: Date = Date()) -> Bool {
        prune(ip: ip, now: now)
        return (failuresByIP[ip]?.count ?? 0) >= maxFailures
    }

    public func recordFailure(ip: String, now: Date = Date()) -> Bool {
        prune(ip: ip, now: now)
        failuresByIP[ip, default: []].append(now)
        return (failuresByIP[ip]?.count ?? 0) >= maxFailures
    }

    public func reset(ip: String) {
        failuresByIP.removeValue(forKey: ip)
    }

    private func prune(ip: String, now: Date) {
        guard var list = failuresByIP[ip] else { return }
        let cutoff = now.addingTimeInterval(-windowSeconds)
        list.removeAll { $0 < cutoff }
        if list.isEmpty {
            failuresByIP.removeValue(forKey: ip)
        } else {
            failuresByIP[ip] = list
        }
    }
}

/// Validates per-request HMAC-SHA256 signatures with ±30s freshness and replay rejection.
public final class HMACAuthValidator {
    private let maxSkewSeconds: TimeInterval
    private var seenSignatures: [String: Date] = [:]

    public init(maxSkewSeconds: TimeInterval = 30.0) {
        self.maxSkewSeconds = maxSkewSeconds
    }

    public func verify(
        key: String,
        method: String,
        path: String,
        timestampHeader: String?,
        signatureHeader: String?,
        body: Data,
        channelHeader: String? = nil,
        now: Date = Date()
    ) -> Bool {
        guard let tsStr = timestampHeader?.trimmingCharacters(in: .whitespaces),
              let sig = signatureHeader?.trimmingCharacters(in: .whitespaces).lowercased(),
              let tsVal = TimeInterval(tsStr),
              !sig.isEmpty else {
            return false
        }

        // Reject stale or future-dated timestamps (> 30s skew)
        let age = abs(now.timeIntervalSince1970 - tsVal)
        guard age <= maxSkewSeconds else { return false }

        // Prune expired replay entries
        let cutoff = now.addingTimeInterval(-maxSkewSeconds * 2)
        seenSignatures = seenSignatures.filter { $0.value >= cutoff }

        // Reject replayed signatures
        if seenSignatures[sig] != nil { return false }

        let channelTrimmed = channelHeader?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let expected = BridgeSecurity.hmacSignatureHex(
            key: key,
            method: method,
            path: path,
            timestamp: tsStr,
            body: body,
            channel: channelTrimmed
        )
        guard BridgeSecurity.constantTimeEquals(sig, expected) else { return false }

        seenSignatures[sig] = now
        return true
    }
}

/// Server-enforced approval channel policy (Phase 4).
/// Guarantees Elevated/Critical (and non-Safe / non-current items on ambient surfaces) can NEVER be approved off-screen.
public enum ApprovalChannelPolicy {
    public static func normalizedChannel(_ raw: String?) -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.isEmpty ? "app" : trimmed
    }

    /// S1 + S3: Effective channel is ALWAYS the lower of what the device claims and its Mac-stored ceiling.
    /// A `.safe` device claiming `X-Pilot-Channel: app` is clamped to `"web"` (Safe-only, 403 `needs_screen`
    /// for Standard/Elevated/Critical). Never trusts spoofed `X-Forwarded-Proto` or `Tailscale-*` headers!
    public static func effectiveChannel(
        claimedChannel rawChannel: String?,
        isTLSListener: Bool,
        isLoopback: Bool,
        tailscaleHTTPSAllowed: Bool,
        deviceCeiling: DeviceApprovalCeiling = .full
    ) -> String {
        let ch = normalizedChannel(rawChannel)
        if deviceCeiling == .safe {
            // Safe-only devices can NEVER reach `"app"` regardless of claimed header or transport.
            if ch == "app" || ch == "web" {
                return "web"
            }
            return ch
        }
        if ch == "web" {
            let trustedHTTPS = isTLSListener || (isLoopback && tailscaleHTTPSAllowed)
            return trustedHTTPS ? "app" : "web"
        }
        return ch
    }

    public static func isAllowed(
        channel rawChannel: String?,
        resolution: ApprovalResolution,
        riskTier: RiskTier,
        isCurrentApproval: Bool
    ) -> Bool {
        let channel = normalizedChannel(rawChannel)
        if channel == "app" { return true }
        // Quick Settings tile & Glyph flip NEVER approve or deny anything
        if channel == "tile" || channel == "glyph" { return false }
        // S3: Plain-HTTP `web` channel is treated like `widget` — Safe-only approve, deny/steer allowed.
        if channel == "web" {
            if resolution == .allow {
                return riskTier == .safe && isCurrentApproval
            }
            return resolution == .deny
        }
        // Ambient & automation surfaces (widget, notification, watch, shortcut):
        //  - Approve: ONLY Safe AND current approval
        //  - Deny: allowed on notification/watch for current approval
        if resolution == .allow {
            guard ["widget", "notification", "watch", "shortcut"].contains(channel) else { return false }
            return riskTier == .safe && isCurrentApproval
        }
        if resolution == .deny {
            return ["notification", "watch"].contains(channel) && isCurrentApproval
        }
        return false
    }
}

/// Zero-config AES-256-GCM payload encryption for Mac <-> Phone mesh traffic (`X-Pilot-Enc: 1`).
/// Wire format: Base64(12-byte nonce || ciphertext || 16-byte GCM tag).
/// Always used with Encrypt-then-MAC (`X-Pilot-Sig` signs the Base64 ciphertext bytes).
public enum BridgePayloadCipher {
    public static func symmetricKey(from pairingKeyBase64: String) -> SymmetricKey {
        if let raw = Data(base64Encoded: pairingKeyBase64), raw.count == 32 {
            return SymmetricKey(data: raw)
        }
        let digest = SHA256.hash(data: Data(pairingKeyBase64.utf8))
        return SymmetricKey(data: Data(digest))
    }

    public static func encryptBase64(_ plaintext: Data, pairingKeyBase64: String) throws -> String {
        let key = symmetricKey(from: pairingKeyBase64)
        let sealed = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealed.combined else {
            throw NSError(domain: "BridgePayloadCipher", code: 1, userInfo: [NSLocalizedDescriptionKey: "AES-GCM combined failed"])
        }
        return combined.base64EncodedString()
    }

    public static func decryptBase64(_ base64Ciphertext: String, pairingKeyBase64: String) throws -> Data {
        let trimmed = base64Ciphertext.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let combined = Data(base64Encoded: trimmed) else {
            throw NSError(domain: "BridgePayloadCipher", code: 2, userInfo: [NSLocalizedDescriptionKey: "Invalid base64 ciphertext"])
        }
        let key = symmetricKey(from: pairingKeyBase64)
        let box = try AES.GCM.SealedBox(combined: combined)
        return try AES.GCM.open(box, using: key)
    }
}
