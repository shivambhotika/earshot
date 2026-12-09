import AppKit
import CoreAudio
import CoreMediaIO
import Foundation
import IOKit
import IOKit.ps
import AgentBridge

/// Earshot 1.5 ("Aware"): Public-API, read-only macOS hardware & environment watcher.
/// Never changes any system setting, never uses `pmset` or private frameworks, never opens camera/mic.
@MainActor
public final class MacAwarenessController: ObservableObject {
    public static let shared = MacAwarenessController()

    @Published public var config: MacAwarenessConfig {
        didSet { saveConfig() }
    }
    @Published public var activeEvents: [AwareEvent] = [] {
        didSet {
            let safe = coordinator.phoneSafeEvents()
            Self.phoneEventsLock.lock()
            Self._threadSafePhoneEvents = safe
            Self.phoneEventsLock.unlock()
        }
    }
    private static let phoneEventsLock = NSLock()
    private nonisolated(unsafe) static var _threadSafePhoneEvents: [PhoneSafeMacEvent] = []

    public nonisolated static func threadSafePhoneEvents() -> [PhoneSafeMacEvent] {
        phoneEventsLock.lock()
        defer { phoneEventsLock.unlock() }
        return _threadSafePhoneEvents
    }
    @Published public var topEvent: AwareEvent? = nil
    @Published public var mergedSecondaryLine: String? = nil
    @Published public var isCameraOn: Bool = false
    @Published public var isSoundMuted: Bool = false
    @Published public var isOnBattery: Bool = false
    @Published public var batteryPercent: Int = 100
    @Published public var cutOffSessions: [ActiveSessionSnapshotRecord] = []
    @Published public var userPausedKeepAwakeUntilAC: Bool = false
    @Published public var userChoseKeepGoingUntil10: Bool = false

    public let coordinator = MacAwarenessCoordinator()
    public let escalator = LongWaitEscalator()

    /// Wired by `PilotStore` to deliver spoken lines, activity log entries, and urgent away pushes.
    public var onDelivery: ((AwareEvent, AwareDeliveryDecision) -> Void)?
    public var hasActiveAgentsProvider: (() -> Bool)?
    public var activeAgentCountProvider: (() -> Int)?
    public var pendingApprovalsProvider: (() -> [PendingApproval])?
    public var suppressionProvider: (() -> MacAwarenessSuppression)?
    public var onReleaseKeepAwakeRequested: (() -> Void)?

    private var pollTimer: Timer? = nil
    private var sleepStartedAt: Date? = nil
    private var hadAgentsAtSleep: Bool = false
    private var lockedAt: Date? = nil
    private var thermalHotSince: Date? = nil
    private var cameraOnSince: Date? = nil
    private var lastWasOnBattery: Bool? = nil
    private var lastWasLowPower: Bool = false
    private var lastBudsLowAlerted: Bool = false
    private var testAlertIndex: Int = 0

    private init() {
        if let data = UserDefaults.standard.data(forKey: "earshot_mac_awareness_cfg"),
           let decoded = try? JSONDecoder().decode(MacAwarenessConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = MacAwarenessConfig()
        }

        setupWorkspaceNotifications()
        checkRestartRecoveryOnLaunch()
        startPolling()
    }

    private func saveConfig() {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: "earshot_mac_awareness_cfg")
        }
    }

    // MARK: - Actions from Mac Card / Settings

    public func dismissEvent(id: String) {
        coordinator.dismiss(id: id)
        syncPublishedEvents()
    }

    public func performAction(_ action: AwareAction, eventID: String) {
        switch action.kind {
        case .keepGoing:
            userChoseKeepGoingUntil10 = true
            dismissEvent(id: eventID)
        case .releaseKeepAwake:
            userPausedKeepAwakeUntilAC = true
            onReleaseKeepAwakeRequested?()
            dismissEvent(id: eventID)
        case .copyResumeCommand:
            if let cmd = action.payload, !cmd.isEmpty {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(cmd, forType: .string)
            }
            dismissEvent(id: eventID)
        case .reviewNow, .showAgents, .dismiss:
            dismissEvent(id: eventID)
        }
    }

    /// Part 5.1: Fires a clearly labeled TEST event so the user can preview Mac awareness cards & sounds.
    public func fireTestAlert() {
        let samples: [AwareEvent] = [
            AwareEvent(
                kind: .unplugged,
                priority: .heads,
                line: "Unplugged · 2 agents running",
                detail: "About 1 h 08 m of battery left.",
                voiceLine: "Unplugged. Two agents still running.",
                primaryAction: AwareAction(title: "Keep going", kind: .keepGoing),
                secondaryAction: AwareAction(title: "Stop keeping Mac awake", kind: .releaseKeepAwake),
                isTest: true
            ),
            AwareEvent(
                kind: .batterySaver20,
                priority: .urgent,
                line: "Battery at 20% · agents keeping Mac awake",
                detail: "Pick one:",
                voiceLine: "Battery at twenty. Agents are keeping your Mac awake.",
                primaryAction: AwareAction(title: "Keep going", kind: .keepGoing),
                secondaryAction: AwareAction(title: "Let Mac sleep", kind: .releaseKeepAwake),
                isTest: true
            ),
            AwareEvent(
                kind: .wokeFromSleep,
                priority: .heads,
                line: "Your Mac slept for 18 min",
                detail: "2 agents were paused while the lid was closed. They pick up where they left off.",
                voiceLine: "Your Mac slept. Agents were paused.",
                primaryAction: AwareAction(title: "Show agents", kind: .showAgents),
                isTest: true
            )
        ]
        let ev = samples[testAlertIndex % samples.count]
        testAlertIndex += 1
        post(ev)
    }

    /// Persists active sessions for 3.12 Restart Recovery (`0600`, zero prompts/commands).
    public func persistActiveSessionsForRecovery(_ sessions: [AgentSession]) {
        let records = sessions
            .filter { $0.status == .running || $0.status == .waitingApproval }
            .map {
                ActiveSessionSnapshotRecord(
                    sessionID: $0.id,
                    agent: $0.agentName,
                    repo: $0.repoName,
                    cwd: $0.repoPath ?? NSHomeDirectory(),
                    lastEventAt: $0.updatedAt
                )
            }
        RestartRecoveryStore.saveActiveSessions(records)
    }

    /// Part 3.4: Called when earbuds battery updates or disconnects.
    public func handleBudsBatteryUpdate(lowestPercent: Int?, connected: Bool, inEar: Bool = true) {
        guard config.earbudsDying else { return }
        if !connected {
            let pending = pendingApprovalsProvider?().count ?? 0
            if pending > 0 {
                post(AwareEvent(
                    kind: .budsDyingOrDisconnect,
                    priority: .heads,
                    line: "Earbuds disconnected",
                    detail: "Approvals are on the notch and your phone now.",
                    voiceLine: nil,
                    cooldown: 300
                ))
            }
            return
        }
        guard inEar, let pct = lowestPercent else { return }
        if pct >= 30 {
            lastBudsLowAlerted = false
            return
        }
        if pct <= 5 {
            post(AwareEvent(
                kind: .budsDyingOrDisconnect,
                priority: .heads,
                line: "Earbuds almost dead · \(pct)%",
                detail: "Moving approvals to your notch and phone.",
                voiceLine: "Earbuds almost dead. Moving approvals to your phone.",
                cooldown: 1800
            ))
        } else if pct <= 15 && !lastBudsLowAlerted {
            lastBudsLowAlerted = true
            post(AwareEvent(
                kind: .budsDyingOrDisconnect,
                priority: .heads,
                line: "Earbuds low · \(pct)%",
                detail: "When they die, approvals move to your notch and phone.",
                voiceLine: "Earbuds at fifteen percent.",
                cooldown: 3600
            ))
        }
    }

    // MARK: - Internal Posting & Watchers

    public func post(_ event: AwareEvent) {
        let hasActive = hasActiveAgentsProvider?() ?? false
        var sup = suppressionProvider?() ?? MacAwarenessSuppression()
        sup.cameraOn = isCameraOn && config.cameraQuiet
        sup.volumeMuted = isSoundMuted
        let decision = coordinator.submit(event, config: config, hasActiveAgents: hasActive, suppression: sup)
        syncPublishedEvents(mergedLine: decision.mergedSecondaryLine)
        if decision.accepted {
            onDelivery?(event, decision)
        }
    }

    private func syncPublishedEvents(mergedLine: String? = nil) {
        activeEvents = coordinator.currentEvents
        topEvent = coordinator.topEvent
        mergedSecondaryLine = mergedLine
    }

    private func checkRestartRecoveryOnLaunch() {
        let cut = RestartRecoveryStore.detectCutOffSessions()
        guard !cut.isEmpty else { return }
        cutOffSessions = cut
        let firstCmd = cut.first?.resumeCommand()
        let n = cut.count
        post(AwareEvent(
            kind: .restartRecovery,
            priority: .heads,
            line: "\(n) \(n == 1 ? "session was" : "sessions were") cut off when your Mac restarted",
            detail: cut.prefix(2).map { "\($0.agent) · \($0.repo)" }.joined(separator: "  ·  "),
            voiceLine: nil,
            primaryAction: firstCmd.map { AwareAction(title: "Copy resume command", kind: .copyResumeCommand, payload: $0) },
            cooldown: 3600
        ))
    }

    private func setupWorkspaceNotifications() {
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.sleepStartedAt = Date()
                self.hadAgentsAtSleep = self.hasActiveAgentsProvider?() ?? false
            }
        }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let sleptFor = self.sleepStartedAt.map { Date().timeIntervalSince($0) } ?? 0
                let wasActive = self.hadAgentsAtSleep
                self.sleepStartedAt = nil
                self.hadAgentsAtSleep = false
                guard wasActive, sleptFor > 60 else { return }
                let mins = max(1, Int((sleptFor / 60.0).rounded()))
                let closedLid = Self.readAppleClamshellState()
                let reason = closedLid ? "while the lid was closed" : "while your Mac slept"
                let count = max(1, self.activeAgentCountProvider?() ?? 1)
                self.post(AwareEvent(
                    kind: .wokeFromSleep,
                    priority: .heads,
                    line: "Your Mac slept for \(mins) min",
                    detail: "\(count) \(count == 1 ? "agent was" : "agents were") paused \(reason). They pick up where they left off.",
                    voiceLine: "Your Mac slept. Agents were paused.",
                    primaryAction: AwareAction(title: "Show agents", kind: .showAgents),
                    cooldown: 60
                ))
            }
        }

        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.lockedAt = Date() }
        }
        dnc.addObserver(forName: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let locked = self.lockedAt else { return }
                self.lockedAt = nil
                let awaySecs = Date().timeIntervalSince(locked)
                guard awaySecs >= 180 else { return }
                let pending = self.pendingApprovalsProvider?().count ?? 0
                if pending > 0 {
                    let mins = max(3, Int((awaySecs / 60.0).rounded()))
                    self.post(AwareEvent(
                        kind: .welcomeBack,
                        priority: .info,
                        line: "While you were away · \(mins) min",
                        detail: "\(pending) \(pending == 1 ? "approval" : "approvals") waiting for you.",
                        voiceLine: "While you were away: \(pending) waiting.",
                        primaryAction: AwareAction(title: "Review now", kind: .reviewNow),
                        cooldown: 120
                    ))
                }
            }
        }
    }

    private func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollHardwareState()
            }
        }
    }

    private func pollHardwareState() {
        let now = Date()

        // 1. Power & Battery (3.11 & 3.14)
        let power = Self.readBatteryInfo()
        let prevBattery = lastWasOnBattery
        isOnBattery = power.onBattery
        batteryPercent = power.percent
        lastWasOnBattery = power.onBattery

        if !power.onBattery {
            userPausedKeepAwakeUntilAC = false
            userChoseKeepGoingUntil10 = false
            if prevBattery == true {
                coordinator.clear(kind: .unplugged)
                coordinator.clear(kind: .batterySaver20)
                syncPublishedEvents()
            }
        } else {
            let activeCount = activeAgentCountProvider?() ?? 0
            if prevBattery == false && activeCount > 0 {
                let remText = power.minutesRemaining >= 0
                    ? "About \(Self.formatMinutes(power.minutesRemaining)) of battery left."
                    : "Estimating remaining battery."
                post(AwareEvent(
                    kind: .unplugged,
                    priority: (power.minutesRemaining >= 0 && power.minutesRemaining < 30) ? .heads : .info,
                    line: "Unplugged · \(activeCount) \(activeCount == 1 ? "agent" : "agents") running",
                    detail: remText,
                    voiceLine: (power.minutesRemaining >= 0 && power.minutesRemaining < 20) ? "Battery low. Plug in to keep agents going." : nil,
                    primaryAction: AwareAction(title: "OK", kind: .dismiss),
                    secondaryAction: AwareAction(title: "Stop keeping Mac awake", kind: .releaseKeepAwake),
                    cooldown: 600,
                    userCausedSilently: (power.minutesRemaining < 0 || power.minutesRemaining >= 20)
                ))
            }
            if power.percent <= 10 && activeCount > 0 {
                userPausedKeepAwakeUntilAC = true
                onReleaseKeepAwakeRequested?()
                post(AwareEvent(
                    kind: .batterySaver20,
                    priority: .urgent,
                    line: "Battery at \(power.percent)% · released keep-awake",
                    detail: "Let your Mac sleep to save battery. Plug in to continue.",
                    voiceLine: "Battery critical. Releasing keep awake.",
                    cooldown: 600
                ))
            } else if power.percent <= 20 && !userChoseKeepGoingUntil10 && !userPausedKeepAwakeUntilAC && activeCount > 0 {
                post(AwareEvent(
                    kind: .batterySaver20,
                    priority: .urgent,
                    line: "Battery at \(power.percent)% · agents keeping Mac awake",
                    detail: "Pick one:",
                    voiceLine: "Battery at twenty. Agents are keeping your Mac awake.",
                    primaryAction: AwareAction(title: "Keep going", kind: .keepGoing),
                    secondaryAction: AwareAction(title: "Let Mac sleep", kind: .releaseKeepAwake),
                    cooldown: 900
                ))
            }
        }

        // 2. Thermal & Low Power Mode (3.3)
        let thermal = ProcessInfo.processInfo.thermalState
        if thermal == .serious || thermal == .critical {
            if thermalHotSince == nil { thermalHotSince = now }
            if let since = thermalHotSince, now.timeIntervalSince(since) >= 60 {
                post(AwareEvent(
                    kind: .thermalHot,
                    priority: .heads,
                    line: "Your Mac is running hot",
                    detail: "Builds and tests will be slower until it cools down.",
                    voiceLine: thermal == .critical ? "Mac is very hot. Things will be slow." : nil,
                    cooldown: 1800
                ))
            }
        } else {
            thermalHotSince = nil
        }

        let lpm = ProcessInfo.processInfo.isLowPowerModeEnabled
        if lpm && !lastWasLowPower {
            post(AwareEvent(
                kind: .lowPowerMode,
                priority: .info,
                line: "Low Power Mode is on",
                detail: "Agents will run slower. Turn it off in Control Center if you need full speed.",
                voiceLine: nil,
                cooldown: 3600
            ))
        }
        lastWasLowPower = lpm

        // 3. Camera On (3.9, CoreMediaIO IsRunningSomewhere only — never opens camera)
        let camRunning = Self.isAnyCameraRunning()
        if camRunning {
            if cameraOnSince == nil { cameraOnSince = now }
            if let since = cameraOnSince, now.timeIntervalSince(since) >= 3.0 {
                isCameraOn = true
            }
        } else {
            cameraOnSince = nil
            isCameraOn = false
        }

        // 4. Default Output Volume / Mute (3.7, read-only)
        isSoundMuted = Self.isDefaultOutputMutedOrNearZero()

        // 5. Long-wait approval escalation (3.10)
        let approvals = pendingApprovalsProvider?() ?? []
        let sup = suppressionProvider?() ?? MacAwarenessSuppression()
        let paused = isCameraOn || sup.presenting || sup.focusMode
        let escalations = escalator.tick(approvals: approvals, dt: 5.0, remindMinutes: config.escalationMinutes, paused: paused)
        for (a, step) in escalations {
            switch step {
            case .voiceRemind:
                post(AwareEvent(
                    kind: .longWaitEscalation,
                    priority: .heads,
                    line: "\(a.agentName) is still waiting on \(a.repoName)",
                    detail: a.humanizedSummary,
                    voiceLine: "\(a.agentName) is still waiting on \(a.repoName).",
                    primaryAction: AwareAction(title: "Review now", kind: .reviewNow),
                    cooldown: 10
                ))
            case .phonePush:
                post(AwareEvent(
                    kind: .longWaitEscalation,
                    priority: .urgent,
                    line: "\(a.agentName) waiting 10 min",
                    detail: a.humanizedSummary,
                    voiceLine: nil,
                    primaryAction: AwareAction(title: "Review now", kind: .reviewNow),
                    cooldown: 10
                ))
            case .urgentDot:
                post(AwareEvent(
                    kind: .longWaitEscalation,
                    priority: .urgent,
                    line: "\(a.agentName) waiting · 30 min",
                    detail: a.humanizedSummary,
                    voiceLine: nil,
                    primaryAction: AwareAction(title: "Review now", kind: .reviewNow),
                    cooldown: 10
                ))
            }
        }
    }

    // MARK: - Read-Only Public macOS System Probes

    private static func readBatteryInfo() -> (onBattery: Bool, percent: Int, minutesRemaining: Int) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            return (false, 100, -1)
        }
        for ps in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any] else { continue }
            let state = desc[kIOPSPowerSourceStateKey as String] as? String ?? ""
            let cap = desc[kIOPSCurrentCapacityKey as String] as? Int ?? 100
            let tte = desc[kIOPSTimeToEmptyKey as String] as? Int ?? -1
            return (state == kIOPSBatteryPowerValue, cap, tte)
        }
        return (false, 100, -1)
    }

    private static func readAppleClamshellState() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        if let prop = IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool {
            return prop
        }
        return false
    }

    /// CoreMediaIO read-only check (`kCMIODevicePropertyDeviceIsRunningSomewhere`). Never opens any camera.
    private static func isAnyCameraRunning() -> Bool {
        var propAddr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var dataSize: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &propAddr, 0, nil, &dataSize) == noErr,
              dataSize > 0 else { return false }
        let count = Int(dataSize) / MemoryLayout<CMIODeviceID>.stride
        var devices = [CMIODeviceID](repeating: 0, count: count)
        var dataUsed: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &propAddr, 0, nil, dataSize, &dataUsed, &devices) == noErr else {
            return false
        }
        var runAddr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        for dev in devices {
            var isRunning: UInt32 = 0
            var used: UInt32 = 0
            if CMIOObjectGetPropertyData(dev, &runAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &isRunning) == noErr,
               isRunning != 0 {
                return true
            }
        }
        return false
    }

    /// CoreAudio read-only mute / low-volume (< 6%) check on default output device. Never changes volume.
    private static func isDefaultOutputMutedOrNearZero() -> Bool {
        var devID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devID) == noErr,
              devID != kAudioObjectUnknown else { return false }

        var muteVal: UInt32 = 0
        var muteSize = UInt32(MemoryLayout<UInt32>.size)
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(devID, &muteAddr, 0, nil, &muteSize, &muteVal) == noErr, muteVal != 0 {
            return true
        }

        var vol: Float32 = 1.0
        var volSize = UInt32(MemoryLayout<Float32>.size)
        for elem in [kAudioObjectPropertyElementMain, AudioObjectPropertyElement(1)] {
            var volAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: elem
            )
            if AudioObjectGetPropertyData(devID, &volAddr, 0, nil, &volSize, &vol) == noErr {
                return vol < 0.06
            }
        }
        return false
    }

    private static func formatMinutes(_ totalMins: Int) -> String {
        let h = totalMins / 60
        let m = totalMins % 60
        if h > 0 { return String(format: "%d h %02d m", h, m) }
        return "\(m) min"
    }
}
