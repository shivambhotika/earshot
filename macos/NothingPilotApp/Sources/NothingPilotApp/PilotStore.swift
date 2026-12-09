import Foundation
import SwiftUI
import Observation
import Network
import NothingProtocol
import AgentBridge
import AudioEngine

public enum CockpitTab: String, CaseIterable, Identifiable {
    case agents = "PILOT"
    case nothingX = "BUDS"
    case audio = "VOICE"

    public var id: String { rawValue }
}

public enum CockpitScreen: Equatable {
    case main
    case pairing
    case settings
}

public enum AppAppearanceMode: String, CaseIterable, Identifiable {
    case auto = "AUTO"
    case dark = "DARK"
    case light = "LIGHT"

    public var id: String { rawValue }
}

public enum EarbudAudioMode: String, CaseIterable, Identifiable {
    case silent = "SILENT"
    case earcons = "SOUNDS"
    case fullTTS = "VOICE"

    public var id: String { rawValue }
}

@MainActor
@Observable
public final class PilotStore {
    // Hardware state
    public var deviceState = NothingDeviceState()
    public var useSimulator = false

    // UI state (Nothing Design System v3.0 — follows system appearance by default)
    public var appearanceMode: AppAppearanceMode = .auto {
        didSet { UserDefaults.standard.set(appearanceMode.rawValue, forKey: "np_appearance_mode") }
    }
    public var isDarkMode: Bool {
        switch appearanceMode {
        case .dark: return true
        case .light: return false
        case .auto:
            let best = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
            return best != .aqua
        }
    }
    public var claudeHookSetupMessage: String? = nil
    public var focusPinnedSteerTrigger: Int = 0
    public var isHoldingKeyboardApprove: Bool = false
    public var hasUserClickedNotchSinceExpand: Bool = false
    public var pinnedApprovalShownAt: Date = .distantPast
    private var lastPinnedApprovalID: String? = nil
    private var keyboardHoldWorkItem: DispatchWorkItem?

    // Phase 2: Login item, Touch ID, Battery Alerts, Snooze, Today History & Health Check
    public var loginItemStatus: LoginItemManager.Status = LoginItemManager.currentStatus()
    public var touchIDForCriticalEnabled: Bool = LocalAuthenticationGate.isAvailable {
        didSet { UserDefaults.standard.set(touchIDForCriticalEnabled, forKey: "np_touchid_critical") }
    }
    public var hasLowBattery: Bool = false
    private var batteryAlerts = BatteryAlertTracker()

    public var snoozeUntil: Date? = nil {
        didSet {
            if let snoozeUntil {
                UserDefaults.standard.set(snoozeUntil.timeIntervalSince1970, forKey: "np_snooze_until")
            } else {
                UserDefaults.standard.removeObject(forKey: "np_snooze_until")
            }
        }
    }
    public var isSnoozed: Bool {
        guard let until = snoozeUntil else { return false }
        return until > Date()
    }
    public var snoozeRemainingMinutes: Int {
        guard let until = snoozeUntil else { return 0 }
        return max(0, Int(ceil(until.timeIntervalSinceNow / 60.0)))
    }
    public var showSnoozePicker: Bool = false

    public let historyStore = DailyHistoryStore()
    public var todaySessions: [DailySessionSummary] = []
    public var healthChecks: [HealthCheckItem] = []
    private let criticalAuth: CriticalAuthenticator = LocalAuthenticationGate()
    public var isExpanded = false {
        didSet {
            media.isNotchExpanded = isExpanded
            if !isExpanded {
                hasUserClickedNotchSinceExpand = false
                cancelKeyboardApproveHold()
                if activeScreen == .pairing {
                    closePairingView()
                } else if activeScreen == .settings {
                    activeScreen = .main
                    pairingStatusOverride = nil
                }
            }
        }
    }
    public var activeScreen: CockpitScreen = .main {
        didSet {
            onPairingVisibilityChanged?(activeScreen == .pairing)
        }
    }
    public var selectedTab: CockpitTab = .agents
    public var pairingStatusOverride: String? = nil
    /// Part B1: one-time v3 pairing URL (nil when pairing sheet is closed or expired).
    public var activePairingURL: String? = nil
    public var pairingSecondsRemaining: Int = 0
    /// Part B1: on-screen-only notch approval when a phone claims a one-time token.
    public var pendingPairingClaim: PendingPairingClaim? = nil
    private var pairingCountdownTask: Task<Void, Never>?
    public var onPairingVisibilityChanged: ((Bool) -> Void)?
    public var hasEverPairedPhone: Bool = UserDefaults.standard.bool(forKey: "np_ever_paired_phone")
    public var lanIPv4: String? = NetworkAddressHelper.localWiFiIPv4()
    public var isBridgeRunning: Bool = false
    public var bridgeErrorMessage: String? = nil

    // Ring My Buds state (auto-resets after 30s and on disconnect)
    public var isRingingLeft = false
    public var isRingingRight = false
    public var pendingRingConfirmation: RingSide? = nil
    private var ringAutoResetWorkItem: DispatchWorkItem?

    // Agent Bridge state
    public var agentSnapshot = AgentBridgeSnapshot()
    public var activePinchApprovalID: String?
    public var statusMessage: String = "[READY]"

    // Desktop & Audio UX settings (0.2.4: off by default — Non-Intrusive Defaults)
    public var micLockEnabled = false {
        didSet {
            micLock.isEnabled = micLockEnabled
            UserDefaults.standard.set(micLockEnabled, forKey: "np_miclock")
            UserDefaults.standard.set(true, forKey: "np_miclock_userset")
        }
    }
    public var lockedMicName: String { micLock.lockedMicName ?? "MacBook Mic" }
    public var micOverrideChipText: String? = nil

    // Audio / Agent UX settings
    public var audioMode: EarbudAudioMode = .fullTTS {
        didSet { UserDefaults.standard.set(audioMode.rawValue, forKey: "np_audio_mode") }
    }
    public var spatialEarconsEnabled = true {
        didSet { UserDefaults.standard.set(spatialEarconsEnabled, forKey: "np_spatial_earcons") }
    }
    public var physicalANCTapEnabled = false {
        didSet {
            UserDefaults.standard.set(physicalANCTapEnabled, forKey: "np_anc_tap")
            UserDefaults.standard.set(true, forKey: "np_anctap_userset")
        }
    }
    public var doneSoundMode: DoneSoundMode = .longTasksOnly {
        didSet {
            UserDefaults.standard.set(doneSoundMode.rawValue, forKey: "np_done_sound_mode")
            UserDefaults.standard.set(true, forKey: "np_donesound_userset")
        }
    }
    public var mutedSessionIDs: Set<String> = []
    public var doneCoalesceText: String? = nil
    private var doneSoundPolicy = DoneSoundPolicy()
    private var lastShoulderTapAt: Date? = nil

    // 0.2.4 Tester #3, #6, S2, S6, S8, S9, Part 2.2-2.4 state
    public var defaultsMigrationNotice: String? = nil
    public var watchNonCLIClaudeApps: Bool = false {
        didSet {
            UserDefaults.standard.set(watchNonCLIClaudeApps, forKey: "np_watch_noncli_claude")
            agentServer.setAllowOtherClaudeApps(watchNonCLIClaudeApps)
        }
    }
    public var kokoroFallbackNotice: String? = nil
    public var kokoroStatus: KokoroStatus = .runtimeNotSetUp
    public var legacyV1ClientWarning: String? = nil
    public var pendingIncomingHandoff: IncomingHandoffItem? = nil
    public var pairedDevices: [PairedDeviceRecord] = []
    public var updateChannel: String = "stable" {
        didSet { UserDefaults.standard.set(updateChannel, forKey: "np_update_channel") }
    }
    public var tailscaleMagicDNS: String? = nil
    public var networkTrustInfo: NetworkTrustManager.NetworkInfo = NetworkTrustManager.NetworkInfo(
        fingerprint: "", gatewayIP: nil, gatewayMAC: nil, subnet: nil, trust: .public
    )
    public var advertiseOnCurrentNetwork: Bool = false
    public var selectedApprovalID: String? = nil
    public var onboardingDismissed: Bool = UserDefaults.standard.bool(forKey: "np_onboarding_dismissed") {
        didSet { UserDefaults.standard.set(onboardingDismissed, forKey: "np_onboarding_dismissed") }
    }
    public var whatsNew10Dismissed: Bool = UserDefaults.standard.bool(forKey: "np_whats_new_1_0_dismissed") {
        didSet { UserDefaults.standard.set(whatsNew10Dismissed, forKey: "np_whats_new_1_0_dismissed") }
    }
    public var standardBTHeadphones: StandardBluetoothHeadphoneInfo? = nil
    public var tailscaleServeActive: Bool = false
    public var tailscaleServeMessage: String? = nil
    public var installedAgentStatuses: [String: Bool] = [:]
    public var harnessPolicies: [HarnessPolicy] = []
    public var localLANHTTPSBundle: LocalLANHTTPSBundle? = nil
    public var localLANHTTPSMessage: String? = nil
    public var airPodsHeadGesturesEnabled: Bool = UserDefaults.standard.bool(forKey: "np_airpods_head_gestures") {
        didSet { UserDefaults.standard.set(airPodsHeadGesturesEnabled, forKey: "np_airpods_head_gestures") }
    }
    public var gitCheckpoints: [GitCheckpointRecord] = []
    public var isPushToSteerRecording: Bool = false
    private let networkTrustManager = NetworkTrustManager()
    private var lastConnectedBudsAddress: String? = nil
    public var forcePhoneMode = false {
        didSet { UserDefaults.standard.set(forcePhoneMode, forKey: "np_force_phone") }
    }
    public var awayAfterMinutes: Int = 5 {
        didSet { UserDefaults.standard.set(awayAfterMinutes, forKey: "np_away_minutes") }
    }
    public var detectedTailscaleIP: String? = nil
    public var lastHandoffPreview: String? = nil
    public var tailscaleAddress: String = "" {
        didSet {
            UserDefaults.standard.set(tailscaleAddress, forKey: "np_tailscale_address")
            refreshLANAddress()
        }
    }
    public var presenceState: PresenceState = .atDesk
    public var presenceReason: String = "At desk"
    public var returnToDeskRecap: String? = nil
    private var presenceTracker = PresenceTransitionTracker(initial: .atDesk)
    private var bothBudsNotWornSince: Date? = nil

    // Phase 6: Listen-only wear-status capture (NEVER sends any new opcode!)
    public var isCapturingWearFrames: Bool = false
    public var wearCaptureFilePath: String? = nil
    public var wearCaptureMarkerCount: Int = 0
    public var wearCaptureSummary: String? = nil
    private var wearRecorder: WearCaptureRecorder? = nil

    // v0.2.0: Custom 3-band EQ, Auto Noise Control, Earcon Pack, Voice Notes & Native Updater
    public var savedEQPresets: [SavedEQPreset] = EQPresetStore.builtIns
    public var eqStatusMessage: String? = nil
    public var pendingImportedEQ: SavedEQPreset? = nil
    public var budsSetupStatus: String? = nil
    public var autoANCConfig = AutoANCConfig() {
        didSet {
            if let data = try? JSONEncoder().encode(autoANCConfig) {
                UserDefaults.standard.set(data, forKey: "np_auto_anc_cfg")
            }
            evaluateAutoANC()
        }
    }
    public var autoANCChipText: String? = nil
    public var focusEndTime: Date? = nil
    public var earconPackStyle: EarconPackStyle = .pilot {
        didSet { UserDefaults.standard.set(earconPackStyle.rawValue, forKey: "np_earcon_pack") }
    }
    public var voiceNoteRouteToAgent: Bool = false {
        didSet { UserDefaults.standard.set(voiceNoteRouteToAgent, forKey: "np_voicenote_route") }
    }
    public var voiceNoteStatus: String? = nil
    public var checkForUpdatesEnabled: Bool = true {
        didSet { UserDefaults.standard.set(checkForUpdatesEnabled, forKey: "np_check_updates") }
    }
    public var availableUpdate: SignedReleaseManifest? = nil
    public var showUpdateSheet: Bool = false
    public var updateStatusMessage: String? = nil
    public var skippedUpdateVersion: String? = UserDefaults.standard.string(forKey: "np_skipped_update")

    let eqPresetStore = EQPresetStore()
    var eqThrottler = EQWriteThrottler(minInterval: 0.3)
    var flatCompareSavedBands: CustomEQBands? = nil
    var flatCompareTimer: DispatchWorkItem? = nil
    var autoANCPolicy = AutoANCPolicy(minWriteInterval: 30.0)
    var suppressAutoANCUntil: Date = .distantPast
    var suppressPinchUntil: Date = .distantPast
    let voiceNoteStore = VoiceNoteStore()

    // Live On-Device Speech-to-Text (Apple SFSpeechRecognizer — 0 MB extra download)
    public var isListeningVoice = false
    public var liveTranscript = ""

    // Delight & Auto-Hide states
    public var autoHideNotch = true {
        didSet { UserDefaults.standard.set(autoHideNotch, forKey: "np_autohide") }
    }
    public var isHoveringDormant = false
    public var showConnectionGlide = false
    private var wasPreviouslyConnected = false

    // Autonomous / YOLO Agent Guard Mode — defaults to .monitorOnly so --dangerously-skip-permissions
    // Claude Code sessions NEVER get spammed with approval popups!
    public var guardMode: GuardMode = .monitorOnly {
        didSet {
            agentServer.setGuardMode(guardMode)
            UserDefaults.standard.set(guardMode.rawValue, forKey: "np_guard")
            statusMessage = "[\(guardMode.rawValue)]"
        }
    }

    // Master Mute & Earbuds-Only Speaker Guard (NEVER speaks out of MacBook speakers when buds are in the case!)
    public var isMuted = false {
        didSet {
            if isMuted {
                tts.stop()
                statusMessage = "[AUDIO MUTED]"
            } else {
                statusMessage = "[AUDIO LIVE]"
            }
        }
    }
    public var onlySpeakInEarbuds = true {
        didSet { UserDefaults.standard.set(onlySpeakInEarbuds, forKey: "np_earbuds_only") }
    }

    // Low-level macOS Unlocks & Delights (D-061)
    public var launchAtLoginEnabled: Bool = LaunchAtLoginManager.isEnabled {
        didSet {
            let actual = LaunchAtLoginManager.setEnabled(launchAtLoginEnabled)
            if actual != launchAtLoginEnabled {
                launchAtLoginEnabled = actual
            }
        }
    }
    public var keepAwakeWhileAgentsActive: Bool = UserDefaults.standard.object(forKey: "np_keep_awake_agents") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(keepAwakeWhileAgentsActive, forKey: "np_keep_awake_agents")
            refreshSystemUnlocksState()
        }
    }
    public var autoSilenceDuringCalls: Bool = UserDefaults.standard.object(forKey: "np_auto_silence_calls") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(autoSilenceDuringCalls, forKey: "np_auto_silence_calls")
            refreshSystemUnlocksState()
        }
    }
    public var hapticsEnabled: Bool = UserDefaults.standard.object(forKey: "np_haptics_enabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(hapticsEnabled, forKey: "np_haptics_enabled") }
    }
    public var presentationModeEnabled: Bool = false {
        didSet {
            if presentationModeEnabled {
                tts.stop()
                statusMessage = "[PRESENTATION MODE — PAUSED]"
            } else {
                statusMessage = "[LIVE]"
            }
            onMenuBarBadgeChanged?(agentSnapshot.pendingApprovals.count, presentationModeEnabled)
        }
    }
    public var isKeepingMacAwake: Bool = false
    public var isCallDetectedActive: Bool = false
    public var recentActivityLog: [ActivityReceipt] = []
    public var onMenuBarBadgeChanged: ((Int, Bool) -> Void)?
    public var onOpenSettingsWindowRequested: (() -> Void)?
    public var isWelcomeWindowVisible: (() -> Bool)?
    private let awakeManager = AgentAwakeAssertionManager()

    /// Lock-protected read cache so AgentBridgeServer's serial queue NEVER calls DispatchQueue.main.sync (prevents A-B/B-A deadlocks).
    private final class BridgeReadCache: @unchecked Sendable {
        private let lock = NSLock()
        private var _budsState = BudsBridgeState()
        private var _snoozeMinutes: Int = 0
        private var _eq: [String: Int] = ["bass": 0, "mid": 0, "treble": 0]
        private var _gestures: [[String: String]] = []
        private var _hasCustomEQ: Bool = false
        private var _status = PilotStatusPayload()
        private var _endpoints: [BridgeEndpoint] = []

        func update(
            buds: BudsBridgeState,
            snoozeMinutes: Int,
            eq: [String: Int],
            gestures: [[String: String]],
            hasCustomEQ: Bool,
            status: PilotStatusPayload,
            endpoints: [BridgeEndpoint]
        ) {
            lock.lock(); defer { lock.unlock() }
            _budsState = buds
            _snoozeMinutes = snoozeMinutes
            _eq = eq
            _gestures = gestures
            _hasCustomEQ = hasCustomEQ
            _status = status
            _endpoints = endpoints
        }
        var budsState: BudsBridgeState { lock.lock(); defer { lock.unlock() }; return _budsState }
        var snoozeMinutes: Int { lock.lock(); defer { lock.unlock() }; return _snoozeMinutes }
        var eq: [String: Int] { lock.lock(); defer { lock.unlock() }; return _eq }
        var gestures: [[String: String]] { lock.lock(); defer { lock.unlock() }; return _gestures }
        var hasCustomEQ: Bool { lock.lock(); defer { lock.unlock() }; return _hasCustomEQ }
        var status: PilotStatusPayload { lock.lock(); defer { lock.unlock() }; return _status }
        var endpoints: [BridgeEndpoint] { lock.lock(); defer { lock.unlock() }; return _endpoints }
    }
    private let bridgeReadCache = BridgeReadCache()

    public func syncBridgeReadCache() {
        let buds = BudsBridgeState(
            connected: deviceState.isConnected,
            deviceName: deviceState.deviceName,
            leftBattery: deviceState.battery.left?.level,
            rightBattery: deviceState.battery.right?.level,
            caseBattery: deviceState.battery.caseUnit?.level,
            noiseMode: deviceState.noiseControl?.mode.rawValue,
            firmware: deviceState.firmwareVersion,
            captureActive: false
        )
        let eq = ["bass": deviceState.customEQ.bass, "mid": deviceState.customEQ.mid, "treble": deviceState.customEQ.treble]
        let gestures = deviceState.gestures.map {
            ["side": $0.sideLabel, "type": $0.typeLabel, "action": $0.actionLabel]
        }
        let status = PilotStatusPayload(
            bridgeRunning: isBridgeRunning,
            port: pairing.port,
            presence: presenceState,
            guardMode: guardMode,
            muted: isMuted,
            snoozeRemainingMinutes: snoozeRemainingMinutes,
            pendingApprovals: agentSnapshot.pendingApprovals.count,
            pendingQuestions: agentSnapshot.pendingQuestions.count,
            sessions: agentSnapshot.sessions.count,
            phoneConnected: agentSnapshot.lastPairedDevice != nil,
            phoneFamily: agentSnapshot.lastPairedDevice?.family,
            buds: buds,
            meetingMode: meetingMode.shortLabel
        )
        bridgeReadCache.update(
            buds: buds,
            snoozeMinutes: snoozeRemainingMinutes,
            eq: eq,
            gestures: gestures,
            hasCustomEQ: deviceState.capabilities?.eq.customPresetID != nil,
            status: status,
            endpoints: currentBridgeEndpoints()
        )
    }

    // Sweet-spot user-configurable timings
    public var approvalWindowSeconds: TimeInterval = 30.0 { // 15 / 30 / 60
        didSet { UserDefaults.standard.set(approvalWindowSeconds, forKey: "np_approval_sec") }
    }
    public var voiceSilenceSeconds: TimeInterval = 2.5 {    // 2.0 / 2.5 / 3.5
        didSet { UserDefaults.standard.set(voiceSilenceSeconds, forKey: "np_voice_sec") }
    }

    // Customizable Earbud Tap Mapping & Live Calibration
    public var gestureMapping = EarbudGestureMapping() {
        didSet {
            pinch.mapping = gestureMapping
            if let data = try? JSONEncoder().encode(gestureMapping) {
                UserDefaults.standard.set(data, forKey: "np_gesture_mapping")
            }
        }
    }
    public var isCalibratingTap = false
    public var lastDetectedTapText = ""

    // Auto-discovered local STT/TTS models & installed AI agent harnesses
    public var discoveredModels: [DiscoveredModel] = []
    public var installedHarnesses: [String] = []
    public var selectedTTSModel: String = "Apple Neural (0 MB)" {
        didSet {
            tts.backend = selectedTTSModel.contains("Kokoro") ? .kokoroLocal : .appleNeural
            UserDefaults.standard.set(selectedTTSModel, forKey: "np_tts_model")
        }
    }
    public var selectedSTTModel: String = "Apple On-Device (0 MB)" {
        didSet { UserDefaults.standard.set(selectedSTTModel, forKey: "np_stt_model") }
    }
    public var isInCall: Bool = false
    public var meetingConfig = MeetingPolicyConfig() {
        didSet {
            UserDefaults.standard.set(meetingConfig.enabled, forKey: "np_meeting_aware")
            UserDefaults.standard.set(meetingConfig.ignoreAllDay, forKey: "np_meeting_ignore_allday")
            UserDefaults.standard.set(meetingConfig.ignoreDeclined, forKey: "np_meeting_ignore_declined")
            UserDefaults.standard.set(meetingConfig.treatFreeAsNotMeeting, forKey: "np_meeting_ignore_free")
            UserDefaults.standard.set(Array(meetingConfig.selectedCalendarIDs), forKey: "np_meeting_cals")
            recomputeMeetingMode()
        }
    }
    public var meetingMode: MeetingMode = .free
    public var availableCalendars: [CalendarChoice] = []
    public var calendarAccessDenied: Bool = false
    private let calendarMonitor = CalendarMonitor()
    private var completedDuringMeetingCount: Int = 0
    public var onAutoExpandRequested: (() -> Void)?

    public var availableTTSModels: [String] {
        var list = ["Apple Neural (0 MB)"]
        if discoveredModels.contains(where: { $0.role == "TTS" }) {
            list.append("Kokoro-82M (int8)")
        }
        return list
    }

    public var availableSTTModels: [String] {
        var list = ["Apple On-Device (0 MB)"]
        if discoveredModels.contains(where: { $0.role == "STT" }) {
            list.append("Whisper base.en (q5_1)")
        }
        return list
    }

    /// Contextual hardware control style (CMF Buds = .tap, Nothing Ear = .pinch, Headphones = .button).
    public var controlStyle: HardwareControlStyle {
        deviceState.capabilities?.controlStyle ?? .tap
    }

    // Pairing credentials (E2EE QR)
    public var pairing: PairingCredentials

    // Live Media Player (Spotify / Apple Music + per-app volume)
    public let media = MediaControlManager()

    internal var client: NothingDeviceClient
    internal let micLock = MicLockManager()
    internal let agentServer: AgentBridgeServer
    private let earcons = SpatialEarconEngine()
    internal let tts = LocalTTSEngine()
    private let pinch = PinchApprovalController()
    private let voiceListener = LiveVoiceListener()
    private var presenceTimer: Timer?
    private let pathMonitor = NWPathMonitor()
    private let pathMonitorQueue = DispatchQueue(label: "com.nothingpilot.network.monitor", qos: .utility)

    public var palette: NothingPalette { NothingPalette(isDark: isDarkMode) }

    public init(useSimulator: Bool = false) {
        self.useSimulator = useSimulator
        let initialPairing = PilotSecretStore.loadOrCreatePairing(port: 47321)
        self.pairing = initialPairing
        let token = PilotSecretStore.loadOrCreateAgentToken()

        // Restore persisted user preferences
        let defaults = UserDefaults.standard
        if let rawAppearance = defaults.string(forKey: "np_appearance_mode"),
           let parsedAppearance = AppAppearanceMode(rawValue: rawAppearance) {
            self.appearanceMode = parsedAppearance
        } else if defaults.object(forKey: "np_dark") != nil {
            self.appearanceMode = defaults.bool(forKey: "np_dark") ? .dark : .light
        }
        if defaults.object(forKey: "np_autohide") != nil { self.autoHideNotch = defaults.bool(forKey: "np_autohide") }

        // Phase 0 migration (0.2.4): existing installs that never explicitly set micLock / ancTap / doneSound
        // get migrated to the new non-intrusive defaults with a one-time notice.
        let hadPriorInstall = defaults.object(forKey: "np_guard") != nil || defaults.object(forKey: "np_audio_mode") != nil
        if !defaults.bool(forKey: "np_v024_defaults_migrated") {
            defaults.set(true, forKey: "np_v024_defaults_migrated")
            if hadPriorInstall {
                if !defaults.bool(forKey: "np_miclock_userset") { defaults.set(false, forKey: "np_miclock") }
                if !defaults.bool(forKey: "np_anctap_userset") { defaults.set(false, forKey: "np_anc_tap") }
                if !defaults.bool(forKey: "np_donesound_userset") { defaults.set(DoneSoundMode.longTasksOnly.rawValue, forKey: "np_done_sound_mode") }
                self.defaultsMigrationNotice = "[UPDATED] Mic lock, shoulder tap and per-turn sounds are now off by default. Turn them back on in Settings."
            }
        }

        if defaults.object(forKey: "np_miclock") != nil { self.micLockEnabled = defaults.bool(forKey: "np_miclock") }
        if defaults.object(forKey: "np_earbuds_only") != nil { self.onlySpeakInEarbuds = defaults.bool(forKey: "np_earbuds_only") }
        if defaults.object(forKey: "np_spatial_earcons") != nil { self.spatialEarconsEnabled = defaults.bool(forKey: "np_spatial_earcons") }
        if defaults.object(forKey: "np_anc_tap") != nil { self.physicalANCTapEnabled = defaults.bool(forKey: "np_anc_tap") }
        if let rawDone = defaults.string(forKey: "np_done_sound_mode"), let parsedDone = DoneSoundMode(rawValue: rawDone) {
            self.doneSoundMode = parsedDone
        }
        self.watchNonCLIClaudeApps = defaults.bool(forKey: "np_watch_noncli_claude")
        if let ch = defaults.string(forKey: "np_update_channel"), (ch == "stable" || ch == "beta") {
            self.updateChannel = ch
        }
        if defaults.object(forKey: "np_force_phone") != nil { self.forcePhoneMode = defaults.bool(forKey: "np_force_phone") }
        if let rawAudio = defaults.string(forKey: "np_audio_mode") {
            if let parsed = EarbudAudioMode(rawValue: rawAudio) {
                self.audioMode = parsed
            } else if rawAudio == "EARCONS" {
                self.audioMode = .earcons
            } else if rawAudio == "TTS + PINCH" {
                self.audioMode = .fullTTS
            }
        }
        if let rawGuard = defaults.string(forKey: "np_guard"), let parsed = GuardMode(rawValue: rawGuard) {
            self.guardMode = parsed
        }
        let savedApprovalSec = defaults.double(forKey: "np_approval_sec")
        if savedApprovalSec >= 15 { self.approvalWindowSeconds = savedApprovalSec }
        let savedVoiceSec = defaults.double(forKey: "np_voice_sec")
        if savedVoiceSec >= 1.5 { self.voiceSilenceSeconds = savedVoiceSec }
        if let savedTTS = defaults.string(forKey: "np_tts_model"), !savedTTS.isEmpty {
            self.selectedTTSModel = savedTTS
            self.tts.backend = savedTTS.contains("Kokoro") ? .kokoroLocal : .appleNeural
        }
        if let savedSTT = defaults.string(forKey: "np_stt_model"), !savedSTT.isEmpty {
            self.selectedSTTModel = savedSTT
        }
        if defaults.object(forKey: "np_touchid_critical") != nil {
            self.touchIDForCriticalEnabled = defaults.bool(forKey: "np_touchid_critical")
        }
        let savedSnooze = defaults.double(forKey: "np_snooze_until")
        if savedSnooze > Date().timeIntervalSince1970 {
            self.snoozeUntil = Date(timeIntervalSince1970: savedSnooze)
        }
        self.todaySessions = historyStore.loadTodaySessions()
        if let gestureData = defaults.data(forKey: "np_gesture_mapping"),
           let decodedMapping = try? JSONDecoder().decode(EarbudGestureMapping.self, from: gestureData) {
            self.gestureMapping = decodedMapping
            self.pinch.mapping = decodedMapping
        }

        let repoMobileURL = Self.discoverMobileDirectory()
        self.agentServer = AgentBridgeServer(
            port: 47321,
            agentToken: token,
            pairingKey: initialPairing.symmetricKeyBase64,
            mobileAssetsDirectory: repoMobileURL
        )

        if useSimulator {
            self.client = NothingDeviceClient(transport: MockNothingTransport(deviceName: "CMF Buds"))
        } else {
            self.client = NothingDeviceClient(transport: IOBluetoothRFCOMMTransport())
        }

        bindClient()
        bindAgentBridge()
        bindPinchController()
        bindVoiceListener()

        if let saved = UserDefaults.standard.array(forKey: "np_meeting_cals") as? [String] {
            self.meetingConfig.selectedCalendarIDs = Set(saved)
        }
        let savedAway = UserDefaults.standard.integer(forKey: "np_away_minutes")
        if [2, 5, 10].contains(savedAway) { self.awayAfterMinutes = savedAway }
        self.tailscaleAddress = UserDefaults.standard.string(forKey: "np_tailscale_address") ?? ""
        self.savedEQPresets = eqPresetStore.loadAll()
        if let rawANC = UserDefaults.standard.data(forKey: "np_auto_anc_cfg"),
           let decoded = try? JSONDecoder().decode(AutoANCConfig.self, from: rawANC) {
            self.autoANCConfig = decoded
        }
        if let rawPack = UserDefaults.standard.string(forKey: "np_earcon_pack"),
           let pack = EarconPackStyle(rawValue: rawPack) {
            self.earconPackStyle = pack
        }
        self.voiceNoteRouteToAgent = UserDefaults.standard.bool(forKey: "np_voicenote_route")
        self.checkForUpdatesEnabled = UserDefaults.standard.object(forKey: "np_check_updates") as? Bool ?? true
        if self.checkForUpdatesEnabled {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) { [weak self] in
                self?.checkForUpdates(silent: true)
            }
        }
        self.meetingConfig.ignoreAllDay = UserDefaults.standard.object(forKey: "np_meeting_ignore_allday") as? Bool ?? true
        self.meetingConfig.ignoreDeclined = UserDefaults.standard.object(forKey: "np_meeting_ignore_declined") as? Bool ?? true
        self.meetingConfig.treatFreeAsNotMeeting = UserDefaults.standard.object(forKey: "np_meeting_ignore_free") as? Bool ?? true
        self.meetingConfig.enabled = UserDefaults.standard.bool(forKey: "np_meeting_aware")

        calendarMonitor.onEventsUpdated = { [weak self] _, cals in
            self?.availableCalendars = cals
            self?.recomputeMeetingMode()
        }
        if self.meetingConfig.enabled && calendarMonitor.isAuthorized {
            calendarMonitor.refreshEvents()
        }

        micLock.onMicOverridden = { [weak self] newMic, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.micOverrideChipText = "MIC → \(newMic.uppercased()) (BUDS STAY HI-FI)"
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                    self?.micOverrideChipText = nil
                }
            }
        }
        tts.onKokoroFallback = { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.kokoroFallbackNotice = "[KOKORO UNAVAILABLE — USING MAC VOICE]"
                self.kokoroStatus = self.tts.currentKokoroStatus()
            }
        }
        kokoroStatus = tts.currentKokoroStatus()
        agentServer.setAllowOtherClaudeApps(watchNonCLIClaudeApps)
        let endpointsCache = self.bridgeReadCache
        syncBridgeReadCache()
        agentServer.endpointsProvider = {
            endpointsCache.endpoints
        }
        agentServer.onMeetingEndedRequested = {
            Task { @MainActor in
                AfterMeetingController.shared.handleMeetingEnded(immediateFirstCheck: true)
            }
        }
        agentServer.onMeetingStartRequested = { repo in
            Task { @MainActor in
                AfterMeetingController.shared.startSelectedTasks(repoPathOverride: repo)
            }
        }
        agentServer.onMeetingDismissRequested = {
            Task { @MainActor in
                AfterMeetingController.shared.dismissActiveBatch()
            }
        }
        agentServer.usageProvider = {
            MainActor.assumeIsolated { UsageController.shared.aggregate }
        }
        agentServer.onClaudeUsageReceived = { snap in
            Task { @MainActor in
                UsageController.shared.ingestClaude(snap)
            }
        }
        agentServer.macEventsProvider = {
            MainActor.assumeIsolated { MacAwarenessController.shared.coordinator.phoneSafeEvents() }
        }
        let aware = MacAwarenessController.shared
        aware.hasActiveAgentsProvider = { [weak self] in
            guard let self else { return false }
            return ActiveWorkEvaluator.hasFreshActiveWork(
                sessions: self.agentSnapshot.sessions,
                pendingApprovals: self.agentSnapshot.pendingApprovals
            )
        }
        aware.activeAgentCountProvider = { [weak self] in
            guard let self else { return 0 }
            return ActiveWorkEvaluator.freshActiveSessionCount(
                sessions: self.agentSnapshot.sessions,
                pendingApprovals: self.agentSnapshot.pendingApprovals
            )
        }
        aware.pendingApprovalsProvider = { [weak self] in
            self?.agentSnapshot.pendingApprovals ?? []
        }
        aware.suppressionProvider = { [weak self] in
            guard let self else { return MacAwarenessSuppression() }
            return MacAwarenessSuppression(
                cameraOn: aware.isCameraOn,
                presenting: self.presentationModeEnabled,
                inCall: self.meetingMode.isQuiet,
                focusMode: false,
                snoozed: self.isSnoozed,
                volumeMuted: aware.isSoundMuted,
                isAway: self.agentSnapshot.presence == .afk
            )
        }
        aware.onReleaseKeepAwakeRequested = { [weak self] in
            self?.awakeManager.release()
            self?.isKeepingMacAwake = false
        }
        aware.onDelivery = { [weak self] ev, decision in
            guard let self else { return }
            self.recordActivityReceipt(
                agentName: "Mac",
                summary: "MAC · \(ev.line)",
                outcome: ev.isTest ? "TEST" : ev.priority.rawValue.uppercased(),
                decidedBy: "Earshot"
            )
            if let voice = decision.speakVoiceLine, self.canPlayEarbudAudio && self.audioMode == .fullTTS {
                self.tts.speakNow(voice, interrupt: false)
            }
        }
        // Bug 0.9: 60s timer so stale sessions/approvals release keep-awake even when no new events arrive.
        Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshSystemUnlocksState()
            }
        }
        UsageController.shared.onCalmWarning = { [weak self] ev in
            guard let self else { return }
            // Calm: respect Focus/snooze, calls, presenting mode, and mute
            guard !self.isMuted, !self.isSnoozed, !self.presentationModeEnabled, !self.meetingMode.isQuiet else { return }
            self.statusMessage = ev.message
            if self.canPlayEarbudAudio && self.audioMode == .fullTTS {
                self.tts.speakNow(ev.message, interrupt: false)
            }
        }
        pairedDevices = agentServer.listPairedDevices()
        if let notice = agentServer.deviceCeilingMigrationNotice {
            statusMessage = notice
        }

        micLock.isEnabled = micLockEnabled
        micLock.start()
        client.start()
        media.start()
        agentServer.setGuardMode(guardMode)
        refreshSystemDiscovery()
        refreshAgentHookStatuses()
        refreshNetworkTrustAndEndpoints()

        do {
            try agentServer.start()
            isBridgeRunning = true
            bridgeErrorMessage = nil
            statusMessage = "[READY]"
        } catch {
            isBridgeRunning = false
            bridgeErrorMessage = "Port 47321 is already in use."
            statusMessage = "[CAN'T START — PORT 47321 IN USE]"
        }

        presenceTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let bothCharging = (self.deviceState.battery.left?.isCharging == true) && (self.deviceState.battery.right?.isCharging == true)
                let budsInCase = !self.deviceState.isConnected || bothCharging
                let phoneSeenRecently: Bool = {
                    guard let last = self.agentSnapshot.lastPairedDevice?.lastSeenAt else { return false }
                    return Date().timeIntervalSince(last) < 60
                }()
                let verifiedWearNotWorn: Bool = {
                    guard self.deviceState.capabilities?.wearStatusVerified == true,
                          let w = self.deviceState.wearing else { return false }
                    return w.left == false && w.right == false
                }()
                if verifiedWearNotWorn {
                    if self.bothBudsNotWornSince == nil { self.bothBudsNotWornSince = Date() }
                } else {
                    self.bothBudsNotWornSince = nil
                }
                let notWornSec = self.bothBudsNotWornSince.map { Date().timeIntervalSince($0) } ?? 0
                let decision = PresenceEngine.evaluate(PresenceSignals(
                    isScreenLocked: PresenceDetector.isScreenLocked(),
                    idleSeconds: PresenceDetector.systemIdleSeconds(),
                    budsInCase: budsInCase,
                    bothBudsNotWorn: verifiedWearNotWorn,
                    bothBudsNotWornSeconds: notWornSec,
                    isInMeeting: self.meetingMode.isQuiet,
                    manualAwayOverride: self.forcePhoneMode,
                    awayAfterMinutes: self.awayAfterMinutes,
                    phoneSeenRecently: phoneSeenRecently,
                    phoneOnLocalLAN: self.agentServer.currentPhoneOnLocalLAN
                ))
                self.presenceReason = decision.reason
                if decision.state != self.presenceState {
                    self.presenceState = decision.state
                    self.agentServer.setPresence(decision.state)
                }
                if let recap = self.presenceTracker.update(to: decision.state, pendingNow: self.agentSnapshot.pendingApprovals.count) {
                    self.returnToDeskRecap = recap
                    if self.canPlayEarbudAudio && !self.meetingMode.isQuiet && self.audioMode == .fullTTS {
                        self.tts.speakNow(recap, interrupt: false)
                    }
                }
                self.recomputeMeetingMode()
                self.evaluateAutoANC()
                self.syncBridgeReadCache()
                if !self.deviceState.isConnected {
                    self.standardBTHeadphones = StandardBluetoothAudioMonitor.currentConnectedHeadphones()
                } else {
                    self.standardBTHeadphones = nil
                }
            }
        }
        presenceTimer?.tolerance = 2.0
        agentServer.setPresence(presenceState)
        media.onBeforeSystemMediaKey = { [weak self] in
            self?.suppressPinchUntil = Date().addingTimeInterval(0.35)
        }
        media.onPhoneMediaCommand = { [weak self] cmd in
            self?.agentServer.sendPhoneMediaCommand(cmd)
        }
        agentServer.phoneMediaHandler = { [weak self] payload in
            Task { @MainActor [weak self] in
                self?.media.updatePhoneMedia(payload)
            }
        }
        // S6: NEVER auto-write NSPasteboard from incoming phone handoff!
        // Show an explicit notch card with COPY / DISMISS instead.
        agentServer.handoffReceivedHandler = { [weak self] payload in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let item = IncomingHandoffItem(text: payload.text, from: payload.from)
                self.pendingIncomingHandoff = item
                self.lastHandoffPreview = String(item.text.prefix(80))
                self.statusMessage = item.looksLikeCommand
                    ? "[HANDOFF — CHECK COMMAND]"
                    : "[HANDOFF READY]"
            }
        }
        pathMonitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshLANAddress()
                self?.refreshNetworkTrustAndEndpoints()
            }
        }
        pathMonitor.start(queue: pathMonitorQueue)
    }

    public func openBluetoothSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
            NSWorkspace.shared.open(url)
        }
    }

    public func installClaudeCodeHooks() {
        var candidates: [String] = []
        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("tools/install-claude-hooks.sh").path)
        }
        candidates.append(FileManager.default.currentDirectoryPath + "/tools/install-claude-hooks.sh")
        guard let scriptPath = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
            claudeHookSetupMessage = "Could not find tools/install-claude-hooks.sh"
            return
        }
        claudeHookSetupMessage = "Installing Claude Code hooks..."
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            proc.arguments = ["bash", scriptPath]
            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe
            do {
                try proc.run()
                proc.waitUntilExit()
                let outText = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                let msg: String
                if proc.terminationStatus == 0 {
                    msg = outText.split(separator: "\n").last.map(String.init) ?? "Claude Code hooks installed."
                } else {
                    msg = errText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "Install failed (exit \(proc.terminationStatus))."
                        : errText.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                Task { @MainActor [weak self] in
                    self?.claudeHookSetupMessage = msg
                    self?.refreshSystemDiscovery()
                }
            } catch {
                Task { @MainActor [weak self] in
                    self?.claudeHookSetupMessage = "Failed to run installer: \(error.localizedDescription)"
                }
            }
        }
    }

    public var canAcceptKeyboardApprove: Bool {
        guard hasUserClickedNotchSinceExpand, currentApproval != nil else { return false }
        return Date().timeIntervalSince(pinnedApprovalShownAt) >= 0.6
    }

    private func refreshPinnedApprovalTimestamp() {
        let currentID = currentApproval?.id
        if currentID != lastPinnedApprovalID {
            lastPinnedApprovalID = currentID
            if currentID != nil {
                pinnedApprovalShownAt = Date()
            }
        }
    }

    // MARK: - Phase 2 Actions (Login Item, Snooze, Touch ID, Today History, Health Check)

    public func setOpenAtLogin(_ enabled: Bool) {
        loginItemStatus = LoginItemManager.setEnabled(enabled)
        refreshHealthChecks()
    }

    public func snooze(minutes: Int) {
        if minutes <= 0 {
            resumeFromSnooze()
            return
        }
        snoozeUntil = Date().addingTimeInterval(TimeInterval(minutes * 60))
        showSnoozePicker = false
        tts.stop()
        statusMessage = "[SNOOZED \(minutes)M]"
    }

    public func resumeFromSnooze() {
        snoozeUntil = nil
        showSnoozePicker = false
        statusMessage = "[READY]"
    }

    public func approveWithCriticalGate(_ item: PendingApproval, by: String = "mac") {
        guard item.riskTier == .critical && touchIDForCriticalEnabled else {
            approve(item.id, by: by)
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let ok = await CriticalApprovalGate.evaluate(
                tier: item.riskTier,
                touchIDEnabled: self.touchIDForCriticalEnabled,
                summary: item.humanizedSummary,
                authenticator: self.criticalAuth
            )
            if ok {
                self.approve(item.id, by: by)
            } else {
                self.statusMessage = "[NOT APPROVED]"
            }
        }
    }

    public func clearTodayHistory() {
        historyStore.clearAll()
        todaySessions = []
        statusMessage = "[HISTORY CLEARED]"
    }

    public func refreshHealthChecks() {
        loginItemStatus = LoginItemManager.currentStatus()
        healthChecks = HealthCheckRunner.runAll(store: self)
    }

    public func runHealthFix(_ actionID: String) {
        if actionID.hasPrefix("prefs:") {
            HealthCheckRunner.openSystemSettings(for: actionID)
        } else if actionID == "install:claude" {
            installClaudeCodeHooks()
        } else if actionID == "open:pairing" {
            openPairingView()
        }
    }

    public func answerQuestion(_ q: PendingQuestion, choice: String, by: String = "mac") {
        _ = agentServer.answerQuestion(id: q.id, choice: choice, by: by)
        statusMessage = "[ANSWERED: \(choice)]"
    }

    public var cliInstallMessage: String? = nil
    public var isZshHookInstalled: Bool {
        let zshrc = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".zshrc")
        guard let content = try? String(contentsOf: zshrc, encoding: .utf8) else { return false }
        return content.contains("pilot shell-init zsh")
    }

    public func setMeetingAware(_ enabled: Bool) {
        if enabled {
            Task { @MainActor [weak self] in
                guard let self else { return }
                let granted = await self.calendarMonitor.requestAccessAndStart()
                self.calendarAccessDenied = !granted
                self.meetingConfig.enabled = granted
                self.availableCalendars = self.calendarMonitor.availableCalendars
                self.recomputeMeetingMode()
            }
        } else {
            calendarMonitor.stop()
            meetingConfig.enabled = false
            recomputeMeetingMode()
        }
    }

    public func toggleCalendarSelection(_ id: String) {
        var next = meetingConfig.selectedCalendarIDs
        if next.contains(id) { next.remove(id) } else { next.insert(id) }
        meetingConfig.selectedCalendarIDs = next
    }

    public func recomputeMeetingMode(now: Date = Date()) {
        let prev = meetingMode
        let callActive = CallDetector.isMicrophoneActiveInCall(excludingOwnVoiceListening: isListeningVoice)
        isInCall = callActive
        let hasRunning = agentSnapshot.sessions.contains { $0.status == .running || $0.status == .waitingApproval }
        let next = MeetingPolicy.evaluate(
            now: now,
            events: calendarMonitor.cachedEvents,
            isInCall: callActive,
            hasRunningAgents: hasRunning,
            pendingCount: agentSnapshot.pendingApprovals.count,
            completedDuringMeeting: completedDuringMeetingCount,
            config: meetingConfig
        )
        meetingMode = next
        if case .postMeetingRecap(let done, let pending) = next, prev != next {
            completedDuringMeetingCount = 0
            if canPlayEarbudAudio && audioMode == .fullTTS {
                tts.speakNow("Meeting ended. \(done) finished, \(pending) waiting.", interrupt: false)
            }
        } else if case .free = next {
            completedDuringMeetingCount = 0
        }
    }

    public func startWearCapture() -> String? {
        let dir = PilotSecretStore.appSupportDir.appendingPathComponent("captures")
        let model = deviceState.deviceName ?? "unknown-buds"
        let recorder = WearCaptureRecorder(directory: dir, modelName: model)
        wearRecorder = recorder
        wearCaptureFilePath = recorder.fileURL.path
        wearCaptureMarkerCount = 0
        wearCaptureSummary = nil
        isCapturingWearFrames = true
        client.onInboundFrameCaptured = { [weak recorder] frame in
            recorder?.recordFrame(frame)
        }
        client.captureEnabled = true
        statusMessage = "[LISTEN-ONLY CAPTURE ON]"
        return recorder.fileURL.path
    }

    public func recordWearMarker(_ label: String) {
        guard let recorder = wearRecorder, recorder.isActive else { return }
        recorder.recordMarker(label)
        wearCaptureMarkerCount += 1
        statusMessage = "[MARKED: \(label.uppercased())]"
    }

    public func stopWearCapture() {
        client.captureEnabled = false
        client.onInboundFrameCaptured = nil
        wearRecorder?.stop()
        isCapturingWearFrames = false
        if let path = wearCaptureFilePath,
           let content = try? String(contentsOfFile: path, encoding: .utf8) {
            let records = WearCaptureAnalyzer.parseJSONL(content)
            let candidates = WearCaptureAnalyzer.analyze(records: records)
            if let top = candidates.first {
                wearCaptureSummary = "Top candidate: \(top.cmdHex) (\(top.matchedMarkers)/\(top.totalMarkers) markers, bytes \(top.changingByteIndices), conf \(Int(top.confidence * 100))%)"
            } else {
                wearCaptureSummary = "Captured \(records.count) records. No strong wear-status candidate found."
            }
        }
        wearRecorder = nil
        statusMessage = "[CAPTURE STOPPED]"
    }

    public func installCLISymlink() {
        let fm = FileManager.default
        var candidates: [String] = []
        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("bin/\(Brand.cliName)").path)
            candidates.append(resURL.appendingPathComponent("bin/\(Brand.legacyCLIName)").path)
        }
        candidates.append(fm.currentDirectoryPath + "/macos/PilotCLI/.build/release/pilot")
        candidates.append(fm.currentDirectoryPath + "/macos/PilotCLI/.build/debug/pilot")
        guard let source = candidates.first(where: { fm.fileExists(atPath: $0) }) else {
            cliInstallMessage = "Build \(Brand.cliName) CLI first (macos/PilotCLI)."
            return
        }
        let targetDir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin")
        let primary = targetDir.appendingPathComponent(Brand.cliName)
        let legacy = targetDir.appendingPathComponent(Brand.legacyCLIName)
        do {
            try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            if fm.fileExists(atPath: primary.path) { try fm.removeItem(at: primary) }
            try fm.createSymbolicLink(atPath: primary.path, withDestinationPath: source)
            if fm.fileExists(atPath: legacy.path) { try fm.removeItem(at: legacy) }
            try fm.createSymbolicLink(atPath: legacy.path, withDestinationPath: primary.path)
            cliInstallMessage = "Installed ~/.local/bin/\(Brand.cliName) (and \(Brand.legacyCLIName) alias)"
            statusMessage = "[CLI INSTALLED]"
        } catch {
            cliInstallMessage = "Failed: \(error.localizedDescription)"
        }
    }

    public func toggleZshLongCommandHook(enable: Bool) {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let zshrc = home.appendingPathComponent(".zshrc")
        let existing = (try? String(contentsOf: zshrc, encoding: .utf8)) ?? ""
        let ts = Int(Date().timeIntervalSince1970)
        let backup = home.appendingPathComponent(".zshrc.pilot-backup-\(ts)")
        try? existing.write(to: backup, atomically: true, encoding: .utf8)

        let markerStart = "# >>> nothing-pilot >>>"
        let markerEnd = "# <<< nothing-pilot <<<"
        var cleaned = existing
        if let r1 = cleaned.range(of: markerStart), let r2 = cleaned.range(of: markerEnd) {
            cleaned.removeSubrange(r1.lowerBound..<r2.upperBound)
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
        }
        if enable {
            let block = """
            \(markerStart)
            command -v pilot >/dev/null 2>&1 && eval "$(pilot shell-init zsh)"
            \(markerEnd)
            """
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" + block + "\n"
        }
        do {
            try cleaned.write(to: zshrc, atomically: true, encoding: .utf8)
            cliInstallMessage = enable
                ? "Added to ~/.zshrc (backup: .zshrc.pilot-backup-\(ts))"
                : "Removed from ~/.zshrc (backup: .zshrc.pilot-backup-\(ts))"
            statusMessage = enable ? "[SHELL HOOK ON]" : "[SHELL HOOK OFF]"
        } catch {
            cliInstallMessage = "Could not update ~/.zshrc: \(error.localizedDescription)"
        }
    }

    public func startKeyboardApproveHold(for approval: PendingApproval) {
        guard !isHoldingKeyboardApprove else { return }
        isHoldingKeyboardApprove = true
        keyboardHoldWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isHoldingKeyboardApprove else { return }
                self.isHoldingKeyboardApprove = false
                self.approveWithCriticalGate(approval, by: "keyboard")
            }
        }
        keyboardHoldWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
    }

    public func cancelKeyboardApproveHold() {
        keyboardHoldWorkItem?.cancel()
        keyboardHoldWorkItem = nil
        isHoldingKeyboardApprove = false
    }

    // MARK: - Pairing View Actions

    public func refreshLANAddress() {
        let autoTS = NetworkAddressHelper.tailscaleIPv4()
        detectedTailscaleIP = autoTS
        let trimmedTS = tailscaleAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = trimmedTS.isEmpty ? NetworkAddressHelper.localWiFiIPv4() : trimmedTS
        lanIPv4 = current
        if let ip = current, ip != pairing.localHost {
            pairing = PairingCredentials(
                deviceID: pairing.deviceID,
                symmetricKeyBase64: pairing.symmetricKeyBase64,
                localHost: ip,
                port: pairing.port,
                relayURL: pairing.relayURL
            )
        }
    }

    public func sendClipboardToPhone() {
        guard let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            statusMessage = "[CLIPBOARD EMPTY]"
            return
        }
        agentServer.publishMacHandoff(text: text)
        statusMessage = "[SENT TO PHONE (E2EE)]"
    }

    public func openPairingView(showInNotch: Bool = true) {
        refreshLANAddress()
        pairingStatusOverride = nil
        regenerateOneTimePairingCode()
        if showInNotch {
            activeScreen = .pairing
            onAutoExpandRequested?()
        }
    }

    public func regenerateOneTimePairingCode() {
        refreshLANAddress()
        pairingCountdownTask?.cancel()
        let useHTTPS = tailscaleServeActive && tailscaleMagicDNS != nil
        guard let host = (useHTTPS ? tailscaleMagicDNS : lanIPv4) ?? lanIPv4 ?? tailscaleMagicDNS else {
            activePairingURL = nil
            pairingSecondsRemaining = 0
            return
        }
        let issued = agentServer.issueOneTimePairingToken()
        activePairingURL = PairingClaimCrypto.oneTimePairingURL(
            token: issued.token,
            host: host,
            port: useHTTPS ? 443 : pairing.port,
            https: useHTTPS
        )
        pairingSecondsRemaining = max(1, Int(ceil(issued.expiresAt.timeIntervalSinceNow)))
        pairingCountdownTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                let left = Int(ceil(issued.expiresAt.timeIntervalSinceNow))
                if left <= 0 {
                    self.pairingSecondsRemaining = 0
                    self.activePairingURL = nil
                    self.agentServer.invalidateOneTimePairingToken()
                    return
                }
                self.pairingSecondsRemaining = left
            }
        }
    }

    public func closePairingView() {
        pairingCountdownTask?.cancel()
        pairingCountdownTask = nil
        activePairingURL = nil
        pairingSecondsRemaining = 0
        agentServer.invalidateOneTimePairingToken()
        activeScreen = .main
        pairingStatusOverride = nil
    }

    /// S1: Lower a paired device's approval ceiling from `.full` to `.safe` (never raises).
    public func lowerPairedDeviceCeiling(id: String) {
        _ = agentServer.lowerDeviceCeiling(id: id)
        pairedDevices = agentServer.listPairedDevices()
    }

    /// Part B1 + S1: On-screen-only approval for a phone claiming a one-time QR token.
    public func resolvePairingClaim(allow: Bool, ceilingOverride: DeviceApprovalCeiling? = nil) {
        guard let claim = pendingPairingClaim else { return }
        pendingPairingClaim = nil
        agentServer.resolvePairingClaim(id: claim.id, allow: allow, ceilingOverride: ceilingOverride)
        if allow {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self else { return }
                let devices = self.agentServer.listPairedDevices()
                Task { @MainActor [weak self] in
                    self?.pairedDevices = devices
                }
            }
            if !hasEverPairedPhone {
                hasEverPairedPhone = true
                UserDefaults.standard.set(true, forKey: "np_ever_paired_phone")
            }
            pairingStatusOverride = "[\(claim.deviceName.uppercased()) PAIRED ✓]"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self, self.activeScreen == .pairing else { return }
                self.closePairingView()
            }
        } else {
            pairingStatusOverride = "[PAIRING DENIED]"
            activePairingURL = nil
            pairingSecondsRemaining = 0
        }
    }

    public func rotatePairingCode() {
        let fresh = PilotSecretStore.rotatePairing(port: pairing.port)
        pairing = fresh
        lanIPv4 = NetworkAddressHelper.localWiFiIPv4()
        pairingStatusOverride = "[OLD PHONES UNPAIRED]"
        agentServer.updatePairingKey(fresh.symmetricKeyBase64)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self, self.pairingStatusOverride == "[OLD PHONES UNPAIRED]" else { return }
            self.pairingStatusOverride = nil
        }
    }

    // MARK: - Hardware Controls

    public func toggleSimulator(_ enabled: Bool) {
        guard enabled != useSimulator else { return }
        useSimulator = enabled
        client.stop()
        client = enabled
            ? NothingDeviceClient(transport: MockNothingTransport(deviceName: "CMF Buds"))
            : NothingDeviceClient(transport: IOBluetoothRFCOMMTransport())
        bindClient()
        client.start()
    }

    public func reconnect() { client.reconnect() }
    public func setNoiseMode(_ mode: NoiseControlMode, strength: ANCStrength = .high) { client.setNoiseMode(mode, strength: strength) }
    public func triggerANCTap() { client.triggerANCTap(duration: 1.5) }
    public func setBass(enabled: Bool, level: Int) { client.setBass(enabled: enabled, level: level) }
    public func setEQPreset(id: UInt8) { client.setEQPreset(id: id) }
    public func setInEarDetection(_ enabled: Bool) { client.setInEarDetection(enabled) }
    public func setLowLatency(_ enabled: Bool) { client.setLowLatency(enabled) }
    public func ring(side: RingSide, on: Bool) {
        if on {
            if deviceState.inEarDetectionEnabled == true {
                pendingRingConfirmation = side
                return
            }
            executeRing(side: side, on: true)
        } else {
            pendingRingConfirmation = nil
            executeRing(side: side, on: false)
        }
    }

    public func confirmPendingRing() {
        guard let side = pendingRingConfirmation else { return }
        pendingRingConfirmation = nil
        executeRing(side: side, on: true)
    }

    public func cancelPendingRing() {
        pendingRingConfirmation = nil
    }

    private func executeRing(side: RingSide, on: Bool) {
        client.ring(side: side, on: on)
        switch side {
        case .left: isRingingLeft = on
        case .right: isRingingRight = on
        case .both:
            isRingingLeft = on
            isRingingRight = on
        }
        ringAutoResetWorkItem?.cancel()
        if isRingingLeft || isRingingRight {
            let item = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in
                    self?.stopAllRinging(sendOffToDevice: true)
                }
            }
            ringAutoResetWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 30.0, execute: item)
        }
    }

    public func stopAllRinging(sendOffToDevice: Bool) {
        ringAutoResetWorkItem?.cancel()
        ringAutoResetWorkItem = nil
        pendingRingConfirmation = nil
        let wasRinging = isRingingLeft || isRingingRight
        isRingingLeft = false
        isRingingRight = false
        if sendOffToDevice && wasRinging && deviceState.isConnected {
            client.ring(side: .both, on: false)
        }
    }

    public func cycleNoiseMode() {
        let current = deviceState.noiseControl?.mode ?? .off
        switch current {
        case .anc: setNoiseMode(.transparency)
        case .transparency: setNoiseMode(.off)
        case .off: setNoiseMode(.anc, strength: .high)
        }
    }

    // MARK: - Agent & Audio Actions

    public func approve(_ id: String, steer: String? = nil, by: String = "mac") {
        if let item = agentSnapshot.pendingApprovals.first(where: { $0.id == id }) {
            let waited = max(0, Date().timeIntervalSince(item.createdAt))
            historyStore.append(HistoryEventRecord(
                sessionID: item.sessionID,
                agentName: item.agentName,
                repoName: item.repoName,
                kind: "approved",
                humanizedSummary: item.humanizedSummary,
                waitedSeconds: waited
            ))
            todaySessions = historyStore.loadTodaySessions()
            recordActivityReceipt(agentName: item.agentName, summary: item.humanizedSummary, outcome: "APPROVED", decidedBy: by)
            if item.riskTier == .critical {
                TrackpadHaptics.criticalHoldComplete(enabled: hapticsEnabled)
            } else {
                TrackpadHaptics.approve(enabled: hapticsEnabled)
            }
        }
        pinch.cancelWindow()
        activePinchApprovalID = nil
        agentServer.resolveApproval(id: id, resolution: .allow, steerMessage: steer, decidedBy: by)
        if spatialEarconsEnabled && canPlayEarbudAudio { earcons.play(.approvedClick) }
        statusMessage = "[APPROVED BY \(by.uppercased())]"
    }

    public func alwaysAllow(_ id: String) {
        pinch.cancelWindow()
        activePinchApprovalID = nil
        agentServer.alwaysAllow(id: id, decidedBy: "mac")
        if spatialEarconsEnabled && canPlayEarbudAudio { earcons.play(.approvedClick) }
        statusMessage = "[ALWAYS ALLOWED]"
    }

    public func deny(_ id: String, steer: String? = nil, by: String = "mac") {
        if let item = agentSnapshot.pendingApprovals.first(where: { $0.id == id }) {
            let waited = max(0, Date().timeIntervalSince(item.createdAt))
            historyStore.append(HistoryEventRecord(
                sessionID: item.sessionID,
                agentName: item.agentName,
                repoName: item.repoName,
                kind: "denied",
                humanizedSummary: item.humanizedSummary,
                waitedSeconds: waited
            ))
            todaySessions = historyStore.loadTodaySessions()
            recordActivityReceipt(agentName: item.agentName, summary: item.humanizedSummary, outcome: "DENIED", decidedBy: by)
            TrackpadHaptics.deny(enabled: hapticsEnabled)
        }
        pinch.cancelWindow()
        activePinchApprovalID = nil
        agentServer.resolveApproval(id: id, resolution: .deny, steerMessage: steer, decidedBy: by)
        if spatialEarconsEnabled && canPlayEarbudAudio { earcons.play(.deniedTick) }
        statusMessage = "[DENIED BY \(by.uppercased())]"
    }

    public func approveCurrentSafeViaHotkey() {
        guard let item = currentApproval else { return }
        // Safety floor: global hotkey can NEVER approve Elevated or Critical actions
        guard item.riskTier == .safe else {
            statusMessage = "[RISKY ACTION — USE SCREEN]"
            TrackpadHaptics.deny(enabled: hapticsEnabled)
            return
        }
        approve(item.id, by: "hotkey")
    }

    public func denyCurrentViaHotkey() {
        guard let item = currentApproval else { return }
        deny(item.id, by: "hotkey")
    }

    public func recordActivityReceipt(agentName: String, summary: String, outcome: String, decidedBy: String) {
        let receipt = ActivityReceipt(agentName: agentName, summary: summary, outcome: outcome, decidedBy: decidedBy)
        recentActivityLog.insert(receipt, at: 0)
        if recentActivityLog.count > 20 {
            recentActivityLog = Array(recentActivityLog.prefix(20))
        }
    }

    public func undoLastGitCheckpoint() {
        refreshGitCheckpoints()
        guard let latest = gitCheckpoints.first else {
            statusMessage = "[NO GIT CHECKPOINT TO UNDO]"
            return
        }
        undoGitCheckpoint(id: latest.id)
        recordActivityReceipt(agentName: "Git", summary: latest.summary, outcome: "UNDONE", decidedBy: "mac")
        TrackpadHaptics.approve(enabled: hapticsEnabled)
    }

    public func refreshSystemUnlocksState() {
        // Bug 0.9: Only count sessions with a hook event in the last 30 min and approvals younger than 2 h.
        let hasActiveWork = ActiveWorkEvaluator.hasFreshActiveWork(
            sessions: agentSnapshot.sessions,
            pendingApprovals: agentSnapshot.pendingApprovals
        )
        awakeManager.update(enabled: keepAwakeWhileAgentsActive, hasActiveAgentWork: hasActiveWork)
        isKeepingMacAwake = awakeManager.isHoldingAssertion
        isCallDetectedActive = CallDetector.isMicrophoneActiveInCall(excludingOwnVoiceListening: isListeningVoice)
        onMenuBarBadgeChanged?(agentSnapshot.pendingApprovals.count, presentationModeEnabled)
    }

    public func releaseAwakeAssertionOnQuit() {
        awakeManager.release()
    }

    public func simulateApproval(critical: Bool) {
        if critical {
            agentServer.enqueueApproval(
                sessionID: "sim-claude-1",
                agentName: "Claude Code",
                repoName: "nothing-pilot",
                toolName: "Bash",
                command: "rm -rf ./dist && git push origin main --force"
            )
        } else {
            agentServer.enqueueApproval(
                sessionID: "sim-claude-1",
                agentName: "Claude Code",
                repoName: "nothing-pilot",
                toolName: "Bash",
                command: "swift test"
            )
        }
    }

    public func playTestEarcon(_ cue: EarconCue) {
        earcons.play(cue)
    }

    public func testLocalTTS() {
        tts.speakNow("Nothing Pilot local voice ready. \(controlStyle.approveGestureLabel) to approve.")
    }

    public func refreshSystemDiscovery() {
        discoveredModels = ModelOrchestrator.discoverInstalledModels()
        installedHarnesses = ModelOrchestrator.detectInstalledHarnesses()
    }

    public func toggleTapCalibration() {
        if isCalibratingTap {
            pinch.cancelWindow()
            isCalibratingTap = false
            lastDetectedTapText = ""
        } else {
            isCalibratingTap = true
            lastDetectedTapText = "Tap either bud to skip track (30s)..."
            pinch.beginCalibration(duration: 30.0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 30.2) { [weak self] in
                guard let self, self.isCalibratingTap else { return }
                self.isCalibratingTap = false
            }
        }
    }

    public func cycleMapping(for command: AVRCPCommandKind) {
        let order = GestureMappedAction.allCases
        func next(_ cur: GestureMappedAction) -> GestureMappedAction {
            let idx = order.firstIndex(of: cur) ?? 0
            return order[(idx + 1) % order.count]
        }
        switch command {
        case .nextTrack: gestureMapping.nextTrack = next(gestureMapping.nextTrack)
        case .previousTrack: gestureMapping.previousTrack = next(gestureMapping.previousTrack)
        case .playPause: gestureMapping.playPause = next(gestureMapping.playPause)
        }
    }

    public func toggleVoiceListening() {
        if isListeningVoice {
            voiceListener.stopListening()
            isListeningVoice = false
            statusMessage = "[VOICE STOPPED]"
        } else {
            liveTranscript = ""
            isListeningVoice = true
            statusMessage = "[LISTENING ON-DEVICE...]"
            voiceListener.startListening(maxDuration: 12.0, silenceTimeout: voiceSilenceSeconds)
        }
    }

    private func bindVoiceListener() {
        voiceListener.onPartialTranscript = { [weak self] text in
            Task { @MainActor [weak self] in
                self?.liveTranscript = text
            }
        }
        voiceListener.onFinalTranscript = { [weak self] text in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isListeningVoice = false
                self.liveTranscript = text
                self.handleVoiceTranscript(text)
            }
        }
        voiceListener.onStopped = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isListeningVoice = false
                if self.liveTranscript.isEmpty && self.statusMessage == "[LISTENING ON-DEVICE...]" {
                    self.statusMessage = "[DIDN'T CATCH THAT]"
                }
            }
        }
        voiceListener.onError = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isListeningVoice = false
                self?.statusMessage = "[MIC UNAVAILABLE]"
            }
        }
    }

    /// Persist key preferences whenever toggled from UI.
    public func savePreferences() {
        let d = UserDefaults.standard
        d.set(appearanceMode.rawValue, forKey: "np_appearance_mode")
        d.set(autoHideNotch, forKey: "np_autohide")
        d.set(micLockEnabled, forKey: "np_miclock")
        d.set(onlySpeakInEarbuds, forKey: "np_earbuds_only")
        d.set(guardMode.rawValue, forKey: "np_guard")
        d.set(approvalWindowSeconds, forKey: "np_approval_sec")
        d.set(voiceSilenceSeconds, forKey: "np_voice_sec")
    }

    /// One canonical "current" approval across Earbuds, Voice, and Notch:
    /// user-selected switcher item (`selectedApprovalID`), else `activePinchApprovalID`, else oldest pending.
    public var currentApproval: PendingApproval? {
        if let selID = selectedApprovalID,
           let match = agentSnapshot.pendingApprovals.first(where: { $0.id == selID }) {
            return match
        }
        if let activeID = activePinchApprovalID,
           let match = agentSnapshot.pendingApprovals.first(where: { $0.id == activeID }) {
            return match
        }
        return agentSnapshot.pendingApprovals.first
    }

    public var currentApprovalIndex: Int {
        guard let cur = currentApproval,
              let idx = agentSnapshot.pendingApprovals.firstIndex(where: { $0.id == cur.id }) else {
            return 0
        }
        return idx
    }

    public func cycleSelectedApproval(delta: Int) {
        let list = agentSnapshot.pendingApprovals
        guard list.count > 1 else { return }
        let nextIdx = (currentApprovalIndex + delta + list.count) % list.count
        selectedApprovalID = list[nextIdx].id
        pinnedApprovalShownAt = Date()
    }

    public func handleVoiceTranscript(_ transcript: String) {
        let intent = VoiceIntentParser.parse(transcript)
        let targetApproval = currentApproval

        switch intent {
        case .status:
            let pending = agentSnapshot.pendingApprovals.count
            let active = agentSnapshot.sessions.count
            let msg = "\(active) sessions active, \(pending) approvals pending."
            if canPlayEarbudAudio { tts.speakNow(msg, interrupt: true) }
            statusMessage = "[VOICE: STATUS]"
        case .approve:
            if let target = targetApproval, target.riskTier.allowsVoiceApproval {
                approve(target.id, by: "voice")
                if canPlayEarbudAudio { tts.speakNow("Approved.", interrupt: true) }
            } else {
                if canPlayEarbudAudio { tts.speakNow("High-risk action requires screen approval.", interrupt: true) }
                statusMessage = "[REVIEW ON SCREEN]"
            }
        case .deny:
            if let target = targetApproval {
                deny(target.id, by: "voice")
                if canPlayEarbudAudio { tts.speakNow("Denied.", interrupt: true) }
            }
        case .approveAllSafe:
            let count = agentServer.approveAllSafe(decidedBy: "voice")
            if canPlayEarbudAudio { tts.speakNow("Approved \(count) safe requests.", interrupt: true) }
            statusMessage = "[APPROVED \(count) SAFE]"
        case .steer(_, let instruction):
            if let target = targetApproval {
                // Steering MUST be sent as deny + reason so Claude Code actually reads & follows the instruction!
                deny(target.id, steer: instruction, by: "voice")
                if canPlayEarbudAudio { tts.speakNow("Steering sent.", interrupt: true) }
            } else {
                // Queue follow-up note for the next agent turn when no approval is blocking!
                agentServer.enqueueInboxNote(text: instruction, from: "voice")
                if canPlayEarbudAudio { tts.speakNow("Queued for next turn.", interrupt: true) }
                statusMessage = "[VOICE: QUEUED NOTE]"
            }
        case .unknown:
            statusMessage = "[DIDN'T CATCH THAT]"
        }
    }

    // MARK: - Private Wiring

    /// Strictly checks macOS's actual Bluetooth audio output route (never RFCOMM!) so buds in a charging case stay silent.
    private var canPlayEarbudAudio: Bool {
        if isMuted || isSnoozed || presentationModeEnabled || audioMode == .silent { return false }
        if onlySpeakInEarbuds && !CallDetector.isBluetoothAudioOutputActive() { return false }
        let inCall = CallDetector.isMicrophoneActiveInCall(excludingOwnVoiceListening: isListeningVoice)
        if autoSilenceDuringCalls && inCall { return false }
        return true
    }

    public func stopAllAudio() {
        tts.stop()
        pinch.cancelWindow()
        activePinchApprovalID = nil
    }

    private func bindClient() {
        client.onStateChange = { [weak self] newState in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let newlyConnected = newState.isConnected && !self.wasPreviouslyConnected
                let newlyDisconnected = !newState.isConnected && self.wasPreviouslyConnected
                self.wasPreviouslyConnected = newState.isConnected
                self.deviceState = newState
                self.agentServer.setApproveGesturePhrase(self.controlStyle.approveGestureLabel)

                if case .connected(_, let addr) = newState.connection {
                    if newlyConnected || self.lastConnectedBudsAddress != addr {
                        self.lastConnectedBudsAddress = addr
                        self.micLock.notifyNothingBudsConnected(bluetoothAddress: addr)
                    }
                } else if newlyDisconnected {
                    self.micLock.notifyNothingBudsDisconnected(bluetoothAddress: self.lastConnectedBudsAddress)
                    self.lastConnectedBudsAddress = nil
                }

                if !newState.isConnected {
                    self.stopAllRinging(sendOffToDevice: false)
                }

                // Low-battery spoken alerts (<= 15% not charging, re-arms > 30%)
                let leftPart = newState.battery.left.map { BatteryAlertTracker.PartReading(level: $0.level, isCharging: $0.isCharging) }
                let rightPart = newState.battery.right.map { BatteryAlertTracker.PartReading(level: $0.level, isCharging: $0.isCharging) }
                let casePart = newState.battery.caseUnit.map { BatteryAlertTracker.PartReading(level: $0.level, isCharging: $0.isCharging) }
                self.hasLowBattery = BatteryAlertTracker.isLow(left: leftPart, right: rightPart, caseUnit: casePart)
                let batWarnings = self.batteryAlerts.evaluate(left: leftPart, right: rightPart, caseUnit: casePart)
                if !batWarnings.isEmpty && self.canPlayEarbudAudio && self.audioMode == .fullTTS {
                    for line in batWarnings {
                        self.tts.speakNow(line, interrupt: false)
                    }
                }

                // Immediately cut off any in-progress TTS the moment earbuds go into the case!
                if newlyDisconnected && self.onlySpeakInEarbuds {
                    self.stopAllAudio()
                    self.statusMessage = "[BUDS IN CASE — SILENCED]"
                }

                if newlyConnected && !self.isExpanded {
                    self.showConnectionGlide = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { [weak self] in
                        self?.showConnectionGlide = false
                    }
                }
            }
        }
        client.onSettingTimeout = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.statusMessage = "[DIDN'T STICK — RETRY]"
            }
        }
    }

    private func bindAgentBridge() {
        let cache = self.bridgeReadCache
        syncBridgeReadCache()
        agentServer.statusProvider = {
            cache.status
        }
        agentServer.budsStateProvider = {
            cache.budsState
        }
        agentServer.budsNoiseHandler = { [weak self] mode in
            guard cache.budsState.connected else { return false }
            guard ["anc", "transparency", "off"].contains(mode) else { return false }
            Task { @MainActor [weak self] in
                guard let self, self.deviceState.isConnected else { return }
                switch mode {
                case "anc": self.setNoiseMode(.anc, strength: self.deviceState.noiseControl?.strength ?? .high)
                case "transparency": self.setNoiseMode(.transparency)
                case "off": self.setNoiseMode(.off)
                default: break
                }
            }
            return true
        }
        agentServer.budsRingHandler = { [weak self] side, on in
            guard cache.budsState.connected else { return false }
            guard ["left", "right", "both", "stop"].contains(side) else { return false }
            Task { @MainActor [weak self] in
                guard let self, self.deviceState.isConnected else { return }
                switch side {
                case "left": self.ring(side: .left, on: on)
                case "right": self.ring(side: .right, on: on)
                case "both", "stop": self.ring(side: .both, on: side == "stop" ? false : on)
                default: break
                }
            }
            return true
        }
        agentServer.budsCaptureHandler = { [weak self] enable in
            Task { @MainActor [weak self] in
                if enable {
                    _ = self?.startWearCapture()
                } else {
                    self?.stopWearCapture()
                }
            }
            return nil
        }
        agentServer.muteHandler = { [weak self] muted in
            Task { @MainActor [weak self] in
                self?.isMuted = muted
            }
        }
        agentServer.snoozeHandler = { [weak self] minutes in
            Task { @MainActor [weak self] in
                if minutes <= 0 {
                    self?.resumeFromSnooze()
                } else {
                    self?.snooze(minutes: minutes)
                }
                self?.syncBridgeReadCache()
            }
        }
        agentServer.snoozeMinutesProvider = {
            cache.snoozeMinutes
        }
        agentServer.budsEQProvider = {
            cache.eq
        }
        agentServer.budsEQHandler = { [weak self] b, m, t in
            guard cache.budsState.connected, cache.hasCustomEQ else { return false }
            Task { @MainActor [weak self] in
                self?.setCustomEQBands(bass: b, mid: m, treble: t, force: true)
            }
            return true
        }
        agentServer.budsGesturesProvider = {
            cache.gestures
        }

        agentServer.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch event {
                case .snapshotUpdated(let snap):
                    self.agentSnapshot = snap
                    self.refreshPinnedApprovalTimestamp()
                    self.refreshSystemUnlocksState()
                case .approvalRequested(let approval):
                    self.presenceTracker.recordApproval()
                    if self.activeScreen == .pairing {
                        self.activeScreen = .main
                        self.pairingStatusOverride = nil
                    }
                    self.handleIncomingApproval(approval)
                    self.refreshPinnedApprovalTimestamp()
                case .phoneConnected(let info):
                    self.pairedDevices = self.agentServer.listPairedDevices()
                    if !self.hasEverPairedPhone {
                        self.hasEverPairedPhone = true
                        UserDefaults.standard.set(true, forKey: "np_ever_paired_phone")
                    }
                    if self.activeScreen == .pairing {
                        self.pairingStatusOverride = info.isAndroidApp
                            ? "[ANDROID APP CONNECTED ✓]"
                            : "[PHONE CONNECTED ✓]"
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                            guard let self, self.activeScreen == .pairing else { return }
                            self.closePairingView()
                        }
                    }
                case .pairingClaimRequested(let claim):
                    self.pendingPairingClaim = claim
                    if self.isWelcomeWindowVisible?() != true {
                        self.onAutoExpandRequested?()
                    }
                case .pairingClaimResolved(let claimID, let approved):
                    if self.pendingPairingClaim?.id == claimID {
                        self.pendingPairingClaim = nil
                    }
                    self.pairedDevices = self.agentServer.listPairedDevices()
                    if approved {
                        self.activePairingURL = nil
                        self.pairingSecondsRemaining = 0
                        self.pairingCountdownTask?.cancel()
                    }
                case .handoffCompleted(let deviceName, _):
                    self.pairedDevices = self.agentServer.listPairedDevices()
                    self.statusMessage = "\(deviceName) moved to Safari"
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
                        if self?.statusMessage == "\(deviceName) moved to Safari" {
                            self?.statusMessage = "[READY]"
                        }
                    }
                case .approvalResolved:
                    self.activePinchApprovalID = nil
                case .agentCompleted(let agent, let repo, let summary, let duration):
                    self.presenceTracker.recordCompleted()
                    self.historyStore.append(HistoryEventRecord(
                        sessionID: "\(agent)-\(repo)",
                        agentName: agent,
                        repoName: repo,
                        kind: "completed",
                        humanizedSummary: summary,
                        durationSeconds: duration
                    ))
                    self.todaySessions = self.historyStore.loadTodaySessions()
                    if self.meetingMode.isQuiet {
                        self.completedDuringMeetingCount += 1
                    }
                    // Tester Fix #4: DoneSoundPolicy (default .longTasksOnly, 30s coalesce, per-session mute)
                    let sessionKey = "\(agent)-\(repo)"
                    self.doneSoundPolicy.mutedSessionIDs = self.mutedSessionIDs
                    let doneDecision = self.doneSoundPolicy.evaluate(
                        mode: self.doneSoundMode,
                        sessionID: sessionKey,
                        turnDurationSeconds: duration,
                        frontmostAppOwnsSession: false
                    )
                    if doneDecision.coalescedCount > 1 {
                        self.doneCoalesceText = "\(doneDecision.coalescedCount) DONE"
                        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) { [weak self] in
                            self?.doneCoalesceText = nil
                        }
                    }
                    if doneDecision.shouldPlaySound && self.canPlayEarbudAudio && !self.meetingMode.isQuiet && self.presenceState == .atDesk && self.audioMode != .silent {
                        if self.spatialEarconsEnabled { self.earcons.play(.agentDoneLeft) }
                        if self.audioMode == .fullTTS,
                           let speech = DurationFormatter.formatCompletionSpeech(agentName: agent, repoName: repo, durationSeconds: duration) {
                            self.tts.speakNow(speech, interrupt: false)
                        }
                    }
                case .agentErrored(let agent, let repo, _):
                    if self.canPlayEarbudAudio && self.presenceState == .atDesk && self.audioMode != .silent {
                        if self.spatialEarconsEnabled { self.earcons.play(.riskCenter) }
                        if self.audioMode == .fullTTS {
                            self.tts.speakNow("Error in \(repo) from \(agent).")
                        }
                    }
                case .questionAsked(let q):
                    self.selectedTab = .agents
                    self.statusMessage = q.isRisky ? "[RISKY QUESTION — SCREEN ONLY]" : "[QUESTION WAITING]"
                    self.onAutoExpandRequested?()
                    if self.canPlayEarbudAudio && self.presenceState == .atDesk && self.audioMode != .silent {
                        if self.spatialEarconsEnabled { self.earcons.play(q.isRisky ? .riskCenter : .approvalRight) }
                        if self.audioMode == .fullTTS {
                            let spoken = q.isRisky
                                ? "Question from \(q.agentName). Answer on screen — this sounds risky."
                                : "\(q.agentName) asks: \(q.question)"
                            self.tts.speakNow(spoken, interrupt: true)
                        }
                    }
                case .questionAnswered:
                    break
                case .cliNotify(let text, let level):
                    self.statusMessage = "[\(level.uppercased())]"
                    if self.canPlayEarbudAudio && self.presenceState == .atDesk && self.audioMode != .silent {
                        if self.spatialEarconsEnabled {
                            self.earcons.play(level == "error" ? .riskCenter : .agentDoneLeft)
                        }
                        if self.audioMode == .fullTTS {
                            self.tts.speakNow(text, interrupt: false)
                        }
                    }
                case .legacyV1ClientConnected(let clientVer):
                    self.legacyV1ClientWarning = "[PHONE APP OUT OF DATE (\(clientVer)) — UPDATE IT FOR ENCRYPTION]"
                case .handoffReceived(let item):
                    self.pendingIncomingHandoff = item
                    self.lastHandoffPreview = String(item.text.prefix(80))
                    self.statusMessage = item.looksLikeCommand ? "[HANDOFF — CHECK COMMAND]" : "[HANDOFF READY]"
                }
            }
        }
    }

    private func handleIncomingApproval(_ approval: PendingApproval) {
        let isHighRisk = approval.riskTier == .elevated || approval.riskTier == .critical
        if isHighRisk {
            // ALWAYS auto-expand the Notch for Critical/Elevated review, even during a call!
            selectedTab = .agents
            statusMessage = "[REVIEW ON SCREEN]"
            onAutoExpandRequested?()
        }

        // Presence Handoff: when AFK, stay quiet on Mac so Phone Companion handles audio
        guard presenceState == .atDesk else {
            statusMessage = "[SENT TO PHONE]"
            return
        }

        // Call-Active Safety Guard: ONLY silence audio/tap — never hide visual alerts!
        let callActive = CallDetector.isMicrophoneActiveInCall(excludingOwnVoiceListening: isListeningVoice)
        self.isInCall = callActive
        if callActive {
            statusMessage = "[ON A CALL — SOUND OFF]"
            return
        }

        let allowEarbudWindow = PinchApprovalController.shouldOpenWindow(
            isMediaPlaying: media.state.isPlaying,
            allowsGesture: approval.riskTier.allowsPinchApproval,
            audioModeAllows: audioMode == .fullTTS,
            canPlayAudio: canPlayEarbudAudio
        )

        if self.canPlayEarbudAudio && self.audioMode != .silent {
            if spatialEarconsEnabled {
                earcons.play(isHighRisk ? .riskCenter : .approvalRight)
            }
            // Tester Fix #5: Shoulder Tap only on Elevated/Critical, only when already in ANC, max 1 per 2 min, off by default
            let isCurrentlyANC = (deviceState.noiseControl?.mode == .anc)
            if deviceState.isConnected && ShoulderTapPolicy.shouldPulse(
                isEnabled: physicalANCTapEnabled,
                isHighRisk: isHighRisk,
                isCallActive: isInCall,
                isMeetingQuiet: meetingMode.isQuiet,
                currentModeIsANC: isCurrentlyANC,
                lastPulseAt: lastShoulderTapAt
            ) {
                lastShoulderTapAt = Date()
                suppressAutoANCUntil = Date().addingTimeInterval(3.5)
                client.triggerANCTap(duration: 2.0)
            }
            if audioMode == .fullTTS {
                let spoken = (!allowEarbudWindow && media.state.isPlaying && approval.riskTier.allowsPinchApproval)
                    ? "Approval \(approval.shortNumber) in \(approval.repoName). Approve on screen or phone."
                    : approval.humanizedSummary
                tts.speakNow(spoken, interrupt: true)
            }
        }

        if allowEarbudWindow {
            activePinchApprovalID = approval.id
            pinch.beginWindow(for: approval.id, title: approval.humanizedSummary, duration: approvalWindowSeconds)
        } else {
            activePinchApprovalID = approval.id
        }
    }

    private func bindPinchController() {
        pinch.onAction = { [weak self] action in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if Date() < self.suppressPinchUntil { return }
                switch action {
                case .approveFirstTap:
                    if self.spatialEarconsEnabled { self.earcons.play(.agentDoneLeft) }
                    self.statusMessage = "[TAP AGAIN TO CONFIRM]"
                case .approvePendingUndo:
                    if self.spatialEarconsEnabled { self.earcons.play(.approvedClick) }
                    self.statusMessage = "[APPROVING IN 3S — DENY TO UNDO]"
                case .approveUndone:
                    if self.spatialEarconsEnabled { self.earcons.play(.deniedTick) }
                    self.statusMessage = "[APPROVAL UNDONE]"
                    if self.canPlayEarbudAudio { self.tts.speakNow("Cancelled.", interrupt: true) }
                case .approve(let id):
                    self.approve(id, by: "earbud")
                    if self.canPlayEarbudAudio { self.tts.speakNow("Approved.", interrupt: true) }
                case .deny(let id):
                    self.deny(id, by: "earbud")
                    if self.canPlayEarbudAudio { self.tts.speakNow("Denied.", interrupt: true) }
                case .readDetails(let id):
                    if let item = self.agentSnapshot.pendingApprovals.first(where: { $0.id == id }) {
                        self.tts.speakNow("Command: \(item.rawCommand)", interrupt: true)
                    }
                case .timedOut:
                    self.activePinchApprovalID = nil
                case .calibrationDetected(let command, let mapped):
                    self.lastDetectedTapText = "DETECTED: \(command.rawValue) → \(mapped.rawValue)"
                    if self.spatialEarconsEnabled { self.earcons.play(.approvedClick) }
                }
            }
        }
    }

    private static func discoverMobileDirectory() -> URL? {
        var candidates: [URL] = []
        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("mobile"))
        }
        candidates.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("mobile"))
        return candidates.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("index.html").path) }
    }
}
