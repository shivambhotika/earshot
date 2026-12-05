import Foundation

public struct PresenceSignals: Equatable, Sendable {
    public var isScreenLocked: Bool
    public var idleSeconds: TimeInterval
    public var budsInCase: Bool
    /// Only true when Phase 6 verified wear detection confirms both buds are out of ear.
    public var bothBudsNotWorn: Bool
    public var bothBudsNotWornSeconds: TimeInterval
    public var isInMeeting: Bool
    public var manualAwayOverride: Bool
    public var awayAfterMinutes: Int
    public var phoneSeenRecently: Bool
    /// Part 2.3: nil = unknown/no phone; true = phone reachable on local LAN/Bonjour; false = Tailscale-only (away).
    public var phoneOnLocalLAN: Bool?

    public init(
        isScreenLocked: Bool = false,
        idleSeconds: TimeInterval = 0,
        budsInCase: Bool = false,
        bothBudsNotWorn: Bool = false,
        bothBudsNotWornSeconds: TimeInterval = 0,
        isInMeeting: Bool = false,
        manualAwayOverride: Bool = false,
        awayAfterMinutes: Int = 5,
        phoneSeenRecently: Bool = false,
        phoneOnLocalLAN: Bool? = nil
    ) {
        self.isScreenLocked = isScreenLocked
        self.idleSeconds = idleSeconds
        self.budsInCase = budsInCase
        self.bothBudsNotWorn = bothBudsNotWorn
        self.bothBudsNotWornSeconds = bothBudsNotWornSeconds
        self.isInMeeting = isInMeeting
        self.manualAwayOverride = manualAwayOverride
        self.awayAfterMinutes = awayAfterMinutes
        self.phoneSeenRecently = phoneSeenRecently
        self.phoneOnLocalLAN = phoneOnLocalLAN
    }
}

public struct PresenceDecision: Equatable, Sendable {
    public let state: PresenceState
    public let reason: String

    public init(state: PresenceState, reason: String) {
        self.state = state
        self.reason = reason
    }
}

/// Pure, local-signals-only presence engine.
public enum PresenceEngine {
    public static func evaluate(_ s: PresenceSignals) -> PresenceDecision {
        if s.manualAwayOverride {
            return PresenceDecision(state: .afk, reason: "Manual away")
        }
        if s.isScreenLocked {
            return PresenceDecision(state: .afk, reason: "Screen locked")
        }
        // Part 2.3: Phone seen recently ONLY over Tailscale (not LAN/Bonjour) + idle >= 30s -> away from desk
        if s.phoneSeenRecently && s.phoneOnLocalLAN == false && s.idleSeconds >= 30 {
            return PresenceDecision(state: .afk, reason: "Phone on Tailscale (away)")
        }
        if s.bothBudsNotWorn && s.bothBudsNotWornSeconds >= 30 {
            return PresenceDecision(state: .afk, reason: "Buds not worn")
        }
        if s.budsInCase && s.idleSeconds >= 120 {
            return PresenceDecision(state: .afk, reason: "Buds in case")
        }
        let thresholdSec = Double(max(1, s.awayAfterMinutes)) * 60.0
        if s.idleSeconds >= thresholdSec {
            return PresenceDecision(state: .afk, reason: "Idle \(s.awayAfterMinutes)m")
        }
        return PresenceDecision(state: .atDesk, reason: "At desk")
    }
}

/// Tracks transitions between `.atDesk` and `.afk` and builds a concise return-to-desk recap.
public struct PresenceTransitionTracker: Sendable {
    public private(set) var currentState: PresenceState = .atDesk
    public private(set) var completedWhileAway: Int = 0
    public private(set) var approvalsWhileAway: Int = 0

    public init(initial: PresenceState = .atDesk) {
        self.currentState = initial
    }

    public mutating func recordCompleted() {
        if currentState == .afk { completedWhileAway += 1 }
    }

    public mutating func recordApproval() {
        if currentState == .afk { approvalsWhileAway += 1 }
    }

    /// Updates state and returns a return-to-desk recap line if anything happened while away.
    public mutating func update(to next: PresenceState, pendingNow: Int) -> String? {
        let prev = currentState
        currentState = next
        guard prev == .afk && next == .atDesk else { return nil }
        let done = completedWhileAway
        let hadApprovals = approvalsWhileAway > 0 || pendingNow > 0
        completedWhileAway = 0
        approvalsWhileAway = 0

        guard done > 0 || pendingNow > 0 else { return nil }
        var parts: [String] = []
        if done > 0 { parts.append("\(done) finished") }
        if pendingNow > 0 { parts.append("\(pendingNow) waiting for approval") }
        else if hadApprovals { parts.append("approvals handled") }
        return "Welcome back — \(parts.joined(separator: ", "))."
    }
}
