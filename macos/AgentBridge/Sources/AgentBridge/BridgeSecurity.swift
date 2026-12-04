import Foundation
import CryptoKit

/// Pure, unit-testable security primitives for `AgentBridgeServer`.
public enum BridgeSecurity {
    public static let maxHeaderBytes: Int = 16 * 1024   // 16 KB
    public static let maxBodyBytes: Int = 256 * 1024    // 256 KB

    /// Computes lowercase hex `HMAC-SHA256(key, method + path + timestamp + body)`.
    public static func hmacSignatureHex(
        key: String,
        method: String,
        path: String,
        timestamp: String,
        body: Data
    ) -> String {
        let symKey = SymmetricKey(data: Data(key.utf8))
        var msg = Data()
        msg.append(Data(method.uppercased().utf8))
        msg.append(Data(path.utf8))
        msg.append(Data(timestamp.utf8))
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

        let expected = BridgeSecurity.hmacSignatureHex(
            key: key,
            method: method,
            path: path,
            timestamp: tsStr,
            body: body
        )
        guard BridgeSecurity.constantTimeEquals(sig, expected) else { return false }

        seenSignatures[sig] = now
        return true
    }
}
