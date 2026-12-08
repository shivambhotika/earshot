import Foundation
import AppKit
import AgentBridge

/// Manages "After the meeting" (Part M), Session Notes (Part N), and Away Card export (Part K).
/// All features start OFF by default and never run fetches, prompts, or notes until enabled.
@MainActor
public final class AfterMeetingController: ObservableObject {
    public static let shared = AfterMeetingController()

    @Published public var config: AfterMeetingConfig {
        didSet { saveConfig() }
    }
    @Published public var sessionNoteConfig: SessionNoteConfig {
        didSet { saveNoteConfig() }
    }
    @Published public var awayCardIncludeProjectName: Bool {
        didSet { UserDefaults.standard.set(awayCardIncludeProjectName, forKey: "earshot_away_card_project") }
    }

    // Setup check rows (M2)
    @Published public var claudeInstalled: Bool = false
    @Published public var detectedGranolaServers: [String] = []
    @Published public var statusNotice: String? = nil

    // Active runtime state (M4, M5, M6)
    @Published public var activeBatch: MeetingTaskBatch? = nil
    @Published public var activeCatchUp: CatchUpSummary? = nil
    @Published public var dirtyRepoWarning: (batch: MeetingTaskBatch, repoPath: String)? = nil

    public let retryScheduler: MeetingRetryScheduler
    public let catchUp = CatchUpCoordinator()
    private var activePollTask: Task<Void, Never>? = nil

    private init() {
        let handledURL = PilotSecretStore.appSupportDir.appendingPathComponent("handled-meetings.json")
        self.retryScheduler = MeetingRetryScheduler(storageURL: handledURL)

        if let data = UserDefaults.standard.data(forKey: "earshot_after_meeting_cfg"),
           let decoded = try? JSONDecoder().decode(AfterMeetingConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = AfterMeetingConfig() // enabled = false by default
        }

        if let data = UserDefaults.standard.data(forKey: "earshot_session_note_cfg"),
           let decoded = try? JSONDecoder().decode(SessionNoteConfig.self, from: data) {
            self.sessionNoteConfig = decoded
        } else {
            self.sessionNoteConfig = SessionNoteConfig() // enabled = false by default
        }

        self.awayCardIncludeProjectName = UserDefaults.standard.bool(forKey: "earshot_away_card_project")
    }

    private func saveConfig() {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: "earshot_after_meeting_cfg")
        }
    }

    private func saveNoteConfig() {
        if let data = try? JSONEncoder().encode(sessionNoteConfig) {
            UserDefaults.standard.set(data, forKey: "earshot_session_note_cfg")
        }
    }

    /// M2: Checks Claude Code installation and Granola MCP connector via `claude mcp list`.
    public func refreshPrerequisites() {
        Task.detached(priority: .utility) {
            let hasClaude = Self.runShellOutput("/usr/bin/env", args: ["claude", "--version"]) != nil
            let mcpOut = Self.runShellOutput("/usr/bin/env", args: ["claude", "mcp", "list"]) ?? ""
            let servers = GranolaMCPDiscovery.parseGranolaServers(fromMCPList: mcpOut)
            await MainActor.run {
                self.claudeInstalled = hasClaude
                self.detectedGranolaServers = servers
                if self.config.granolaServerName == nil, let first = servers.first {
                    self.config.granolaServerName = first
                }
            }
        }
    }

    /// M3: Starts the [+60s, +3m, +6m, +10m] retry schedule when a meeting ends (no-op if disabled).
    public func handleMeetingEnded(immediateFirstCheck: Bool = false) {
        guard config.enabled else { return }
        activePollTask?.cancel()
        statusNotice = "Checking Granola for new meeting notes…"

        let cfg = self.config
        activePollTask = Task {
            let offsets: [TimeInterval] = immediateFirstCheck ? [0, 60, 180, 360, 600] : MeetingRetryScheduler.retryOffsetsSeconds
            var lastOffset: TimeInterval = 0
            for offset in offsets {
                let delta = max(0, offset - lastOffset)
                lastOffset = offset
                if delta > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(delta * 1_000_000_000))
                }
                if Task.isCancelled { return }
                if let batch = await Self.fetchMeetingTasksHeadless(config: cfg) {
                    if case .stopWithNewBatch(let fresh) = self.retryScheduler.evaluatePollResult(batch) {
                        self.activeBatch = fresh
                        self.statusNotice = nil
                        return
                    }
                }
            }
            self.statusNotice = "No new Granola notes yet."
        }
    }

    /// M5: Starts Claude Code in a new terminal tab with `--permission-mode default`.
    /// Refuses silently-dirty repos until confirmed on screen (`dirtyRepoWarning`).
    public func startSelectedTasks(repoPathOverride: String? = nil, forceIfDirty: Bool = false) {
        guard let batch = activeBatch else { return }
        let selected = batch.tasks.filter(\.selected)
        guard !selected.isEmpty else { return }
        guard let repo = repoPathOverride ?? config.defaultRepoPath, !repo.isEmpty else {
            statusNotice = "Pick a default project folder in Settings -> Advanced."
            return
        }
        if !forceIfDirty && MeetingRepoLauncher.hasUncommittedChanges(repoPath: repo) {
            dirtyRepoWarning = (batch: batch, repoPath: repo)
            return
        }
        dirtyRepoWarning = nil
        let ok = MeetingRepoLauncher.launchInNewTerminalTab(
            repoPath: repo,
            meetingID: batch.meeting.id,
            meetingTitle: batch.meeting.title,
            tasks: selected
        )
        if ok {
            activeBatch = nil
            statusNotice = "Started \(selected.count) tasks in Claude Code."
        } else {
            statusNotice = "Could not open Terminal. Check Automation permissions."
        }
    }

    public func dismissActiveBatch() {
        activeBatch = nil
        dirtyRepoWarning = nil
    }

    /// Part N: Copies the latest catch-up/session summary as redacted Markdown.
    public func copySessionNoteMarkdown(repoName: String, finalMessage: String = "") {
        let input = SessionNoteInput(
            repoName: repoName,
            title: activeCatchUp?.meetingBatch?.meeting.title ?? "Earshot Session",
            meetingTitle: activeCatchUp?.meetingBatch?.meeting.title,
            tasks: activeCatchUp?.meetingBatch?.tasks.map { ($0.text, $0.selected) } ?? [],
            approvals: activeCatchUp.map {
                [
                    SessionNoteApprovalSummary(riskTier: .safe, decidedByChannel: "ears", count: $0.safeApprovalsFromEars),
                    SessionNoteApprovalSummary(riskTier: .elevated, decidedByChannel: "screen", count: $0.riskyPendingOnScreen)
                ]
            } ?? [],
            finalAgentMessage: finalMessage
        )
        let md = SessionNoteWriter.renderMarkdown(input)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(md, forType: .string)
        statusNotice = "Copied session note as Markdown."
    }

    /// Part K: Renders 1200x675 & 1080x1080 Away Card PNGs to ~/Downloads and copies to clipboard.
    public func shareAwayCard(projectName: String?) {
        let cu = activeCatchUp ?? CatchUpSummary(awayMinutes: 15, completedTasks: 1, safeApprovalsFromEars: 1, riskyPendingOnScreen: 0)
        let stats = AwayCardStats(
            awayMinutes: cu.awayMinutes,
            tasksDone: cu.completedTasks,
            safeStepsFromEars: cu.safeApprovalsFromEars,
            riskyStepsOnScreen: cu.riskyPendingOnScreen,
            projectName: projectName,
            includeProjectName: awayCardIncludeProjectName
        )
        let res = AwayCardRenderer.exportToDownloadsAndClipboard(stats: stats)
        statusNotice = res.landscapeURL != nil
            ? "Away card copied to clipboard & saved to ~/Downloads."
            : "Could not render Away card."
    }

    // MARK: - Headless Read-Only Fetch Helper

    private nonisolated static func fetchMeetingTasksHeadless(config: AfterMeetingConfig) async -> MeetingTaskBatch? {
        let args = MeetingCommandBuilder.buildFetchArguments(
            allowedReadTools: config.approvedReadTools,
            onlyMyTasks: config.onlyMyTasks
        )
        guard let output = runShellOutput("/usr/bin/env", args: ["claude"] + args, env: MeetingCommandBuilder.fetchEnvironment()),
              let data = output.data(using: .utf8) else {
            return nil
        }
        // Claude `--output-format json` wraps the assistant text in `result`; handle both direct JSON and wrapped JSON.
        if let batch = try? MeetingTaskValidator.parseAndValidate(data) {
            return batch
        }
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let innerStr = obj["result"] as? String,
           let innerData = innerStr.data(using: .utf8),
           let batch = try? MeetingTaskValidator.parseAndValidate(innerData) {
            return batch
        }
        return nil
    }

    private nonisolated static func runShellOutput(_ path: String, args: [String], env: [String: String]? = nil) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        if let env { proc.environment = env }
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
        } catch {
            return nil
        }
    }
}
