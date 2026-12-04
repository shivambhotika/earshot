import Foundation

public protocol CriticalAuthenticator: Sendable {
    func authenticate(reason: String) async -> Bool
}

/// Enforces Touch ID / Mac password authentication for Critical approvals when enabled.
public enum CriticalApprovalGate {
    public static func makeReason(from summary: String) -> String {
        let prefix = "approve: "
        let clean = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let combined = prefix + clean
        if combined.count <= 80 { return combined }
        let idx = combined.index(combined.startIndex, offsetBy: 77)
        return String(combined[..<idx]) + "..."
    }

    /// Evaluates whether a Critical approval may proceed.
    /// Non-critical tiers return `true` immediately.
    /// Critical tier with `touchIDEnabled == true` ALWAYS requires `authenticator.authenticate(reason:)` to return `true`.
    public static func evaluate(
        tier: RiskTier,
        touchIDEnabled: Bool,
        summary: String,
        authenticator: CriticalAuthenticator
    ) async -> Bool {
        guard tier == .critical, touchIDEnabled else { return true }
        let reason = makeReason(from: summary)
        return await authenticator.authenticate(reason: reason)
    }
}
