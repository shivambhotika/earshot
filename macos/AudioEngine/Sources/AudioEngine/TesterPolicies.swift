import Foundation

// MARK: - Tester Fix #1: Pure MicLockPolicy (Off by default, 5s auto-pick window, BT address match only)

public enum MicLockPolicy {
    public static let autoPickWindowSeconds: TimeInterval = 5.0

    public static func shouldSwitchToMacMic(
        isEnabled: Bool,
        connectedNothingBudsAddress: String?,
        currentInputAddress: String?,
        secondsSinceBudsConnected: TimeInterval,
        budsInputRunningSomewhere: Bool,
        isCallActive: Bool,
        userUndidThisConnection: Bool
    ) -> Bool {
        guard isEnabled, !userUndidThisConnection else { return false }
        guard !budsInputRunningSomewhere, !isCallActive else { return false }
        guard secondsSinceBudsConnected >= 0 && secondsSinceBudsConnected <= autoPickWindowSeconds else { return false }
        guard let budsAddr = normalizeAddress(connectedNothingBudsAddress),
              let inputAddr = normalizeAddress(currentInputAddress) else {
            return false
        }
        return budsAddr == inputAddr
    }

    public static func normalizeAddress(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let hex = raw.uppercased().filter { "0123456789ABCDEF".contains($0) }
        return hex.count == 12 ? hex : nil
    }
}

// MARK: - Tester Fix #4: Pure DoneSoundPolicy (Long tasks >= 60s default, 30s coalesce, per-session mute)

public enum DoneSoundMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case longTasksOnly = "LONG TASKS ONLY"
    case everyTurn = "EVERY TURN"
    case off = "OFF"

    public var id: String { rawValue }
}

public struct DoneSoundDecision: Equatable, Sendable {
    public let shouldPlaySound: Bool
    public let coalescedCount: Int
}

public final class DoneSoundPolicy: @unchecked Sendable {
    public let minLongTaskSeconds: TimeInterval
    public let coalesceWindowSeconds: TimeInterval
    private var lastSoundAt: Date? = nil
    private var coalescedSinceLastSound: Int = 0
    public var mutedSessionIDs: Set<String> = []

    public init(minLongTaskSeconds: TimeInterval = 60.0, coalesceWindowSeconds: TimeInterval = 30.0) {
        self.minLongTaskSeconds = minLongTaskSeconds
        self.coalesceWindowSeconds = coalesceWindowSeconds
    }

    public func toggleMute(sessionID: String) {
        if mutedSessionIDs.contains(sessionID) {
            mutedSessionIDs.remove(sessionID)
        } else {
            mutedSessionIDs.insert(sessionID)
        }
    }

    public func evaluate(
        mode: DoneSoundMode,
        sessionID: String,
        turnDurationSeconds: TimeInterval,
        frontmostAppOwnsSession: Bool,
        now: Date = Date()
    ) -> DoneSoundDecision {
        guard mode != .off else { return DoneSoundDecision(shouldPlaySound: false, coalescedCount: 0) }
        guard !mutedSessionIDs.contains(sessionID) else { return DoneSoundDecision(shouldPlaySound: false, coalescedCount: 0) }
        guard !frontmostAppOwnsSession else { return DoneSoundDecision(shouldPlaySound: false, coalescedCount: 0) }
        if mode == .longTasksOnly && turnDurationSeconds < minLongTaskSeconds {
            return DoneSoundDecision(shouldPlaySound: false, coalescedCount: 0)
        }
        if let last = lastSoundAt, now.timeIntervalSince(last) < coalesceWindowSeconds {
            coalescedSinceLastSound += 1
            return DoneSoundDecision(shouldPlaySound: false, coalescedCount: coalescedSinceLastSound)
        }
        lastSoundAt = now
        coalescedSinceLastSound = 1
        return DoneSoundDecision(shouldPlaySound: true, coalescedCount: 1)
    }
}

// MARK: - Tester Fix #5: Pure ShoulderTapPolicy (Off by default, Elevated/Critical only, 2m rate limit, ANC-only)

public enum ShoulderTapPolicy {
    public static let minIntervalSeconds: TimeInterval = 120.0

    public static func shouldPulse(
        isEnabled: Bool,
        isHighRisk: Bool,
        isCallActive: Bool,
        isMeetingQuiet: Bool,
        currentModeIsANC: Bool,
        lastPulseAt: Date?,
        now: Date = Date()
    ) -> Bool {
        guard isEnabled, isHighRisk else { return false }
        guard !isCallActive, !isMeetingQuiet, currentModeIsANC else { return false }
        if let last = lastPulseAt, now.timeIntervalSince(last) < minIntervalSeconds {
            return false
        }
        return true
    }
}

// MARK: - Tester Fix #6: Kokoro Multi-Path `uv` Discovery & Status State Machine

public enum KokoroStatus: Equatable, Sendable {
    case ready
    case uvNotFound
    case modelMissing(String)
    case runtimeNotSetUp
    case lastError(String)

    public var displayLabel: String {
        switch self {
        case .ready: return "READY"
        case .uvNotFound: return "UV NOT FOUND"
        case .modelMissing(let path): return "MODEL MISSING AT \(path)"
        case .runtimeNotSetUp: return "RUNTIME NOT SET UP"
        case .lastError(let line): return "LAST ERROR: \(line)"
        }
    }
}

public enum KokoroDiscovery {
    public static func candidateUVPaths(homeDir: String = NSHomeDirectory()) -> [String] {
        [
            "/opt/homebrew/bin/uv",
            "/usr/local/bin/uv",
            "\(homeDir)/.local/bin/uv",
            "\(homeDir)/.cargo/bin/uv",
        ]
    }

    public static func findUV(homeDir: String = NSHomeDirectory(), fileExists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> String? {
        for path in candidateUVPaths(homeDir: homeDir) {
            if fileExists(path) { return path }
        }
        return nil
    }

    public static func evaluateStatus(
        uvPath: String?,
        venvPythonExists: Bool,
        modelDir: String,
        modelFilesExist: Bool,
        lastErrorLine: String? = nil
    ) -> KokoroStatus {
        if let err = lastErrorLine, !err.isEmpty { return .lastError(err) }
        if !venvPythonExists && uvPath == nil { return .uvNotFound }
        if !modelFilesExist { return .modelMissing(modelDir) }
        if !venvPythonExists { return .runtimeNotSetUp }
        return .ready
    }
}
