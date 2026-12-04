import Foundation

/// Pure, unit-testable security primitives for `AgentBridgeServer`.
public enum BridgeSecurity {
    public static let maxHeaderBytes: Int = 16 * 1024   // 16 KB
    public static let maxBodyBytes: Int = 256 * 1024    // 256 KB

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
