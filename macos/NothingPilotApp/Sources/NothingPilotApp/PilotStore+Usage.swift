import Foundation
import AgentBridge

/// Earshot 1.4 ("How much is left"): Manages local Claude & Codex usage, pace warnings,
/// dormant pill mode, and byte-for-byte reversible Claude `statusLine` setup.
@MainActor
public final class UsageController: ObservableObject {
    public static let shared = UsageController()

    @Published public var dormantPillRightMode: DormantPillRightMode {
        didSet { UserDefaults.standard.set(dormantPillRightMode.rawValue, forKey: "earshot_pill_right_mode") }
    }
    @Published public var resetPingEnabled: Bool {
        didSet { UserDefaults.standard.set(resetPingEnabled, forKey: "earshot_usage_reset_ping") }
    }
    @Published public var aggregate: UsageAggregateSnapshot = UsageAggregateSnapshot() {
        didSet {
            Self.aggregateLock.lock()
            Self._threadSafeAggregate = aggregate
            Self.aggregateLock.unlock()
        }
    }
    private static let aggregateLock = NSLock()
    private nonisolated(unsafe) static var _threadSafeAggregate = UsageAggregateSnapshot()

    public nonisolated static func threadSafeAggregate() -> UsageAggregateSnapshot {
        aggregateLock.lock()
        defer { aggregateLock.unlock() }
        return _threadSafeAggregate
    }
    @Published public var activeWarningBanner: UsageWarningEvent? = nil
    @Published public var statuslineState: ClaudeStatuslineInstallState = .notInstalled
    @Published public var setupStatusMessage: String? = nil

    public let codexWatcher = CodexUsageWatcher()
    public let warningEngine = UsagePaceWarningEngine()
    private var pollTimer: Timer? = nil

    /// Callback wired by `PilotStore` to play calm earcon / TTS while respecting Focus, calls, and presenting mode.
    public var onCalmWarning: ((UsageWarningEvent) -> Void)?

    private init() {
        if let raw = UserDefaults.standard.string(forKey: "earshot_pill_right_mode"),
           let mode = DormantPillRightMode(rawValue: raw) {
            self.dormantPillRightMode = mode
        } else {
            self.dormantPillRightMode = .auto
        }
        if UserDefaults.standard.object(forKey: "earshot_usage_reset_ping") != nil {
            self.resetPingEnabled = UserDefaults.standard.bool(forKey: "earshot_usage_reset_ping")
        } else {
            self.resetPingEnabled = true
        }

        refreshStatuslineState()
        if let savedClaude = UsageDiskStore.loadClaude() {
            self.aggregate.claude = savedClaude
            if let sid = savedClaude.sessionID, let ctx = savedClaude.contextUsedPercentage {
                self.aggregate.sessionContextByID[sid] = ctx
            }
        }
        pollCodexAndDisk()
        startPolling()
    }

    private var claudeSettingsURL: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/settings.json")
    }

    public func refreshStatuslineState() {
        statuslineState = ClaudeStatuslineInstaller.inspect(settingsURL: claudeSettingsURL)
    }

    public func installClaudeStatusline(wrapExisting: Bool) {
        let binPath = "/usr/local/bin/earshot"
        do {
            _ = try ClaudeStatuslineInstaller.install(
                settingsURL: claudeSettingsURL,
                backupURL: UsageDiskStore.statuslineBackupURL,
                earshotBinaryPath: FileManager.default.isExecutableFile(atPath: binPath) ? binPath : "\(NSHomeDirectory())/.local/bin/earshot",
                wrapExisting: wrapExisting
            )
            refreshStatuslineState()
            setupStatusMessage = wrapExisting ? "Wrapped your existing statusLine safely." : "Claude usage enabled."
        } catch {
            setupStatusMessage = error.localizedDescription
        }
    }

    public func uninstallClaudeStatusline() {
        do {
            try ClaudeStatuslineInstaller.uninstall(
                settingsURL: claudeSettingsURL,
                backupURL: UsageDiskStore.statuslineBackupURL
            )
            refreshStatuslineState()
            setupStatusMessage = "Restored previous ~/.claude/settings.json."
        } catch {
            setupStatusMessage = error.localizedDescription
        }
    }

    /// Whether the dormant pill right side should display Usage instead of Battery right now.
    public func shouldShowUsageInDormantPill(at now: Date = Date()) -> Bool {
        guard aggregate.highestFiveHour(at: now) != nil else { return false }
        switch dormantPillRightMode {
        case .battery: return false
        case .usage: return true
        case .auto: return aggregate.anyFiveHourAtOrAbove(70.0, at: now)
        }
    }

    public func ingestClaude(_ snap: ClaudeStatuslineSnapshot) {
        aggregate.claude = snap
        if let sid = snap.sessionID, let ctx = snap.contextUsedPercentage {
            aggregate.sessionContextByID[sid] = ctx
        }
        UsageDiskStore.saveClaude(snap)
        evaluateWarnings()
    }

    public func pollCodexAndDisk() {
        if let diskClaude = UsageDiskStore.loadClaude() {
            if aggregate.claude == nil || diskClaude.observedAt > (aggregate.claude?.observedAt ?? .distantPast) {
                aggregate.claude = diskClaude
                if let sid = diskClaude.sessionID, let ctx = diskClaude.contextUsedPercentage {
                    aggregate.sessionContextByID[sid] = ctx
                }
            }
        }
        let codexSnap = codexWatcher.pollDisk()
        aggregate.codex = codexSnap
        aggregate.codexFormatUnavailable = codexWatcher.isFormatUnavailable
        evaluateWarnings()
    }

    private func evaluateWarnings() {
        let now = Date()
        let codex5h = aggregate.codex?.fiveHour?.effectivePercentage(at: now)

        if let c = aggregate.claude {
            let events = warningEngine.evaluate(
                provider: "Claude",
                fiveHour: c.fiveHour,
                sevenDay: c.sevenDay,
                codexFiveHourPercent: codex5h,
                resetPingEnabled: resetPingEnabled,
                now: now
            )
            // Bug 0.5: Keep only the highest-priority event per provider per tick
            if let top = events.max(by: { $0.kind.priorityRank < $1.kind.priorityRank }) {
                activeWarningBanner = top
                onCalmWarning?(top)
            }
        }
        if !aggregate.codexFormatUnavailable, let x = aggregate.codex {
            let events = warningEngine.evaluate(
                provider: "Codex",
                fiveHour: x.fiveHour,
                sevenDay: x.sevenDay,
                codexFiveHourPercent: nil,
                resetPingEnabled: resetPingEnabled,
                now: now
            )
            if let top = events.max(by: { $0.kind.priorityRank < $1.kind.priorityRank }) {
                activeWarningBanner = top
                onCalmWarning?(top)
            }
        }
    }

    private func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollCodexAndDisk()
            }
        }
    }
}
