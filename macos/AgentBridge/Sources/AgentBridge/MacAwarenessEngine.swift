import Foundation
import Darwin

// MARK: - Earshot 1.5 ("Aware"): Central Mac Awareness Engine
// Pure, read-only, unit-testable engine. Never changes any macOS system setting.

public enum AwarePriority: String, Codable, Equatable, Sendable {
    case urgent
    case heads
    case info

    public var rank: Int {
        switch self {
        case .urgent: return 3
        case .heads: return 2
        case .info: return 1
        }
    }
}

/// Exact Part 4 priority order:
/// 3.12 restart > 3.14 battery 20% > 3.4 buds 5%/disconnect > 3.5 meeting > 3.2 woke from sleep
/// > 3.10 escalation > 3.11 unplugged > 3.6 buds switched > 3.3 thermal > 3.8 welcome back
/// > 3.7 muted > 3.3 Low Power Mode
public enum AwareKind: String, Codable, CaseIterable, Equatable, Sendable {
    case restartRecovery        // 3.12
    case batterySaver20         // 3.14
    case budsDyingOrDisconnect  // 3.4
    case meetingSoon            // 3.5
    case wokeFromSleep          // 3.2
    case longWaitEscalation     // 3.10
    case unplugged              // 3.11
    case budsSwitched           // 3.6
    case thermalHot             // 3.3 thermal
    case welcomeBack            // 3.8
    case soundMuted             // 3.7
    case lowPowerMode           // 3.3 LPM

    public var conflictRank: Int {
        switch self {
        case .restartRecovery: return 120
        case .batterySaver20: return 110
        case .budsDyingOrDisconnect: return 100
        case .meetingSoon: return 90
        case .wokeFromSleep: return 80
        case .longWaitEscalation: return 70
        case .unplugged: return 60
        case .budsSwitched: return 50
        case .thermalHot: return 40
        case .welcomeBack: return 30
        case .soundMuted: return 20
        case .lowPowerMode: return 10
        }
    }

    public var exemptFromActiveAgentGate: Bool {
        self == .restartRecovery || self == .wokeFromSleep
    }
}

public enum AwareActionKind: String, Codable, Equatable, Sendable {
    case keepGoing
    case releaseKeepAwake
    case reviewNow
    case showAgents
    case copyResumeCommand
    case dismiss
}

public struct AwareAction: Codable, Equatable, Sendable {
    public let title: String
    public let kind: AwareActionKind
    public let payload: String?

    public init(title: String, kind: AwareActionKind, payload: String? = nil) {
        self.title = title
        self.kind = kind
        self.payload = payload
    }
}

public struct AwareEvent: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let kind: AwareKind
    public let priority: AwarePriority
    public let line: String
    public let detail: String?
    public let voiceLine: String?
    public let primaryAction: AwareAction?
    public let secondaryAction: AwareAction?
    public let cooldown: TimeInterval
    public let createdAt: Date
    public let expiresAt: Date?
    public let isTest: Bool
    public let userCausedSilently: Bool

    public init(
        id: String = UUID().uuidString,
        kind: AwareKind,
        priority: AwarePriority,
        line: String,
        detail: String? = nil,
        voiceLine: String? = nil,
        primaryAction: AwareAction? = nil,
        secondaryAction: AwareAction? = nil,
        cooldown: TimeInterval = 600,
        createdAt: Date = Date(),
        expiresAt: Date? = nil,
        isTest: Bool = false,
        userCausedSilently: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.priority = priority
        self.line = line
        self.detail = detail
        self.voiceLine = voiceLine
        self.primaryAction = primaryAction
        self.secondaryAction = secondaryAction
        self.cooldown = cooldown
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.isTest = isTest
        self.userCausedSilently = userCausedSilently
    }

    /// Part 5.2 + Part 6: Redacted phone-safe event payload (NEVER includes file paths, session IDs, commands, or repo names).
    public func toPhoneSafe() -> PhoneSafeMacEvent {
        let safeDetail: String? = (kind == .restartRecovery) ? "Resume on your Mac" : detail
        return PhoneSafeMacEvent(
            id: id,
            kind: kind.rawValue,
            priority: priority.rawValue,
            line: line,
            detail: safeDetail,
            pushText: "\(line) · Earshot",
            isRestartRecovery: kind == .restartRecovery,
            createdAt: createdAt
        )
    }
}

public struct PhoneSafeMacEvent: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let kind: String
    public let priority: String
    public let line: String
    public let detail: String?
    public let pushText: String
    public let isRestartRecovery: Bool
    public let createdAt: Date
}

public struct MacAwarenessConfig: Codable, Equatable, Sendable {
    public var masterEnabled: Bool
    public var smartKeepAwake: Bool
    public var lidClosed: Bool
    public var thermalAndLPM: Bool
    public var earbudsDying: Bool
    public var meetingSoon: Bool
    public var earbudsSwitched: Bool
    public var soundMuted: Bool
    public var welcomeBack: Bool
    public var cameraQuiet: Bool
    public var escalationMinutes: Int // 2, 5, or 0 (Never)
    public var unplugged: Bool
    public var restartRecovery: Bool
    public var batterySaver: Bool

    public init(
        masterEnabled: Bool = true,
        smartKeepAwake: Bool = true,
        lidClosed: Bool = true,
        thermalAndLPM: Bool = true,
        earbudsDying: Bool = true,
        meetingSoon: Bool = true,
        earbudsSwitched: Bool = true,
        soundMuted: Bool = true,
        welcomeBack: Bool = true,
        cameraQuiet: Bool = true,
        escalationMinutes: Int = 2,
        unplugged: Bool = true,
        restartRecovery: Bool = true,
        batterySaver: Bool = true
    ) {
        self.masterEnabled = masterEnabled
        self.smartKeepAwake = smartKeepAwake
        self.lidClosed = lidClosed
        self.thermalAndLPM = thermalAndLPM
        self.earbudsDying = earbudsDying
        self.meetingSoon = meetingSoon
        self.earbudsSwitched = earbudsSwitched
        self.soundMuted = soundMuted
        self.welcomeBack = welcomeBack
        self.cameraQuiet = cameraQuiet
        self.escalationMinutes = escalationMinutes
        self.unplugged = unplugged
        self.restartRecovery = restartRecovery
        self.batterySaver = batterySaver
    }

    public func isEnabled(for kind: AwareKind) -> Bool {
        guard masterEnabled else { return false }
        switch kind {
        case .restartRecovery: return restartRecovery
        case .batterySaver20: return batterySaver
        case .budsDyingOrDisconnect: return earbudsDying
        case .meetingSoon: return meetingSoon
        case .wokeFromSleep: return lidClosed
        case .longWaitEscalation: return escalationMinutes > 0
        case .unplugged: return unplugged
        case .budsSwitched: return earbudsSwitched
        case .thermalHot, .lowPowerMode: return thermalAndLPM
        case .welcomeBack: return welcomeBack
        case .soundMuted: return soundMuted
        }
    }
}

public struct MacAwarenessSuppression: Equatable, Sendable {
    public var cameraOn: Bool
    public var presenting: Bool
    public var inCall: Bool
    public var focusMode: Bool
    public var snoozed: Bool
    public var volumeMuted: Bool
    public var isAway: Bool

    public init(
        cameraOn: Bool = false,
        presenting: Bool = false,
        inCall: Bool = false,
        focusMode: Bool = false,
        snoozed: Bool = false,
        volumeMuted: Bool = false,
        isAway: Bool = false
    ) {
        self.cameraOn = cameraOn
        self.presenting = presenting
        self.inCall = inCall
        self.focusMode = focusMode
        self.snoozed = snoozed
        self.volumeMuted = volumeMuted
        self.isAway = isAway
    }
}

public struct AwareDeliveryDecision: Equatable, Sendable {
    public let accepted: Bool
    public let showCard: Bool
    public let hideDetailLine: Bool
    public let dotOnly: Bool
    public let speakVoiceLine: String?
    public let earcon: String? // "riskCenter" | "macHeads" | nil
    public let sendPhonePush: Bool
    public let mergedSecondaryLine: String?
}

/// Core 1.5 Awareness Coordinator: enforces cooldowns, 3-second merge rule, Part 4 priority & suppression,
/// and the strict global voice cap (at most 1 spoken Mac-awareness line per 2 minutes).
public final class MacAwarenessCoordinator: @unchecked Sendable {
    public static let globalVoiceCapSeconds: TimeInterval = 120.0
    public static let mergeWindowSeconds: TimeInterval = 3.0

    private var lastFiredAtByKind: [AwareKind: Date] = [:]
    private var lastSpokenAt: Date? = nil
    private var activeEvents: [AwareEvent] = []
    private var lastSubmittedAt: Date? = nil

    public init() {}

    public var currentEvents: [AwareEvent] { activeEvents }

    public var topEvent: AwareEvent? {
        activeEvents.max { lhs, rhs in
            if lhs.priority.rank != rhs.priority.rank { return lhs.priority.rank < rhs.priority.rank }
            return lhs.kind.conflictRank < rhs.kind.conflictRank
        }
    }

    public func dismiss(id: String) {
        activeEvents.removeAll { $0.id == id }
    }

    public func clear(kind: AwareKind) {
        activeEvents.removeAll { $0.kind == kind }
    }

    public func phoneSafeEvents(now: Date = Date()) -> [PhoneSafeMacEvent] {
        activeEvents
            .filter { ($0.expiresAt ?? .distantFuture) > now }
            .filter { $0.priority == .urgent || $0.priority == .heads }
            .sorted { $0.kind.conflictRank > $1.kind.conflictRank }
            .map { $0.toPhoneSafe() }
    }

    public func submit(
        _ event: AwareEvent,
        config: MacAwarenessConfig,
        hasActiveAgents: Bool,
        suppression: MacAwarenessSuppression,
        now: Date = Date()
    ) -> AwareDeliveryDecision {
        // Master & per-feature toggle check (test events bypass cooldown/active gate)
        if !event.isTest {
            guard config.isEnabled(for: event.kind) else {
                return AwareDeliveryDecision(accepted: false, showCard: false, hideDetailLine: false, dotOnly: false, speakVoiceLine: nil, earcon: nil, sendPhonePush: false, mergedSecondaryLine: nil)
            }
            if !hasActiveAgents && !event.kind.exemptFromActiveAgentGate {
                return AwareDeliveryDecision(accepted: false, showCard: false, hideDetailLine: false, dotOnly: false, speakVoiceLine: nil, earcon: nil, sendPhonePush: false, mergedSecondaryLine: nil)
            }
            if let last = lastFiredAtByKind[event.kind], now.timeIntervalSince(last) < event.cooldown {
                return AwareDeliveryDecision(accepted: false, showCard: false, hideDetailLine: false, dotOnly: false, speakVoiceLine: nil, earcon: nil, sendPhonePush: false, mergedSecondaryLine: nil)
            }
            lastFiredAtByKind[event.kind] = now
        }

        // 3-second merge rule: check if another event arrived within 3s
        let withinMerge = lastSubmittedAt.map { now.timeIntervalSince($0) <= Self.mergeWindowSeconds } ?? false
        var mergedLine: String? = nil
        if withinMerge, let existingTop = topEvent {
            if event.kind.conflictRank < existingTop.kind.conflictRank {
                mergedLine = event.line
            } else {
                mergedLine = existingTop.line
            }
        }
        lastSubmittedAt = now

        // Replace existing event of same kind and prune expired
        activeEvents.removeAll { $0.kind == event.kind || ($0.expiresAt ?? .distantFuture) <= now }
        activeEvents.append(event)

        // Suppression table (Part 4)
        let quietAllSound = suppression.cameraOn || suppression.presenting || suppression.inCall || suppression.focusMode || suppression.snoozed || suppression.volumeMuted
        let hideDetail = suppression.cameraOn || suppression.presenting
        let dotOnly = suppression.snoozed

        // Global voice cap: at most 1 spoken Mac-awareness line per 2 minutes (approvals are exempt — handled outside this engine)
        let withinGlobalVoiceCap = lastSpokenAt.map { now.timeIntervalSince($0) < Self.globalVoiceCapSeconds } ?? false
        let voiceEligible = !quietAllSound && !event.userCausedSilently && !withinGlobalVoiceCap && !(withinMerge && mergedLine == event.line)

        var spoken: String? = nil
        if voiceEligible, let v = event.voiceLine, !v.isEmpty {
            spoken = v
            lastSpokenAt = now
        }

        let earcon: String?
        if quietAllSound || event.userCausedSilently {
            earcon = nil
        } else {
            switch event.priority {
            case .urgent: earcon = "riskCenter"
            case .heads: earcon = "macHeads"
            case .info: earcon = nil
            }
        }

        // Phone push ONLY for `.urgent`, ONLY when away, NEVER in Focus or Snooze
        let push = (event.priority == .urgent) && suppression.isAway && !suppression.focusMode && !suppression.snoozed

        return AwareDeliveryDecision(
            accepted: true,
            showCard: !dotOnly,
            hideDetailLine: hideDetail,
            dotOnly: dotOnly,
            speakVoiceLine: spoken,
            earcon: earcon,
            sendPhonePush: push,
            mergedSecondaryLine: mergedLine
        )
    }
}

// MARK: - Part 3.12: Mac Restart Recovery (`active-sessions.json`, chmod 0600, copy-only resume)

public struct ActiveSessionSnapshotRecord: Identifiable, Codable, Equatable, Sendable {
    public var id: String { sessionID }
    public let sessionID: String
    public let agent: String
    public let repo: String
    public let cwd: String
    public let lastEventAt: Date

    public init(sessionID: String, agent: String, repo: String, cwd: String, lastEventAt: Date = Date()) {
        self.sessionID = sessionID
        self.agent = agent
        self.repo = repo
        self.cwd = cwd
        self.lastEventAt = lastEventAt
    }

    /// Copy-only resume command (Earshot NEVER runs this command itself).
    public func resumeCommand() -> String {
        let escapedCwd = "'" + cwd.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let lower = agent.lowercased()
        if lower.contains("codex") {
            let cleanID = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanID.isEmpty && !cleanID.contains(" ") {
                return "cd \(escapedCwd) && codex resume \(cleanID)"
            }
            return "cd \(escapedCwd) && codex resume --last"
        }
        return "cd \(escapedCwd) && claude --resume \(sessionID)"
    }
}

public enum RestartRecoveryStore {
    public static var snapshotURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Earshot/active-sessions.json")
    }

    /// Reads macOS kernel boot time via `sysctl kern.boottime`.
    public static func systemBootTime() -> Date {
        var tv = timeval()
        var size = MemoryLayout<timeval>.stride
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        if sysctl(&mib, 2, &tv, &size, nil, 0) == 0 {
            return Date(timeIntervalSince1970: TimeInterval(tv.tv_sec) + TimeInterval(tv.tv_usec) / 1_000_000.0)
        }
        return Date().addingTimeInterval(-ProcessInfo.processInfo.systemUptime)
    }

    public static func saveActiveSessions(_ records: [ActiveSessionSnapshotRecord], to url: URL = snapshotURL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: url, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    /// Returns cut-off sessions ONLY if `bootTime` is after the newest `lastEventAt` (genuine Mac reboot, not app crash)
    /// and the session is younger than 24 h. Clears the file once detected.
    public static func detectCutOffSessions(
        from url: URL = snapshotURL,
        bootTime: Date = systemBootTime(),
        now: Date = Date()
    ) -> [ActiveSessionSnapshotRecord] {
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode([ActiveSessionSnapshotRecord].self, from: data),
              !saved.isEmpty else {
            return []
        }
        let fresh = saved.filter { now.timeIntervalSince($0.lastEventAt) <= 86400 }
        guard let newest = fresh.map(\.lastEventAt).max(), bootTime > newest else {
            return []
        }
        try? FileManager.default.removeItem(at: url)
        return fresh
    }
}

// MARK: - Part 3.10: Long-Wait Approval Escalation (2m/5m -> 10m -> 30m, pauses in quiet modes)

public enum EscalationStep: Int, Equatable, Sendable {
    case voiceRemind = 1   // 2 min (or 5 min)
    case phonePush = 2     // 10 min (if away)
    case urgentDot = 3     // 30 min
}

public final class LongWaitEscalator: @unchecked Sendable {
    private var accumulatedWaitSeconds: [String: TimeInterval] = [:]
    private var firedStepByApproval: [String: Int] = [:]

    public init() {}

    public func clear(approvalID: String) {
        accumulatedWaitSeconds.removeValue(forKey: approvalID)
        firedStepByApproval.removeValue(forKey: approvalID)
    }

    /// Advances active approval wait clocks by `dt` (pauses completely when `paused == true`).
    public func tick(
        approvals: [PendingApproval],
        dt: TimeInterval,
        remindMinutes: Int,
        paused: Bool
    ) -> [(approval: PendingApproval, step: EscalationStep)] {
        let activeIDs = Set(approvals.map(\.id))
        accumulatedWaitSeconds = accumulatedWaitSeconds.filter { activeIDs.contains($0.key) }
        firedStepByApproval = firedStepByApproval.filter { activeIDs.contains($0.key) }
        guard !paused, remindMinutes > 0 else { return [] }

        var fired: [(PendingApproval, EscalationStep)] = []
        let firstThreshold = TimeInterval(remindMinutes * 60)

        for a in approvals {
            let elapsed = (accumulatedWaitSeconds[a.id] ?? 0) + dt
            accumulatedWaitSeconds[a.id] = elapsed
            let lastStep = firedStepByApproval[a.id] ?? 0

            if elapsed >= 1800 && lastStep < EscalationStep.urgentDot.rawValue {
                firedStepByApproval[a.id] = EscalationStep.urgentDot.rawValue
                fired.append((a, .urgentDot))
            } else if elapsed >= 600 && lastStep < EscalationStep.phonePush.rawValue {
                firedStepByApproval[a.id] = EscalationStep.phonePush.rawValue
                fired.append((a, .phonePush))
            } else if elapsed >= firstThreshold && lastStep < EscalationStep.voiceRemind.rawValue {
                firedStepByApproval[a.id] = EscalationStep.voiceRemind.rawValue
                fired.append((a, .voiceRemind))
            }
        }
        return fired
    }
}
