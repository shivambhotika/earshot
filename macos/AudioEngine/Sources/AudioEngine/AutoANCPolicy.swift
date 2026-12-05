import Foundation

public enum AutoANCTrigger: String, CaseIterable, Codable, Hashable, Sendable {
    case meeting
    case focus
    case longRun

    /// Priority: meeting (3) > focus (2) > longRun (1)
    public var priority: Int {
        switch self {
        case .meeting: return 3
        case .focus: return 2
        case .longRun: return 1
        }
    }

    public var chipLabel: String {
        switch self {
        case .meeting: return "MEETING"
        case .focus: return "FOCUS"
        case .longRun: return "RUN"
        }
    }
}

public enum AutoANCModeChoice: String, CaseIterable, Codable, Equatable, Sendable {
    case off = "OFF"
    case ancHigh = "ANC HIGH"
    case transparency = "TRANSPARENCY"
}

public struct AutoANCConfig: Equatable, Codable, Sendable {
    public var enabled: Bool
    public var focusMode: AutoANCModeChoice
    public var longRunMode: AutoANCModeChoice
    public var meetingMode: AutoANCModeChoice

    public init(
        enabled: Bool = false,
        focusMode: AutoANCModeChoice = .ancHigh,
        longRunMode: AutoANCModeChoice = .ancHigh,
        meetingMode: AutoANCModeChoice = .transparency
    ) {
        self.enabled = enabled
        self.focusMode = focusMode
        self.longRunMode = longRunMode
        self.meetingMode = meetingMode
    }

    public func target(for trigger: AutoANCTrigger) -> AutoANCModeChoice {
        switch trigger {
        case .focus: return focusMode
        case .longRun: return longRunMode
        case .meeting: return meetingMode
        }
    }
}

public struct AutoANCAction: Equatable, Sendable {
    public let mode: AutoANCModeChoice
    public let chipText: String
    public let isRestore: Bool

    public init(mode: AutoANCModeChoice, chipText: String, isRestore: Bool = false) {
        self.mode = mode
        self.chipText = chipText
        self.isRestore = isRestore
    }
}

/// Pure, unit-tested Auto Noise Control policy.
/// - Off by default.
/// - User always wins: any external noise-mode change during an active trigger pauses auto until that trigger ends.
/// - Priority: meeting > focus > longRun. Restores original mode only when ALL triggers end.
/// - Rate-limited to at most 1 auto write per 30 seconds; defers while TTS/recording is active.
public struct AutoANCPolicy: Sendable {
    public let minWriteInterval: TimeInterval
    public private(set) var activeTriggers: Set<AutoANCTrigger> = []
    public private(set) var overriddenTriggers: Set<AutoANCTrigger> = []
    public private(set) var savedBeforeFirstTrigger: AutoANCModeChoice?
    public private(set) var lastWriteAt: Date?
    public private(set) var deferredAction: AutoANCAction?

    public init(minWriteInterval: TimeInterval = 30.0) {
        self.minWriteInterval = minWriteInterval
    }

    /// Call when the user manually changes ANC (phone app, bud gesture, notch) so user always wins.
    public mutating func noteExternalUserChange() {
        overriddenTriggers.formUnion(activeTriggers)
        deferredAction = nil
    }

    public mutating func evaluate(
        config: AutoANCConfig,
        activeTriggers nextTriggers: Set<AutoANCTrigger>,
        budsConnected: Bool,
        supportsANC: Bool,
        supportsTransparency: Bool,
        currentMode: AutoANCModeChoice,
        isSpeakingOrRecording: Bool,
        now: Date
    ) -> AutoANCAction? {
        guard config.enabled, budsConnected else {
            activeTriggers = nextTriggers
            if nextTriggers.isEmpty {
                overriddenTriggers.removeAll()
                savedBeforeFirstTrigger = nil
            }
            return nil
        }

        let ended = activeTriggers.subtracting(nextTriggers)
        overriddenTriggers.subtract(ended)

        if activeTriggers.isEmpty && !nextTriggers.isEmpty {
            savedBeforeFirstTrigger = currentMode
        }
        activeTriggers = nextTriggers

        // Determine desired action
        let candidate: AutoANCAction?
        if nextTriggers.isEmpty {
            if let saved = savedBeforeFirstTrigger {
                savedBeforeFirstTrigger = nil
                let wasOverridden = !overriddenTriggers.isEmpty
                overriddenTriggers.removeAll()
                candidate = wasOverridden ? nil : AutoANCAction(mode: saved, chipText: "\(saved.rawValue) · RESTORED", isRestore: true)
            } else {
                candidate = nil
            }
        } else {
            guard let winner = nextTriggers.max(by: { $0.priority < $1.priority }) else { return nil }
            if overriddenTriggers.contains(winner) {
                return nil
            }
            let target = config.target(for: winner)
            if target == .ancHigh && !supportsANC { return nil }
            if target == .transparency && !supportsTransparency { return nil }
            if target == currentMode { return nil }
            candidate = AutoANCAction(mode: target, chipText: "\(target.rawValue) · \(winner.chipLabel)", isRestore: false)
        }

        let actionToApply = candidate ?? deferredAction
        guard let action = actionToApply else { return nil }

        if isSpeakingOrRecording {
            deferredAction = action
            return nil
        }

        if let last = lastWriteAt, now.timeIntervalSince(last) < minWriteInterval {
            deferredAction = action
            return nil
        }

        deferredAction = nil
        lastWriteAt = now
        return action
    }
}
