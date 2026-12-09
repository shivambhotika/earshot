import SwiftUI
import AppKit
import CoreImage.CIFilterBuiltins
import NothingProtocol
import AgentBridge
import AudioEngine

/// True macOS Notch shape with smooth concave top ears curving seamlessly out of the top bezel.
public struct NotchBezelShape: Shape {
    var topEarRadius: CGFloat = 10
    var bottomRadius: CGFloat = 16

    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topEarRadius, bottomRadius) }
        set {
            topEarRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    public func path(in rect: CGRect) -> Path {
        let ear = min(topEarRadius, rect.width / 6)
        let bot = min(bottomRadius, rect.height / 2)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        // Concave left ear
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + ear, y: rect.minY + ear),
            control: CGPoint(x: rect.minX + ear, y: rect.minY)
        )
        p.addLine(to: CGPoint(x: rect.minX + ear, y: rect.maxY - bot))
        // Bottom-left rounded corner
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + ear + bot, y: rect.maxY),
            control: CGPoint(x: rect.minX + ear, y: rect.maxY)
        )
        p.addLine(to: CGPoint(x: rect.maxX - ear - bot, y: rect.maxY))
        // Bottom-right rounded corner
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX - ear, y: rect.maxY - bot),
            control: CGPoint(x: rect.maxX - ear, y: rect.maxY)
        )
        p.addLine(to: CGPoint(x: rect.maxX - ear, y: rect.minY + ear))
        // Concave right ear
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - ear, y: rect.minY)
        )
        p.closeSubpath()
        return p
    }
}

/// MacBook Notch Cockpit — Nothing Design System v3.0 + True Around-the-Notch Layout + Live Media Bar.
public struct NotchCockpitView: View {
    @Bindable var store: PilotStore
    @ObservedObject private var afterMeeting = AfterMeetingController.shared
    @ObservedObject private var usage = UsageController.shared
    @ObservedObject private var aware = MacAwarenessController.shared
    @State private var expandedMeetingQuoteID: String? = nil
    let geometry: NotchGeometry
    let expandedWidth: CGFloat
    let onExpandChanged: (Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var pinnedSteerFocused: Bool

    @State private var steerDrafts: [String: String] = [:]
    @State private var voiceCommandInput: String = ""
    @State private var copiedPhoneLink = false
    @State private var copiedCommandID: String? = nil
    @State private var confirmingClearHistory = false
    @State private var showHealthChecks = false
    @State private var confirmingZshHook = false
    @State private var showBrowserJSHelp = false
    @State private var confirmingNewCode = false
    @State private var pinnedHoldActive = false
    @State private var pinnedHoldProgress: CGFloat = 0
    @State private var pinnedHoldWorkItem: DispatchWorkItem?
    @State private var queuedSessionNoteInput: String = ""

    private var p: NothingPalette { store.palette }
    private var topBarHeight: CGFloat { max(34, geometry.notchHeight) }
    private var collapsedWidth: CGFloat {
        geometry.hasHardwareNotch ? geometry.cutoutWidth + 196 : 280
    }

    public var body: some View {
        let pendingCount = store.agentSnapshot.pendingApprovals.count
        let shouldShowDormant = !store.autoHideNotch
            || store.isHoveringDormant
            || pendingCount > 0
            || store.showConnectionGlide
            || store.isListeningVoice

        let currentWidth = store.isExpanded ? expandedWidth : collapsedWidth
        let currentHeight: CGFloat = store.isExpanded ? 376 : topBarHeight
        // True pitch-black hardware notch blend: zero visible border when dormant in dark mode unless urgent!
        let strokeColor: Color = pendingCount > 0
            ? p.accent
            : (store.isExpanded ? (store.isDarkMode ? Color(hex: 0x1E1E1E) : p.borderVisible) : Color.clear)

        VStack(spacing: 0) {
            if store.isExpanded {
                if let claim = store.pendingPairingClaim {
                    pairingClaimBanner(claim)
                }
                if store.activeScreen == .pairing {
                    pairingTopBar
                        .frame(height: topBarHeight)

                    Rectangle().fill(p.border).frame(height: 1)

                    standalonePairingView
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if store.activeScreen == .settings {
                    settingsTopBar
                        .frame(height: topBarHeight)

                    Rectangle().fill(p.border).frame(height: 1)

                    PilotSettingsView(store: store, p: p)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // Top bar sits DIRECTLY LEFT & RIGHT of the physical camera cutout (ZERO wasted vertical space!)
                    expandedTopBar
                        .frame(height: topBarHeight)

                    Rectangle().fill(p.border).frame(height: 1)

                    // Main Content
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 16) {
                            if let ev = aware.topEvent {
                                macAwarenessCard(ev, compact: store.currentApproval != nil)
                            }
                            if store.isKeepingMacAwake {
                                let n = ActiveWorkEvaluator.freshActiveSessionCount(
                                    sessions: store.agentSnapshot.sessions,
                                    pendingApprovals: store.agentSnapshot.pendingApprovals
                                )
                                Text("KEEPING MAC AWAKE · \(max(1, n)) \(n == 1 ? "agent" : "agents")")
                                    .font(NothingType.label(11, weight: .medium))
                                    .foregroundStyle(p.textSecondary)
                                    .help("Your Mac won't fall asleep on its own while agents are working. Closing the lid still sleeps it.")
                            }
                            if store.selectedTab == .agents {
                                usageOverviewBlock
                            }
                            if let dirty = afterMeeting.dirtyRepoWarning {
                                dirtyRepoBanner(repoPath: dirty.repoPath)
                            } else if let batch = afterMeeting.activeBatch {
                                meetingTaskCard(batch)
                            }
                            if store.showSnoozePicker {
                                HStack(spacing: 8) {
                                    Text("SNOOZE ALERTS")
                                        .font(NothingType.label(9, weight: .bold))
                                        .foregroundStyle(p.textSecondary)
                                    Spacer()
                                    if store.isSnoozed {
                                        Button("RESUME (\(store.snoozeRemainingMinutes)M)") { store.resumeFromSnooze() }
                                            .font(NothingType.label(9, weight: .bold))
                                            .foregroundStyle(p.accent)
                                            .buttonStyle(.plain)
                                    }
                                    ForEach([15, 30, 60], id: \.self) { mins in
                                        Button("\(mins)M") { store.snooze(minutes: mins) }
                                            .font(NothingType.label(9, weight: .bold))
                                            .foregroundStyle(p.textDisplay)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                                            .buttonStyle(.plain)
                                    }
                                    Button("×") { store.showSnoozePicker = false }
                                        .font(NothingType.label(10))
                                        .foregroundStyle(p.textSecondary)
                                        .buttonStyle(.plain)
                                }
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderVisible, lineWidth: 1))
                            }
                            if let upd = store.availableUpdate {
                                HStack(spacing: 6) {
                                    Text("UPDATE v\(upd.version) READY")
                                        .font(NothingType.label(9, weight: .bold))
                                        .tracking(0.8)
                                        .foregroundStyle(p.textDisplay)
                                    Spacer()
                                    Button("UPDATE NOW") {
                                        store.installAvailableUpdate()
                                    }
                                    .font(NothingType.label(9, weight: .bold))
                                    .foregroundStyle(p.black)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(p.textDisplay))
                                    .buttonStyle(.plain)
                                    Button("VIEW") {
                                        if let openWindow = store.onOpenSettingsWindowRequested {
                                            openWindow()
                                        } else {
                                            store.activeScreen = .settings
                                        }
                                    }
                                    .font(NothingType.label(9, weight: .bold))
                                    .foregroundStyle(p.textSecondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                                    .buttonStyle(.plain)
                                }
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderVisible, lineWidth: 1))
                            }
                            if let chip = store.autoANCChipText {
                                HStack(spacing: 6) {
                                    Circle().fill(p.success).frame(width: 5, height: 5)
                                    Text(chip)
                                        .font(NothingType.label(9, weight: .bold))
                                        .tracking(0.6)
                                        .foregroundStyle(p.textPrimary)
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 6).fill(p.surface))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: 1))
                            }
                            // Approvals win over tabs: canonical currentApproval always pinned at top
                            if let pinned = store.currentApproval {
                                pinnedApprovalCard(
                                    pinned,
                                    extraCount: max(0, store.agentSnapshot.pendingApprovals.count - 1)
                                )
                            }
                            if let q = store.agentSnapshot.pendingQuestions.first {
                                pendingQuestionCard(q)
                            }
                            if let notice = store.defaultsMigrationNotice {
                                HStack(spacing: 8) {
                                    Text(notice)
                                        .font(NothingType.body(11, weight: .medium))
                                        .foregroundStyle(p.textPrimary)
                                    Spacer()
                                    Button("OK") { store.defaultsMigrationNotice = nil }
                                        .font(NothingType.label(9, weight: .bold))
                                        .foregroundStyle(p.interactive)
                                        .buttonStyle(.plain)
                                }
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderVisible, lineWidth: 1))
                            }
                            if let warn = store.legacyV1ClientWarning {
                                HStack(spacing: 8) {
                                    Text(warn)
                                        .font(NothingType.label(9, weight: .bold))
                                        .foregroundStyle(p.accent)
                                    Spacer()
                                    Button("×") { store.legacyV1ClientWarning = nil }
                                        .font(NothingType.label(10))
                                        .foregroundStyle(p.textSecondary)
                                        .buttonStyle(.plain)
                                }
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.accent.opacity(0.6), lineWidth: 1))
                            }
                            if let chip = store.micOverrideChipText {
                                HStack(spacing: 8) {
                                    Text(chip)
                                        .font(NothingType.label(9, weight: .bold))
                                        .foregroundStyle(p.textDisplay)
                                    Spacer()
                                    Button("UNDO") { store.undoMicOverride() }
                                        .font(NothingType.label(9, weight: .bold))
                                        .foregroundStyle(p.accent)
                                        .buttonStyle(.plain)
                                }
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderVisible, lineWidth: 1))
                            }
                            if let kokoroWarn = store.kokoroFallbackNotice {
                                HStack(spacing: 8) {
                                    Text(kokoroWarn)
                                        .font(NothingType.label(9, weight: .bold))
                                        .foregroundStyle(p.warning)
                                    Spacer()
                                    Button("×") { store.kokoroFallbackNotice = nil }
                                        .font(NothingType.label(10))
                                        .foregroundStyle(p.textSecondary)
                                        .buttonStyle(.plain)
                                }
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.warning.opacity(0.5), lineWidth: 1))
                            }
                            if let handoff = store.pendingIncomingHandoff {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text("HANDOFF FROM \(handoff.from.uppercased())")
                                            .font(NothingType.label(9, weight: .bold))
                                            .foregroundStyle(p.textSecondary)
                                        Spacer()
                                        if handoff.looksLikeCommand {
                                            Text("LOOKS LIKE A COMMAND — CHECK BEFORE PASTING")
                                                .font(NothingType.label(8, weight: .bold))
                                                .foregroundStyle(p.accent)
                                        }
                                    }
                                    Text(handoff.text)
                                        .font(NothingType.body(11))
                                        .foregroundStyle(p.textPrimary)
                                        .lineLimit(3)
                                    HStack(spacing: 8) {
                                        Button("COPY") { store.copyPendingHandoff() }
                                            .font(NothingType.label(9, weight: .bold))
                                            .foregroundStyle(Color.white)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 4)
                                            .background(Capsule().fill(p.interactive))
                                            .buttonStyle(.plain)
                                        Button("DISMISS") { store.dismissPendingHandoff() }
                                            .font(NothingType.label(9, weight: .bold))
                                            .foregroundStyle(p.textSecondary)
                                            .buttonStyle(.plain)
                                    }
                                }
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(handoff.looksLikeCommand ? p.accent : p.borderVisible, lineWidth: 1))
                            }
                            if let recap = store.returnToDeskRecap {
                                HStack(spacing: 8) {
                                    Text(recap)
                                        .font(NothingType.body(11, weight: .medium))
                                        .foregroundStyle(p.textPrimary)
                                    Spacer()
                                    Button("×") { store.returnToDeskRecap = nil }
                                        .font(NothingType.label(10))
                                        .foregroundStyle(p.textSecondary)
                                        .buttonStyle(.plain)
                                }
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderVisible, lineWidth: 1))
                            }
                            switch store.selectedTab {
                            case .agents: pilotTab
                            case .nothingX: budsTab
                            case .audio: voiceTab
                            }
                        }
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                    }

                    // Persistent Live Media Bar (Spotify / Apple Music / Browser YouTube thumbnail + controls + app/tab volume)
                    if store.media.state.hasMedia {
                        Rectangle().fill(p.border).frame(height: 1)
                        nowPlayingBar
                            .padding(.horizontal, 22)
                            .padding(.vertical, 9)
                            .background(store.isDarkMode ? Color(hex: 0x080808) : p.surface)
                    }
                }
            } else {
                dormantPillContent(visible: shouldShowDormant)
                    .frame(height: topBarHeight)
            }
        }
        .frame(width: currentWidth, height: currentHeight, alignment: .top)
        .background(
            ZStack {
                (store.isExpanded || shouldShowDormant) ? (store.isDarkMode ? Color.black : p.black) : Color.clear
                if store.isExpanded && !reduceMotion {
                    DotMatrixBackground(dotColor: store.isDarkMode ? Color.white.opacity(0.04) : p.border)
                }
            }
        )
        .clipShape(NotchBezelShape(topEarRadius: store.isExpanded ? 12 : 8, bottomRadius: store.isExpanded ? 16 : 12))
        .overlay(
            NotchBezelShape(topEarRadius: store.isExpanded ? 12 : 8, bottomRadius: store.isExpanded ? 16 : 12)
                .stroke((store.isExpanded || shouldShowDormant) ? strokeColor : Color.clear, lineWidth: pendingCount > 0 ? 1 : 0.5)
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? nil : .timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.22), value: store.isExpanded)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: shouldShowDormant)
        .onChange(of: store.focusPinnedSteerTrigger) { _, _ in
            pinnedSteerFocused = true
        }
    }

    // MARK: - Dormant Pill (Auto-hides cleanly into hardware notch; icon-first left wing + crisp ANC/battery right wing)

    private func dormantPillContent(visible: Bool) -> some View {
        let pendingCount = store.agentSnapshot.pendingApprovals.count
        let wingWidth: CGFloat = geometry.hasHardwareNotch ? 88 : 114

        return HStack(spacing: 0) {
            // Left Wing: Minimal icon only (NO redundant "PILOT" text!)
            HStack(spacing: 6) {
                if pendingCount > 0 {
                    Circle().fill(p.accent).frame(width: 6, height: 6)
                    Text("\(pendingCount)")
                        .font(NothingType.label(10, weight: .bold))
                        .foregroundStyle(p.accent)
                } else if store.isListeningVoice {
                    Image(systemName: "waveform")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(p.accent)
                } else if store.media.state.hasMedia, let art = store.media.cachedArtwork {
                    Image(nsImage: art)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 18, height: 18)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(p.borderVisible, lineWidth: 0.5))

                    Image(systemName: store.media.state.isPlaying ? "waveform" : "pause")
                        .font(.system(size: 11))
                        .foregroundStyle(p.textSecondary)
                } else if store.media.state.hasMedia {
                    Image(systemName: "music.note")
                        .font(.system(size: 12))
                        .foregroundStyle(p.textSecondary)
                    Image(systemName: store.media.state.isPlaying ? "waveform" : "pause")
                        .font(.system(size: 11))
                        .foregroundStyle(p.textSecondary)
                } else {
                    Image(systemName: "earbuds")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(store.deviceState.isConnected ? p.textDisplay : p.textSecondary)
                    Circle()
                        .fill(store.deviceState.isConnected ? p.success : p.textDisabled)
                        .frame(width: 5, height: 5)
                }
            }
            .frame(width: wingWidth, alignment: .leading)
            .opacity(visible ? 1 : 0)

            if geometry.hasHardwareNotch {
                Spacer().frame(width: geometry.cutoutWidth)
            } else {
                Spacer(minLength: 16)
            }

            // Right Wing: Battery OR Usage + 1.5 CAM tag & 6x6 status dot
            HStack(spacing: 5) {
                if aware.isCameraOn && aware.config.cameraQuiet {
                    Text("CAM")
                        .font(NothingType.label(11, weight: .bold))
                        .foregroundStyle(p.textSecondary)
                }
                if usage.shouldShowUsageInDormantPill(), let top = usage.aggregate.highestFiveHour() {
                    let isRed = top.percent >= 90.0
                    let filled = max(0, min(4, Int((top.percent / 25.0).rounded())))
                    SegmentedBar(
                        filledSegments: filled,
                        totalSegments: 4,
                        activeColor: isRed ? p.accent : p.textDisplay,
                        emptyColor: p.borderVisible
                    )
                    .frame(width: 22)

                    Text("\(top.code) \(Int(top.percent.rounded()))%")
                        .font(NothingType.label(9, weight: .bold))
                        .foregroundStyle(isRed ? p.accent : (top.isStale ? p.textSecondary : p.textPrimary))
                } else {
                    Image(systemName: ancSystemIcon)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(store.deviceState.noiseControl?.mode == .anc ? p.textDisplay : p.textSecondary)

                    if let level = store.deviceState.battery.lowestPrimaryLevel {
                        if store.hasLowBattery {
                            Circle()
                                .fill(p.accent)
                                .frame(width: 5, height: 5)
                        }
                        SegmentedBar(
                            filledSegments: max(1, Int((Double(level) / 25.0).rounded())),
                            totalSegments: 4,
                            activeColor: level <= 15 ? p.accent : p.textDisplay,
                            emptyColor: p.borderVisible
                        )
                        .frame(width: 22)

                        Text("\(level)%")
                            .font(NothingType.label(9, weight: .bold))
                            .foregroundStyle(level <= 15 ? p.accent : p.textPrimary)
                    } else {
                        Text("--")
                            .font(NothingType.label(9))
                            .foregroundStyle(p.textDisabled)
                    }
                }
                if let ev = aware.topEvent, ev.priority == .urgent || ev.priority == .heads {
                    Circle()
                        .fill(ev.priority == .urgent ? p.accent : p.warning)
                        .frame(width: 6, height: 6)
                        .padding(.leading, 2)
                }
            }
            .frame(width: wingWidth, alignment: .trailing)
            .opacity(visible ? 1 : 0)
        }
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
        .onHover { hovering in
            store.isHoveringDormant = hovering
        }
        .onTapGesture {
            onExpandChanged(true)
        }
        .overlay(alignment: .bottom) {
            if visible && store.showConnectionGlide, let name = store.deviceState.deviceName {
                Text("\(name.uppercased()) CONNECTED")
                    .font(NothingType.label(8, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(p.success)
                    .padding(.bottom, 2)
            }
        }
    }

    private var ancSystemIcon: String {
        switch store.deviceState.noiseControl?.mode {
        case .anc: return "ear.and.waveform"
        case .transparency: return "waveform"
        case .off, nil: return "speaker.slash"
        }
    }

    // MARK: - Expanded Top Bar (Sits ON the Notch Row — Left = Tabs, Center = Camera, Right = Icons)

    private var expandedTopBar: some View {
        HStack(spacing: 0) {
            // Left of Camera Cutout: Clean 1-word tabs (PILOT • BUDS • VOICE)
            HStack(spacing: 4) {
                ForEach(CockpitTab.allCases) { tab in
                    let active = store.selectedTab == tab
                    Button {
                        store.selectedTab = tab
                    } label: {
                        Text(tab.rawValue)
                            .font(NothingType.label(10, weight: active ? .bold : .regular))
                            .tracking(0.8)
                            .foregroundStyle(active ? p.textDisplay : p.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .overlay(alignment: .bottom) {
                                if active {
                                    Rectangle()
                                        .fill(p.textDisplay)
                                        .frame(height: 1.5)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Center: Exact physical camera cutout width (pure black — zero overlap!)
            if geometry.hasHardwareNotch {
                Spacer().frame(width: geometry.cutoutWidth)
            }

            // Right of Camera Cutout: Crisp 14pt Monoline Icon Controls (Mute • QR • Voice • Settings • Hide)
            HStack(spacing: 8) {
                Image(systemName: store.isMuted || store.isSnoozed ? "speaker.slash" : "speaker.wave.2")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(store.isMuted || store.isSnoozed ? p.accent : p.textSecondary)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if store.isSnoozed { store.resumeFromSnooze() }
                        else { store.isMuted.toggle() }
                    }
                    .onLongPressGesture(minimumDuration: 0.45) {
                        store.showSnoozePicker.toggle()
                    }
                    .help(store.isSnoozed ? "Snoozed (\(store.snoozeRemainingMinutes)m left) — click to resume, hold to change" : "Mute (hold to snooze)")
                    .accessibilityLabel("Mute or hold to snooze alerts")

                iconButton(
                    systemName: "qrcode",
                    tint: store.activeScreen == .pairing ? p.textDisplay : p.textSecondary,
                    help: "Pair Phone Companion (QR)"
                ) {
                    if store.activeScreen == .pairing {
                        confirmingNewCode = false
                        store.closePairingView()
                    } else {
                        confirmingNewCode = false
                        store.openPairingView()
                    }
                }

                iconButton(
                    systemName: store.isListeningVoice ? "waveform" : "mic",
                    tint: store.isListeningVoice ? p.accent : p.textSecondary,
                    help: "On-Device Voice Steer (⌥⇧V)"
                ) {
                    store.toggleVoiceListening()
                }

                iconButton(
                    systemName: "gearshape",
                    tint: p.textSecondary,
                    help: "Open Settings (⌘,)"
                ) {
                    if let openWindow = store.onOpenSettingsWindowRequested {
                        openWindow()
                    } else {
                        store.refreshAgentHookStatuses()
                        store.activeScreen = (store.activeScreen == .settings) ? .main : .settings
                    }
                }

                iconButton(
                    systemName: "chevron.up",
                    tint: p.textSecondary,
                    help: "Collapse Notch (⌥⇧Space)"
                ) {
                    onExpandChanged(false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 18)
    }

    private var settingsTopBar: some View {
        HStack(spacing: 0) {
            Button {
                store.activeScreen = .main
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .semibold))
                    Text("BACK")
                        .font(NothingType.label(10, weight: .bold))
                        .tracking(0.8)
                }
                .foregroundStyle(p.textPrimary)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)

            if geometry.hasHardwareNotch {
                Spacer().frame(width: geometry.cutoutWidth)
            }

            HStack(spacing: 10) {
                Text("SETTINGS")
                    .font(NothingType.label(10, weight: .bold))
                    .tracking(1.0)
                    .foregroundStyle(p.textSecondary)
                iconButton(systemName: "chevron.up", tint: p.textSecondary, help: "Collapse Notch") {
                    onExpandChanged(false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 22)
    }

    // MARK: - Live Now Playing Bar (Thumbnail + Controls + App-Specific Media Volume)

    private var nowPlayingBar: some View {
        let media = store.media.state
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                // Album Artwork Thumbnail (NSCache-backed, no flicker on refresh)
                Group {
                    if let art = store.media.cachedArtwork {
                        Image(nsImage: art)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: media.app == .phone ? "iphone" : "music.note")
                            .font(.system(size: 13))
                            .foregroundStyle(media.app == .phone ? p.accent : p.textSecondary)
                    }
                }
                .frame(width: 36, height: 36)
                .background(p.surfaceRaised)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderVisible, lineWidth: 1))

                // Track Info
                VStack(alignment: .leading, spacing: 2) {
                    Text(media.title)
                        .font(NothingType.body(12, weight: .medium))
                        .foregroundStyle(p.textDisplay)
                        .lineLimit(1)
                    Text("\(media.artist) • \(media.app.rawValue.uppercased())")
                        .font(NothingType.label(9))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Transport Controls
                HStack(spacing: 10) {
                    iconButton(systemName: "backward.end", tint: p.textPrimary, help: "Previous Track") {
                        store.media.previousTrack()
                    }
                    iconButton(systemName: media.isPlaying ? "pause" : "play", tint: p.textDisplay, help: "Play / Pause") {
                        store.media.playPause()
                    }
                    iconButton(systemName: "forward.end", tint: p.textPrimary, help: "Next Track") {
                        store.media.nextTrack()
                    }
                }

                Rectangle().fill(p.borderVisible).frame(width: 1, height: 20)

                // Media-Specific App Volume Toggle + Mechanical Slider (falls back cleanly to system volume)
                HStack(spacing: 6) {
                    iconButton(
                        systemName: media.appVolume == 0 ? "speaker.slash" : "speaker.wave.2",
                        tint: media.appVolume == 0 ? p.accent : p.textSecondary,
                        help: "Mute/Unmute \(media.app.rawValue)"
                    ) {
                        store.media.toggleMuteMedia()
                    }

                    Slider(
                        value: Binding(
                            get: { Double(store.media.state.appVolume) },
                            set: { store.media.setAppVolume(Int($0)) }
                        ),
                        in: 0...100
                    )
                    .controlSize(.mini)
                    .tint(p.textDisplay)
                    .frame(width: 66)

                    Text("\(media.appVolume)")
                        .font(NothingType.label(9))
                        .foregroundStyle(p.textSecondary)
                        .frame(width: 22, alignment: .trailing)
                }
            }

            if let browser = media.jsBlockedBrowser {
                HStack(spacing: 8) {
                    Text("Controls use media keys. Enable Apple Events JS in \(browser) for per-tab volume & live play state.")
                        .font(NothingType.body(10))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        showBrowserJSHelp.toggle()
                    } label: {
                        Text(showBrowserJSHelp ? "HIDE" : "HELP")
                            .font(NothingType.label(9, weight: .bold))
                            .foregroundStyle(p.textDisplay)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
                if showBrowserJSHelp {
                    let steps = browser == "Safari"
                        ? "Safari → Settings → Advanced → Show features for web developers, then Develop → Allow JavaScript from Apple Events."
                        : "\(browser) → View → Developer → Allow JavaScript from Apple Events."
                    Text(steps)
                        .font(NothingType.body(10))
                        .foregroundStyle(p.textDisabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Tab 1: PILOT (Agents & Approvals)

    private var pilotTab: some View {
        let pending = store.agentSnapshot.pendingApprovals
        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("PENDING APPROVALS")
                        .font(NothingType.label(10))
                        .tracking(1.0)
                        .foregroundStyle(p.textSecondary)
                    Text(String(format: "%02d", pending.count))
                        .font(NothingType.display(44))
                        .foregroundStyle(pending.isEmpty ? p.textDisplay : p.accent)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 5) {
                    metaRow("SESSIONS", "\(store.agentSnapshot.sessions.count)")
                    metaRow("PRESENCE", store.presenceState.rawValue)
                    if store.meetingMode != .free {
                        metaRow("MEETING", store.meetingMode.shortLabel)
                    }
                    metaRow("BRIDGE", store.statusMessage)
                }
            }
            .padding(.bottom, 10)
            .overlay(alignment: .bottom) { Rectangle().fill(p.border).frame(height: 1) }

            // Part D1 / C6: "What's new in Earshot 1.0" card for existing 0.x upgraders
            if store.shouldShowWhatsNew10 {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("WHAT'S NEW IN \(Brand.appName.uppercased()) 1.0")
                            .font(NothingType.label(9, weight: .bold))
                            .tracking(0.8)
                            .foregroundStyle(p.textDisplay)
                        Spacer()
                        Button {
                            store.dismissWhatsNew10()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(p.textSecondary)
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Dismiss")
                    }
                    Text("Nothing Pilot is now \(Brand.appName). Your paired phones, hooks, and settings carry over automatically.")
                        .font(NothingType.body(11))
                        .foregroundStyle(p.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderVisible, lineWidth: 1))
            }

            // Part D1: First-run 3-step onboarding card (under 2 minutes)
            if !store.onboardingDismissed && store.agentSnapshot.sessions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("GET STARTED — 3 STEPS")
                            .font(NothingType.label(9, weight: .bold))
                            .tracking(0.8)
                            .foregroundStyle(p.textSecondary)
                        Spacer()
                        Button("SKIP") { store.onboardingDismissed = true }
                            .font(NothingType.label(9, weight: .bold))
                            .foregroundStyle(p.textSecondary)
                            .buttonStyle(.plain)
                    }
                    Text(store.headphoneCapabilityLine)
                        .font(NothingType.label(9))
                        .foregroundStyle(p.textSecondary)
                    HStack(spacing: 6) {
                        actionPill("1. CONNECT AGENTS", filled: true) {
                            store.installCLISymlink()
                            store.installAgentHooks(agent: "all")
                        }
                        actionPill("2. TRY IT (echo hello)", filled: false) {
                            store.sendOnboardingTestApproval()
                        }
                        actionPill("3. PHONE (OPTIONAL)", filled: false) {
                            store.openPairingView()
                        }
                    }
                    if let msg = store.claudeHookSetupMessage {
                        Text(msg)
                            .font(NothingType.label(8))
                            .foregroundStyle(p.success)
                            .lineLimit(2)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderVisible, lineWidth: 1))
            }

            // Build 1.1: 1-Click Git Checkpoint Undo & Push-to-Steer Voice Inbox pill
            HStack(spacing: 8) {
                Button(store.isPushToSteerRecording ? "● LISTENING (STEER)…" : "🎙 PUSH TO STEER") {
                    store.togglePushToSteerToInbox()
                }
                .font(NothingType.label(8, weight: .bold))
                .foregroundStyle(store.isPushToSteerRecording ? Color.white : p.textDisplay)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(store.isPushToSteerRecording ? p.accent : p.surface))
                .overlay(Capsule().stroke(store.isPushToSteerRecording ? p.accent : p.borderVisible, lineWidth: 1))
                .buttonStyle(.plain)

                if let latestCk = store.gitCheckpoints.first {
                    Button("↶ UNDO LAST TURN (\(latestCk.repoName))") {
                        store.undoGitCheckpoint(id: latestCk.id)
                    }
                    .font(NothingType.label(8, weight: .bold))
                    .foregroundStyle(p.textSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                    .buttonStyle(.plain)
                }
                Spacer()
            }

            // First-launch nudge until any phone has connected
            if !store.hasEverPairedPhone && store.onboardingDismissed {
                Button {
                    confirmingNewCode = false
                    store.openPairingView()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "qrcode")
                            .font(.system(size: 10))
                        Text("Get approvals on your phone →")
                            .font(NothingType.body(11, weight: .medium))
                        Spacer()
                    }
                    .foregroundStyle(p.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderVisible, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }

            // Clean 2-way toggle: Approval Gates ON (catch approvals) vs OFF (pure Monitor & Voice Announcements)
            settingRow(
                "APPROVAL GATES",
                detail: store.guardMode == .monitorOnly
                    ? "OFF — Pure Monitor (never blocks agents; announces done/errors)"
                    : "ON — Catches approvals from Devin, Cursor, Claude & Codex",
                isOn: Binding(
                    get: { store.guardMode != .monitorOnly },
                    set: { store.guardMode = $0 ? .guardAll : .monitorOnly }
                )
            )

            if pending.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("[NO PENDING APPROVALS — AGENTS RUNNING CLEAR]")
                        .font(NothingType.label(9))
                        .tracking(0.8)
                        .foregroundStyle(p.textDisabled)

                    HStack(spacing: 8) {
                        actionPill("TEST SAFE", filled: false) { store.simulateApproval(critical: false) }
                        actionPill("TEST CRITICAL", filled: false, isDanger: true) { store.simulateApproval(critical: true) }
                    }
                }
            } else if pending.count > 1 {
                let pinnedID = store.currentApproval?.id
                ForEach(pending.filter { $0.id != pinnedID }) { item in
                    approvalCard(item)
                }
            }

            if store.agentSnapshot.sessions.isEmpty {
                let connectedLabels: [String] = [
                    ("claude", "Claude Code"), ("cursor", "Cursor"), ("codex", "Codex"),
                    ("gemini", "Gemini"), ("windsurf", "Windsurf"), ("opencode", "OpenCode"),
                    ("zed", "Zed"), ("t3code", "T3 Code"), ("cline", "Cline")
                ].compactMap { store.installedAgentStatuses[$0.0] == true ? $0.1 : nil }

                VStack(alignment: .leading, spacing: 6) {
                    if !connectedLabels.isEmpty {
                        HStack(spacing: 6) {
                            Circle().fill(p.success).frame(width: 6, height: 6)
                            Text("READY · WATCHING \(connectedLabels.count) TOOL\(connectedLabels.count == 1 ? "" : "S")")
                                .font(NothingType.label(9, weight: .bold))
                                .tracking(0.8)
                                .foregroundStyle(p.textDisplay)
                        }
                        Text(connectedLabels.joined(separator: " · "))
                            .font(NothingType.body(11, weight: .medium))
                            .foregroundStyle(p.textPrimary)
                        Text("Automatic — start a task in any connected tool and Earshot will appear when it asks for permission.")
                            .font(NothingType.body(11))
                            .foregroundStyle(p.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("No coding tools connected yet.")
                            .font(NothingType.body(12, weight: .medium))
                            .foregroundStyle(p.textPrimary)
                        Text("Connect Claude Code, Cursor, Codex, or Gemini once — Earshot listens automatically after that.")
                            .font(NothingType.body(11))
                            .foregroundStyle(p.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            actionPill("CONNECT ALL TOOLS", filled: true) {
                                store.installCLISymlink()
                                store.installAgentHooks(agent: "all")
                            }
                        }
                        if let msg = store.claudeHookSetupMessage {
                            Text(msg)
                                .font(NothingType.label(9))
                                .foregroundStyle(p.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
                .onAppear { store.refreshAgentHookStatuses() }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("ACTIVE SESSIONS")
                        .font(NothingType.label(10))
                        .tracking(1.0)
                        .foregroundStyle(p.textSecondary)

                    ForEach(store.agentSnapshot.sessions) { session in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(session.agentName) · \(session.repoName)")
                                    .font(NothingType.body(12, weight: .medium))
                                    .foregroundStyle(p.textPrimary)
                                Text(session.lastSummary.isEmpty ? session.status.rawValue.uppercased() : session.lastSummary)
                                    .font(NothingType.label(9))
                                    .foregroundStyle(p.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button("FOCUS") {
                                store.focusAgentSession(session)
                            }
                            .font(NothingType.label(8, weight: .bold))
                            .foregroundStyle(p.interactive)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                            .buttonStyle(.plain)

                            Text(session.status.rawValue.uppercased())
                                .font(NothingType.label(9))
                                .foregroundStyle(session.status == .errored ? p.accent : p.success)
                        }
                        .padding(.vertical, 6)
                        .overlay(alignment: .bottom) { Rectangle().fill(p.border).frame(height: 1) }
                    }
                }
            }

            // Queued Next-Turn Steering Inbox (works even when no approval is blocking!)
            VStack(alignment: .leading, spacing: 6) {
                Text("NEXT-TURN INBOX")
                    .font(NothingType.label(9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(p.textSecondary)
                HStack(spacing: 6) {
                    TextField("Queue note for next turn (e.g. run tests next)...", text: $queuedSessionNoteInput)
                        .textFieldStyle(.plain)
                        .font(NothingType.body(11))
                        .foregroundStyle(p.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(p.black))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.borderVisible, lineWidth: 1))
                        .onSubmit {
                            let txt = queuedSessionNoteInput
                            queuedSessionNoteInput = ""
                            store.enqueueSessionNote(text: txt)
                        }
                    Button("QUEUE") {
                        let txt = queuedSessionNoteInput
                        queuedSessionNoteInput = ""
                        store.enqueueSessionNote(text: txt)
                    }
                    .font(NothingType.label(8, weight: .bold))
                    .foregroundStyle(p.textDisplay)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                    .buttonStyle(.plain)
                }
                if let items = store.agentSnapshot.inboxItems, !items.isEmpty {
                    ForEach(items) { note in
                        HStack(spacing: 6) {
                            Text("[\(note.from.uppercased())] \(note.text)")
                                .font(NothingType.label(8))
                                .foregroundStyle(p.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Button("×") { store.removeInboxItem(id: note.id) }
                                .font(NothingType.label(9))
                                .foregroundStyle(p.textSecondary)
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))

            if !store.todaySessions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("TODAY")
                            .font(NothingType.label(10))
                            .tracking(1.0)
                            .foregroundStyle(p.textSecondary)
                        Spacer()
                        if confirmingClearHistory {
                            HStack(spacing: 8) {
                                Button("YES, CLEAR") {
                                    confirmingClearHistory = false
                                    store.clearTodayHistory()
                                }
                                .font(NothingType.label(9, weight: .bold))
                                .foregroundStyle(p.accent)
                                .buttonStyle(.plain)

                                Button("CANCEL") {
                                    confirmingClearHistory = false
                                }
                                .font(NothingType.label(9, weight: .bold))
                                .foregroundStyle(p.textSecondary)
                                .buttonStyle(.plain)
                            }
                        } else {
                            Button("CLEAR HISTORY") {
                                confirmingClearHistory = true
                            }
                            .font(NothingType.label(9, weight: .bold))
                            .foregroundStyle(p.textSecondary)
                            .buttonStyle(.plain)
                        }
                    }

                    ForEach(store.todaySessions, id: \.id) { row in
                        todaySessionRow(row)
                    }
                }
            }
        }
    }

    private func pinnedApprovalCard(_ item: PendingApproval, extraCount: Int) -> some View {
        let isHighRisk = item.riskTier == .elevated || item.riskTier == .critical
        let isCritical = item.riskTier == .critical
        let holding = pinnedHoldActive || store.isHoldingKeyboardApprove

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(item.riskTier.displayBadge)
                    .font(NothingType.label(9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(isCritical ? Color.white : riskColor(item.riskTier))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(isCritical ? p.accent : Color.clear)
                    .overlay(Capsule().stroke(riskColor(item.riskTier), lineWidth: 1))

                Text("\(item.agentName.uppercased()) // \(item.repoName.uppercased())")
                    .font(NothingType.label(9))
                    .tracking(0.6)
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)

                if let mcp = item.mcpServer, !mcp.isEmpty {
                    Text("MCP:\(mcp.uppercased())")
                        .font(NothingType.label(8, weight: .bold))
                        .foregroundStyle(p.interactive)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .overlay(Capsule().stroke(p.interactive.opacity(0.6), lineWidth: 1))
                }

                Spacer()

                let totalPending = store.agentSnapshot.pendingApprovals.count
                let safePendingCount = store.agentSnapshot.pendingApprovals.filter { $0.riskTier == .safe }.count
                if safePendingCount > 1 {
                    Button("APPROVE ALL SAFE (\(safePendingCount))") {
                        _ = store.agentServer.approveAllSafe(decidedBy: "mac")
                    }
                    .font(NothingType.label(8, weight: .bold))
                    .foregroundStyle(p.success)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .overlay(Capsule().stroke(p.success.opacity(0.6), lineWidth: 1))
                    .buttonStyle(.plain)
                }

                if totalPending > 1 {
                    HStack(spacing: 4) {
                        Button("◀") { store.cycleSelectedApproval(delta: -1) }
                            .font(NothingType.label(8, weight: .bold))
                            .foregroundStyle(p.textPrimary)
                            .buttonStyle(.plain)
                        Text("\(store.currentApprovalIndex + 1)/\(totalPending)")
                            .font(NothingType.label(8, weight: .bold))
                            .foregroundStyle(p.accent)
                        Button("▶") { store.cycleSelectedApproval(delta: 1) }
                            .font(NothingType.label(8, weight: .bold))
                            .foregroundStyle(p.textPrimary)
                            .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(p.black))
                    .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                }
            }

            Text(item.humanizedSummary)
                .font(NothingType.body(12, weight: .medium))
                .foregroundStyle(p.textDisplay)
                .fixedSize(horizontal: false, vertical: true)

            if item.matchedRule != nil || item.riskTier == .safe {
                HStack(spacing: 8) {
                    if let rule = item.matchedRule, !rule.isEmpty {
                        Text("RULE: \(rule)")
                            .font(NothingType.label(8))
                            .foregroundStyle(p.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if item.riskTier == .safe {
                        Button("ALWAYS ALLOW (SAFE)") {
                            store.learnSafeAlwaysAllow(for: item)
                        }
                        .font(NothingType.label(8, weight: .bold))
                        .foregroundStyle(p.success)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .overlay(Capsule().stroke(p.success.opacity(0.55), lineWidth: 1))
                        .buttonStyle(.plain)
                    }
                }
            }

            Text(store.presentationModeEnabled ? "[COMMAND REDACTED — PRESENTATION MODE]" : item.rawCommand)
                .font(NothingType.label(10))
                .foregroundStyle(store.presentationModeEnabled ? p.textDisabled : p.textPrimary)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(p.surfaceRaised))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
                .lineLimit(2)

            if !store.presentationModeEnabled {
                if let diff = item.diffPreview, !diff.isEmpty {
                    diffPreviewBlock(diff)
                } else {
                    let extracted = InlineDiffExtractor.extract(from: item, maxLines: 4)
                    if !extracted.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(extracted) { line in
                                Text("\(line.prefix) \(line.text)")
                                    .font(NothingType.label(9))
                                    .foregroundStyle(line.prefix == "+" ? p.success : (line.prefix == "-" ? p.accent : p.textSecondary))
                                    .lineLimit(1)
                            }
                        }
                        .padding(7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(p.black))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: 1))
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("Steer note (sends deny + instruction)...", text: Binding(
                    get: { steerDrafts[item.id] ?? "" },
                    set: { steerDrafts[item.id] = $0 }
                ))
                .focused($pinnedSteerFocused)
                .textFieldStyle(.plain)
                .font(NothingType.body(11))
                .foregroundStyle(p.textPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(p.black))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderVisible, lineWidth: 1))
                .onSubmit {
                    let note = (steerDrafts[item.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !note.isEmpty {
                        store.deny(item.id, steer: note, by: "mac")
                        steerDrafts[item.id] = ""
                    }
                }
            }

            HStack(spacing: 8) {
                if isHighRisk {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(p.accent.opacity(0.26))
                            Capsule()
                                .fill(p.accent)
                                .frame(width: geo.size.width * (store.isHoldingKeyboardApprove ? 1.0 : pinnedHoldProgress))
                            Text(holding ? "HOLDING 1.5S…" : "HOLD TO APPROVE")
                                .font(NothingType.label(10, weight: .bold))
                                .tracking(0.8)
                                .foregroundStyle(Color.white)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .frame(height: 30)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(p.accent, lineWidth: 1))
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in
                                guard !pinnedHoldActive else { return }
                                pinnedHoldActive = true
                                pinnedHoldProgress = 0
                                withAnimation(.linear(duration: 1.5)) {
                                    pinnedHoldProgress = 1.0
                                }
                                pinnedHoldWorkItem?.cancel()
                                let work = DispatchWorkItem {
                                    if pinnedHoldActive {
                                        pinnedHoldActive = false
                                        pinnedHoldProgress = 0
                                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                                        store.approveWithCriticalGate(item, by: "mac")
                                    }
                                }
                                pinnedHoldWorkItem = work
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
                            }
                            .onEnded { _ in
                                pinnedHoldActive = false
                                withAnimation(.easeOut(duration: 0.15)) {
                                    pinnedHoldProgress = 0
                                }
                                pinnedHoldWorkItem?.cancel()
                                pinnedHoldWorkItem = nil
                            }
                    )
                } else {
                    actionPill("APPROVE", filled: true) {
                        store.approve(item.id, by: "mac")
                    }
                }

                actionPill("DENY", filled: false, isDanger: true) {
                    let note = (steerDrafts[item.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    store.deny(item.id, steer: note.isEmpty ? nil : note, by: "mac")
                    steerDrafts[item.id] = ""
                }

                actionPill("STEER", filled: false) {
                    pinnedSteerFocused = true
                }
            }

            HStack(spacing: 12) {
                Button("FOCUS \((item.terminalApp ?? "TERMINAL").uppercased())") {
                    store.focusApprovalSession(item)
                }
                .font(NothingType.label(9, weight: .bold))
                .foregroundStyle(p.interactive)
                .buttonStyle(.plain)

                Button(copiedCommandID == item.id ? "[COPIED]" : "COPY COMMAND") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.rawCommand, forType: .string)
                    copiedCommandID = item.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                        if copiedCommandID == item.id { copiedCommandID = nil }
                    }
                }
                .font(NothingType.label(9, weight: .bold))
                .foregroundStyle(p.textSecondary)
                .buttonStyle(.plain)

                if !item.repoPath.isEmpty {
                    Button("OPEN REPO") {
                        RepoOpener.openInFinder(SessionWindowFocuser.cleanRepoPath(item.repoPath))
                    }
                    .font(NothingType.label(9, weight: .bold))
                    .foregroundStyle(p.textSecondary)
                    .buttonStyle(.plain)
                }

                Spacer()
            }

            Text(isHighRisk
                ? "Hold ⏎ Approve · ⌫ Deny · S Steer · Esc Close"
                : "⏎ Approve · ⌫ Deny · S Steer · Esc Close")
                .font(NothingType.label(9))
                .foregroundStyle(p.textDisabled)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(isCritical ? p.accent : p.borderVisible, lineWidth: 1))
    }

    private func diffPreviewBlock(_ diff: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(diff.split(separator: "\n", omittingEmptySubsequences: false).prefix(10).enumerated()), id: \.offset) { _, rawLine in
                let line = String(rawLine)
                let tint: Color = line.hasPrefix("+") ? p.success : (line.hasPrefix("-") ? p.accent : p.textSecondary)
                Text(line)
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .foregroundStyle(tint)
                    .lineLimit(1)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.black))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderVisible, lineWidth: 1))
    }

    private func approvalCard(_ item: PendingApproval) -> some View {
        let isCritical = item.riskTier == .critical
        let isGestureLive = store.activePinchApprovalID == item.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(item.agentName.uppercased()) // \(item.repoName.uppercased())")
                    .font(NothingType.label(9))
                    .tracking(0.8)
                    .foregroundStyle(p.textSecondary)
                Spacer()
                Text(item.riskTier.displayBadge)
                    .font(NothingType.label(9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(riskColor(item.riskTier))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(isCritical ? p.accentSubtle : Color.clear)
                    .overlay(Capsule().stroke(riskColor(item.riskTier), lineWidth: 1))
            }

            Text(item.humanizedSummary)
                .font(NothingType.body(13, weight: .medium))
                .foregroundStyle(p.textDisplay)

            Text(item.rawCommand)
                .font(NothingType.label(10))
                .foregroundStyle(p.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(p.surfaceRaised))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))

            if isGestureLive {
                Text("[\(store.controlStyle.shortControlBadge)]")
                    .font(NothingType.label(9))
                    .foregroundStyle(p.success)
            } else if !item.riskTier.allowsPinchApproval {
                Text("[SCREEN REVIEW REQUIRED — EARBUD GESTURE BLOCKED]")
                    .font(NothingType.label(9))
                    .foregroundStyle(p.warning)
            }

            TextField("Optional steering instruction...", text: Binding(
                get: { steerDrafts[item.id] ?? "" },
                set: { steerDrafts[item.id] = $0 }
            ))
            .textFieldStyle(.plain)
            .font(NothingType.body(12))
            .foregroundStyle(p.textPrimary)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(p.black))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderVisible, lineWidth: 1))

            HStack(spacing: 8) {
                actionPill("DENY", filled: false, isDanger: true) {
                    let note = steerDrafts.removeValue(forKey: item.id)
                    store.deny(item.id, steer: note?.isEmpty == true ? nil : note)
                }
                if item.riskTier == .safe || item.riskTier == .standard {
                    actionPill("ALWAYS", filled: false) {
                        steerDrafts.removeValue(forKey: item.id)
                        store.alwaysAllow(item.id)
                    }
                }
                actionPill(isCritical ? "CONFIRM CRITICAL" : "APPROVE", filled: true) {
                    let note = steerDrafts.removeValue(forKey: item.id)
                    if isCritical {
                        store.approveWithCriticalGate(item, by: "mac")
                    } else {
                        store.approve(item.id, steer: note?.isEmpty == true ? nil : note, by: "mac")
                    }
                }
            }

            HStack(spacing: 12) {
                Button("FOCUS \((item.terminalApp ?? "TERMINAL").uppercased())") {
                    store.focusApprovalSession(item)
                }
                .font(NothingType.label(9, weight: .bold))
                .foregroundStyle(p.interactive)
                .buttonStyle(.plain)

                Button(copiedCommandID == item.id ? "[COPIED]" : "COPY COMMAND") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.rawCommand, forType: .string)
                    copiedCommandID = item.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                        if copiedCommandID == item.id { copiedCommandID = nil }
                    }
                }
                .font(NothingType.label(9, weight: .bold))
                .foregroundStyle(p.textSecondary)
                .buttonStyle(.plain)

                if !item.repoPath.isEmpty {
                    Button("OPEN REPO") {
                        RepoOpener.openInFinder(SessionWindowFocuser.cleanRepoPath(item.repoPath))
                    }
                    .font(NothingType.label(9, weight: .bold))
                    .foregroundStyle(p.textSecondary)
                    .buttonStyle(.plain)
                }

                Spacer()
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(isCritical ? p.accent : p.borderVisible, lineWidth: 1))
    }

    // MARK: - Tab 2: BUDS (Nothing / CMF Hardware + Phone QR)

    private var budsTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.deviceState.deviceName?.uppercased() ?? "SCANNING NOTHING / CMF")
                        .font(NothingType.label(10))
                        .tracking(1.0)
                        .foregroundStyle(p.textSecondary)
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(store.deviceState.battery.lowestPrimaryLevel.map { "\($0)" } ?? "--")
                            .font(NothingType.display(44))
                            .foregroundStyle(p.textDisplay)
                        Text("%")
                            .font(NothingType.label(12))
                            .foregroundStyle(p.textSecondary)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 5) {
                    metaRow("INPUT", store.controlStyle.rawValue.uppercased())
                    metaRow("FIRMWARE", store.deviceState.firmwareVersion ?? "--")
                    Button("RECONNECT") { store.reconnect() }
                        .font(NothingType.label(9, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(p.interactive)
                        .buttonStyle(.plain)
                }
            }
            .padding(.bottom, 10)
            .overlay(alignment: .bottom) { Rectangle().fill(p.border).frame(height: 1) }

            if case .contention = store.deviceState.connection {
                HStack {
                    Text("[YIELDED TO NOTHING X / ARIA — AUTO-RETRYING]")
                        .font(NothingType.label(9, weight: .bold))
                        .foregroundStyle(p.warning)
                    Spacer()
                    Button("RECONNECT NOW") { store.reconnect() }
                        .font(NothingType.label(8, weight: .bold))
                        .foregroundStyle(p.interactive)
                        .buttonStyle(.plain)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.warning.opacity(0.5), lineWidth: 1))
            } else if store.deviceState.isConnected {
                HStack {
                    Text("COEXISTENCE")
                        .font(NothingType.label(8, weight: .bold))
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    Button("YIELD TO NOTHING X / ARIA") { store.yieldBudsForCoexistence() }
                        .font(NothingType.label(8, weight: .bold))
                        .foregroundStyle(p.textSecondary)
                        .buttonStyle(.plain)
                }
            }

            if !store.deviceState.isConnected {
                if let bt = store.standardBTHeadphones {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("BLUETOOTH AUDIO · \(bt.name.uppercased())")
                                .font(NothingType.label(9, weight: .bold))
                                .foregroundStyle(p.success)
                            Spacer()
                            if let pct = bt.batteryPercent ?? bt.leftBatteryPercent {
                                Text("\(pct)%")
                                    .font(NothingType.label(9, weight: .bold))
                                    .foregroundStyle(p.textDisplay)
                            }
                        }
                        Text("Voice commands, spatial earcons, and desk presence are active on these headphones.")
                            .font(NothingType.body(11))
                            .foregroundStyle(p.textSecondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.success.opacity(0.45), lineWidth: 1))
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Connect your Nothing / CMF buds or any Bluetooth headphones.")
                            .font(NothingType.body(12))
                            .foregroundStyle(p.textSecondary)
                        actionPill("OPEN BLUETOOTH SETTINGS", filled: false) {
                            store.openBluetoothSettings()
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
                }
            }

            VStack(alignment: .leading, spacing: 14) {
                if store.deviceState.isConnected {
                    HStack(spacing: 10) {
                        segmentedBattery("LEFT", store.deviceState.battery.left)
                        segmentedBattery("RIGHT", store.deviceState.battery.right)
                        segmentedBattery("CASE", store.deviceState.battery.caseUnit)
                    }
                }

                if store.deviceState.capabilities == nil || store.deviceState.capabilities?.supportsANC == true || store.deviceState.capabilities?.supportsTransparency == true {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("NOISE CONTROL")
                                .font(NothingType.label(10))
                                .tracking(1.0)
                                .foregroundStyle(p.textSecondary)
                            Spacer()
                            if store.deviceState.noiseControl?.mode == .anc {
                                Button("TEST SHOULDER TAP") { store.triggerANCTap() }
                                    .font(NothingType.label(9, weight: .bold))
                                    .foregroundStyle(p.accent)
                                    .buttonStyle(.plain)
                            }
                        }

                        HStack(spacing: 6) {
                            modeSegment("ANC", active: store.deviceState.noiseControl?.mode == .anc) {
                                store.setNoiseMode(.anc, strength: store.deviceState.noiseControl?.strength ?? .high)
                            }
                            modeSegment("TRANSPARENCY", active: store.deviceState.noiseControl?.mode == .transparency) {
                                store.setNoiseMode(.transparency)
                            }
                            modeSegment("OFF", active: store.deviceState.noiseControl?.mode == .off) {
                                store.setNoiseMode(.off)
                            }
                        }
                    }
                }

                if let caps = store.deviceState.capabilities, caps.bassSteps > 0 {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(caps.brand == .cmf ? "ULTRA BASS" : "BASS ENHANCE")
                                .font(NothingType.label(10))
                                .tracking(1.0)
                                .foregroundStyle(p.textSecondary)
                            Spacer()
                            let isOn = store.deviceState.bass?.isEnabled ?? false
                            Text(isOn ? "LVL \(store.deviceState.bass?.level ?? 1)" : "OFF")
                                .font(NothingType.label(10))
                                .foregroundStyle(p.textPrimary)
                        }
                        HStack(spacing: 6) {
                            modeSegment("OFF", active: store.deviceState.bass?.isEnabled == false) {
                                store.setBass(enabled: false, level: 1)
                            }
                            let maxLevel = caps.bassSteps == 3 ? 2 : 5
                            ForEach(1...maxLevel, id: \.self) { lvl in
                                modeSegment("\(lvl)", active: store.deviceState.bass?.isEnabled == true && store.deviceState.bass?.level == lvl) {
                                    store.setBass(enabled: true, level: lvl)
                                }
                            }
                        }
                    }
                }

                if let caps = store.deviceState.capabilities {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(caps.brand == .cmf ? "DIRAC / EQ PRESETS" : "EQUALIZER")
                            .font(NothingType.label(10))
                            .tracking(1.0)
                            .foregroundStyle(p.textSecondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 6)], spacing: 6) {
                            ForEach(caps.eq.presets) { preset in
                                modeSegment(preset.label.uppercased(), active: store.deviceState.eqPresetID == preset.id) {
                                    store.setEQPreset(id: preset.id)
                                }
                            }
                        }
                    }
                }

                HStack(spacing: 6) {
                    modeSegment("LOW LATENCY", active: store.deviceState.lowLatencyEnabled == true) {
                        store.setLowLatency(!(store.deviceState.lowLatencyEnabled ?? false))
                    }
                    if store.deviceState.capabilities == nil || store.deviceState.capabilities?.supportsInEarDetection == true {
                        modeSegment("IN-EAR", active: store.deviceState.inEarDetectionEnabled == true) {
                            store.setInEarDetection(!(store.deviceState.inEarDetectionEnabled ?? false))
                        }
                    }
                }

                HStack(spacing: 6) {
                    modeSegment(store.isRingingLeft ? "STOP L" : "RING L", active: store.isRingingLeft) {
                        store.ring(side: .left, on: !store.isRingingLeft)
                    }
                    modeSegment(store.isRingingRight ? "STOP R" : "RING R", active: store.isRingingRight) {
                        store.ring(side: .right, on: !store.isRingingRight)
                    }
                    let bothRinging = store.isRingingLeft && store.isRingingRight
                    modeSegment(bothRinging ? "STOP BOTH" : "RING BOTH", active: bothRinging) {
                        store.ring(side: .both, on: !bothRinging)
                    }
                }

                if store.pendingRingConfirmation != nil {
                    HStack(spacing: 8) {
                        Text("Take your buds out first. Ringing is loud.")
                            .font(NothingType.body(11))
                            .foregroundStyle(p.accent)
                        Spacer()
                        Button("CANCEL") { store.cancelPendingRing() }
                            .font(NothingType.label(9, weight: .bold))
                            .foregroundStyle(p.textSecondary)
                            .buttonStyle(.plain)
                        Button("RING ANYWAY") { store.confirmPendingRing() }
                            .font(NothingType.label(9, weight: .bold))
                            .foregroundStyle(p.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .overlay(Capsule().stroke(p.accent, lineWidth: 1))
                            .buttonStyle(.plain)
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.accent, lineWidth: 1))
                }
            }
            .opacity(store.deviceState.isConnected ? 1.0 : 0.42)
            .disabled(!store.deviceState.isConnected)

            BudsNativeSectionsView(store: store, p: p)
        }
    }

    // MARK: - Tab 3: VOICE (Models, Earcons, STT & Meeting Awareness)

    private var voiceTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Group 1: Instant Voice Steer (⌥⇧V)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("VOICE STEER")
                        .font(NothingType.label(9, weight: .bold))
                        .tracking(1.0)
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    Button {
                        store.toggleVoiceListening()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: store.isListeningVoice ? "waveform" : "mic")
                                .font(.system(size: 11, weight: .semibold))
                            Text(store.isListeningVoice ? "STOP" : "LISTEN (⌥⇧V)")
                                .font(NothingType.label(9, weight: .bold))
                                .tracking(0.8)
                        }
                        .foregroundStyle(store.isListeningVoice ? Color.white : p.black)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(store.isListeningVoice ? p.accent : p.textDisplay))
                    }
                    .buttonStyle(.plain)
                }

                if store.isListeningVoice || !store.liveTranscript.isEmpty {
                    Text(store.liveTranscript.isEmpty ? "[LISTENING…]" : "\(store.liveTranscript)")
                        .font(NothingType.body(11))
                        .foregroundStyle(store.isListeningVoice ? p.accent : p.textPrimary)
                        .lineLimit(2)
                }

                HStack(spacing: 6) {
                    TextField("Say or type: 'status', 'approve all safe', 'tell Claude…'", text: $voiceCommandInput)
                        .textFieldStyle(.plain)
                        .font(NothingType.body(12))
                        .foregroundStyle(p.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderVisible, lineWidth: 1))
                    Button {
                        store.handleVoiceTranscript(voiceCommandInput)
                        voiceCommandInput = ""
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(p.black)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(p.textDisplay))
                    }
                    .buttonStyle(.plain)
                    .help("Send instruction")
                }
            }

            Rectangle().fill(p.border).frame(height: 1)

            // Group 2: Audio Mode & Essential Switches (Unified Nothing Red #D71921)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("ALERTS & AUDIO")
                        .font(NothingType.label(9, weight: .bold))
                        .tracking(1.0)
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    Button {
                        store.testLocalTTS()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "speaker.wave.2")
                                .font(.system(size: 10))
                            Text("TEST")
                                .font(NothingType.label(8, weight: .bold))
                        }
                        .foregroundStyle(p.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("Play a quick voice test")
                }

                HStack(spacing: 6) {
                    ForEach(EarbudAudioMode.allCases) { mode in
                        modeSegment(mode.rawValue, active: store.audioMode == mode) {
                            store.audioMode = mode
                        }
                    }
                }

                settingRow("ONLY IN EARBUDS", detail: "Stay quiet when buds are in the case", isOn: $store.onlySpeakInEarbuds)
                settingRow(
                    "MEETING AWARE",
                    detail: "Auto-quiet spoken alerts during calendar meetings",
                    isOn: Binding(
                        get: { store.meetingConfig.enabled },
                        set: { store.setMeetingAware($0) }
                    )
                )
            }

            // Group 3: Earbud Gestures + Full Audio Settings Link
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("EARBUD GESTURES")
                        .font(NothingType.label(9, weight: .bold))
                        .tracking(1.0)
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    Button {
                        if let openWindow = store.onOpenSettingsWindowRequested {
                            openWindow()
                        } else {
                            store.activeScreen = .settings
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "gearshape")
                                .font(.system(size: 11))
                            Text("ALL AUDIO SETTINGS")
                                .font(NothingType.label(8, weight: .bold))
                                .tracking(0.6)
                        }
                        .foregroundStyle(p.textSecondary)
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 6) {
                    gestureMapPill("NEXT", mapped: store.gestureMapping.nextTrack) {
                        store.cycleMapping(for: .nextTrack)
                    }
                    gestureMapPill("PREV", mapped: store.gestureMapping.previousTrack) {
                        store.cycleMapping(for: .previousTrack)
                    }
                    gestureMapPill("PLAY", mapped: store.gestureMapping.playPause) {
                        store.cycleMapping(for: .playPause)
                    }
                }
            }
        }
    }

    // MARK: - Shared Components

    // MARK: - Standalone Pairing Screen

    private var pairingTopBar: some View {
        HStack(spacing: 0) {
            Spacer().frame(maxWidth: .infinity, alignment: .leading)

            if geometry.hasHardwareNotch {
                Spacer().frame(width: geometry.cutoutWidth)
            }

            HStack(spacing: 10) {
                iconButton(
                    systemName: "qrcode",
                    tint: p.textDisplay,
                    help: "Close pairing view"
                ) {
                    confirmingNewCode = false
                    store.closePairingView()
                }

                iconButton(
                    systemName: "xmark",
                    tint: p.textSecondary,
                    help: "Close pairing view (Esc)"
                ) {
                    confirmingNewCode = false
                    store.closePairingView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 22)
    }

    private var standalonePairingView: some View {
        let statusLine = copiedPhoneLink
            ? "[LINK COPIED]"
            : (store.pairingStatusOverride ?? "[WAITING FOR PHONE]")
        let isConnectedStatus = store.pairingStatusOverride?.contains("CONNECTED") == true

        return HStack(alignment: .center, spacing: 24) {
            // Left: 184x184 QR (or bordered edge-state square)
            pairingVisualBox

            // Right: Exact copy & controls (max width 260pt)
            VStack(alignment: .leading, spacing: 12) {
                Text("PAIR YOUR PHONE")
                    .font(NothingType.label(11, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(p.textDisplay)

                VStack(alignment: .leading, spacing: 10) {
                    pairingStepRow("1", "Point your phone's camera at this code.")
                    pairingStepRow("2", "Android: tap Get the app, then Install.\niPhone: tap Share, then Add to Home Screen.")
                    pairingStepRow("3", "Keep your phone on the same Wi-Fi as this Mac.")
                }

                Text(statusLine)
                    .font(NothingType.label(9))
                    .tracking(0.6)
                    .foregroundStyle(isConnectedStatus ? p.success : p.textSecondary)

                if store.pairingSecondsRemaining > 0, store.activePairingURL != nil {
                    let mins = store.pairingSecondsRemaining / 60
                    let secs = store.pairingSecondsRemaining % 60
                    Text(String(format: "Expires in %d:%02d · one-time code", mins, secs))
                        .font(NothingType.label(9, weight: .bold))
                        .foregroundStyle(store.pairingSecondsRemaining <= 20 ? p.accent : p.textSecondary)
                } else if store.isBridgeRunning && store.lanIPv4 != nil {
                    Text("Code expired. Generate a new one to pair.")
                        .font(NothingType.label(9, weight: .bold))
                        .foregroundStyle(p.accent)
                }

                HStack(spacing: 8) {
                    if let pairURL = store.activePairingURL {
                        Button(copiedPhoneLink ? "COPIED" : "COPY LINK") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(pairURL, forType: .string)
                            copiedPhoneLink = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                                copiedPhoneLink = false
                            }
                        }
                        .font(NothingType.label(9, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(p.textDisplay)
                        .buttonStyle(.plain)

                        Text("·")
                            .font(NothingType.label(9))
                            .foregroundStyle(p.textDisabled)
                    }

                    Button("NEW CODE") {
                        store.regenerateOneTimePairingCode()
                    }
                    .font(NothingType.label(9, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(p.textSecondary)
                    .buttonStyle(.plain)
                }

                if let ip = store.lanIPv4 {
                    Text("Mac address: \(ip):\(store.pairing.port)")
                        .font(NothingType.label(9))
                        .foregroundStyle(p.textDisabled)
                }
            }
            .frame(maxWidth: 260, alignment: .leading)
        }
        .padding(.horizontal, 22)
    }

    private func pairingClaimBanner(_ claim: PendingPairingClaim) -> some View {
        let suggested = DeviceApprovalCeiling.suggested(platform: claim.platform)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(suggested.allowPromptText(deviceName: claim.deviceName))
                    .font(NothingType.body(12))
                    .fontWeight(.semibold)
                    .foregroundStyle(p.textDisplay)
                    .lineLimit(2)
                Text("On-screen approval only · expires in 60s")
                    .font(NothingType.label(9))
                    .foregroundStyle(p.textSecondary)
            }
            Spacer()
            Button("Deny") {
                store.resolvePairingClaim(allow: false)
            }
            .font(NothingType.label(10, weight: .bold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().stroke(p.borderVisible, lineWidth: 1))
            .foregroundStyle(p.textPrimary)
            .buttonStyle(.plain)

            if suggested == .full {
                Button("Safe only") {
                    store.resolvePairingClaim(allow: true, ceilingOverride: .safe)
                }
                .font(NothingType.label(10, weight: .bold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().stroke(p.borderVisible, lineWidth: 1))
                .foregroundStyle(p.textPrimary)
                .buttonStyle(.plain)
            }

            Button("Allow") {
                store.resolvePairingClaim(allow: true, ceilingOverride: suggested)
            }
            .font(NothingType.label(10, weight: .bold))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(p.textDisplay))
            .foregroundStyle(store.isDarkMode ? Color.black : Color.white)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(p.surface)
        .overlay(Rectangle().fill(p.accent).frame(height: 1), alignment: .bottom)
    }

    private func macAwarenessCard(_ ev: AwareEvent, compact: Bool) -> some View {
        let hideDetail = (aware.isCameraOn && aware.config.cameraQuiet) || store.presentationModeEnabled
        let dotColor: Color = ev.priority == .urgent ? p.accent : (ev.priority == .heads ? p.warning : p.success)
        let metaText = ev.isTest ? "TEST" : "MAC"

        return Group {
            if compact {
                HStack(spacing: 8) {
                    Circle().fill(dotColor).frame(width: 6, height: 6)
                    Text(ev.line)
                        .font(NothingType.body(12, weight: .semibold))
                        .foregroundStyle(p.textDisplay)
                        .lineLimit(1)
                    Spacer()
                    Button("×") { aware.dismissEvent(id: ev.id) }
                        .font(NothingType.body(14))
                        .foregroundStyle(p.textSecondary)
                        .frame(width: 24, height: 24)
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 8).fill(p.surface).overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderVisible, lineWidth: 1)))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Circle().fill(dotColor).frame(width: 7, height: 7)
                        Text(ev.line)
                            .font(NothingType.body(13, weight: .semibold))
                            .foregroundStyle(p.textDisplay)
                            .monospacedDigit()
                            .lineLimit(2)
                        Spacer()
                        Text(metaText)
                            .font(NothingType.label(11, weight: .medium))
                            .foregroundStyle(p.textSecondary)
                        Button("×") { aware.dismissEvent(id: ev.id) }
                            .font(NothingType.body(16))
                            .foregroundStyle(p.textSecondary)
                            .frame(width: 24, height: 24)
                            .buttonStyle(.plain)
                    }
                    if !hideDetail, let detail = ev.detail, !detail.isEmpty {
                        Text(detail)
                            .font(NothingType.body(12))
                            .foregroundStyle(p.textPrimary)
                            .monospacedDigit()
                            .padding(.leading, 15)
                    }
                    if let merged = aware.mergedSecondaryLine, !merged.isEmpty, !hideDetail {
                        Text(merged)
                            .font(NothingType.body(11))
                            .foregroundStyle(p.textSecondary)
                            .padding(.leading, 15)
                    }
                    if ev.primaryAction != nil || ev.secondaryAction != nil {
                        HStack(spacing: 10) {
                            if let primary = ev.primaryAction {
                                Button(primary.title) { aware.performAction(primary, eventID: ev.id) }
                                    .font(NothingType.body(12, weight: .medium))
                                    .padding(.horizontal, 12)
                                    .frame(height: 24)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0x333333)))
                                    .foregroundStyle(Color.white)
                                    .buttonStyle(.plain)
                            }
                            if let secondary = ev.secondaryAction {
                                Button(secondary.title) { aware.performAction(secondary, eventID: ev.id) }
                                    .font(NothingType.body(12))
                                    .frame(height: 24)
                                    .foregroundStyle(p.textSecondary)
                                    .buttonStyle(.plain)
                            }
                        }
                        .padding(.leading, 15)
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(p.surface).overlay(RoundedRectangle(cornerRadius: 12).stroke(p.borderVisible, lineWidth: 1)))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Mac alert. \(ev.line). \(hideDetail ? "" : (ev.detail ?? ""))")
            }
        }
    }

    private var usageOverviewBlock: some View {
        let lines = usage.aggregate.formattedLines()
        return Group {
            if !lines.isEmpty || usage.activeWarningBanner != nil {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("USAGE")
                            .font(NothingType.label(9, weight: .bold))
                            .tracking(1.1)
                            .foregroundStyle(p.textDisabled)
                        Spacer()
                        if let c = usage.aggregate.claude, let ctx = c.contextUsedPercentage {
                            let isWarn = ctx >= 85.0
                            Text(isWarn ? "ctx \(Int(ctx.rounded()))% · will auto-compact soon" : "ctx \(Int(ctx.rounded()))%")
                                .font(NothingType.label(9, weight: .bold))
                                .foregroundStyle(isWarn ? Color.orange : p.textSecondary)
                        }
                    }
                    if let banner = usage.activeWarningBanner {
                        HStack(spacing: 6) {
                            Text(banner.message)
                                .font(NothingType.body(11))
                                .foregroundStyle(banner.kind == .limited100 || banner.kind == .threshold95 ? p.accent : p.textPrimary)
                            if banner.switchToCodexHint {
                                Text("· Switch to Codex")
                                    .font(NothingType.label(9, weight: .bold))
                                    .foregroundStyle(p.success)
                            }
                        }
                    }
                    ForEach(lines, id: \.self) { line in
                        let isStale = line.contains("as of ")
                        let isUnavailable = line.contains("unavailable")
                        Text(line)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(isStale || isUnavailable ? p.textSecondary : p.textPrimary)
                            .lineLimit(1)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(p.surface).overlay(RoundedRectangle(cornerRadius: 10).stroke(p.border, lineWidth: 1)))
            }
        }
    }

    private func dirtyRepoBanner(repoPath: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("YOUR PROJECT HAS UNSAVED CHANGES")
                .font(NothingType.label(9, weight: .bold))
                .foregroundStyle(p.accent)
            Text("Start anyway in \(URL(fileURLWithPath: repoPath).lastPathComponent)? (Screen confirmation only)")
                .font(NothingType.body(12))
                .foregroundStyle(p.textPrimary)
            HStack(spacing: 8) {
                Button("Cancel") { afterMeeting.dirtyRepoWarning = nil }
                    .font(NothingType.label(10, weight: .bold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().stroke(p.borderVisible, lineWidth: 1))
                    .foregroundStyle(p.textPrimary).buttonStyle(.plain)
                Button("Start anyway") { afterMeeting.startSelectedTasks(repoPathOverride: repoPath, forceIfDirty: true) }
                    .font(NothingType.label(10, weight: .bold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(p.accent))
                    .foregroundStyle(Color.white).buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(p.surface).overlay(RoundedRectangle(cornerRadius: 10).stroke(p.accent, lineWidth: 1)))
    }

    private func meetingTaskCard(_ batch: MeetingTaskBatch) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("AFTER THE MEETING · \(batch.meeting.title.uppercased())")
                    .font(NothingType.label(9, weight: .bold))
                    .foregroundStyle(p.accent)
                Spacer()
                Text("\(batch.tasks.filter(\.selected).count)/\(batch.tasks.count)")
                    .font(NothingType.label(9, weight: .bold))
                    .foregroundStyle(p.textSecondary)
            }
            ForEach(Array(batch.tasks.enumerated()), id: \.element.id) { idx, item in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .top, spacing: 8) {
                        Button {
                            afterMeeting.activeBatch?.tasks[idx].selected.toggle()
                        } label: {
                            Image(systemName: item.selected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 13))
                                .foregroundStyle(item.selected ? p.accent : p.textSecondary)
                        }
                        .buttonStyle(.plain)
                        Text(item.text)
                            .font(NothingType.body(12))
                            .foregroundStyle(p.textPrimary)
                            .onTapGesture {
                                expandedMeetingQuoteID = (expandedMeetingQuoteID == item.id) ? nil : item.id
                            }
                    }
                    if expandedMeetingQuoteID == item.id, !item.quote.isEmpty {
                        Text("“\(item.quote)”")
                            .font(NothingType.body(11))
                            .foregroundStyle(p.textSecondary)
                            .padding(.leading, 21)
                    }
                }
            }
            HStack(spacing: 8) {
                Button("Not now") { afterMeeting.dismissActiveBatch() }
                    .font(NothingType.label(10, weight: .bold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().stroke(p.borderVisible, lineWidth: 1))
                    .foregroundStyle(p.textPrimary).buttonStyle(.plain)
                Button("Start in Claude Code") { afterMeeting.startSelectedTasks() }
                    .font(NothingType.label(10, weight: .bold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(p.accent))
                    .foregroundStyle(Color.white).buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(p.surface).overlay(RoundedRectangle(cornerRadius: 10).stroke(p.borderVisible, lineWidth: 1)))
    }

    @ViewBuilder
    private var pairingVisualBox: some View {
        if !store.isBridgeRunning {
            VStack(spacing: 8) {
                Text("[CAN'T START]")
                    .font(NothingType.label(10, weight: .bold))
                    .foregroundStyle(p.accent)
                Text(store.bridgeErrorMessage ?? store.statusMessage)
                    .font(NothingType.body(11))
                    .foregroundStyle(p.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(16)
            .frame(width: 184, height: 184)
            .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderVisible, lineWidth: 1))
        } else if store.lanIPv4 == nil {
            VStack(spacing: 8) {
                Text("[NO WI-FI]")
                    .font(NothingType.label(10, weight: .bold))
                    .foregroundStyle(p.accent)
                Text("Connect this Mac to Wi-Fi to pair a phone.")
                    .font(NothingType.body(11))
                    .foregroundStyle(p.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(16)
            .frame(width: 184, height: 184)
            .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderVisible, lineWidth: 1))
        } else if let pairURL = store.activePairingURL, let qr = generateQRCode(from: pairURL) {
            Image(nsImage: qr)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .frame(width: 160, height: 160)
                .padding(12)
                .frame(width: 184, height: 184)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        } else {
            VStack(spacing: 10) {
                Text("[CODE EXPIRED]")
                    .font(NothingType.label(10, weight: .bold))
                    .foregroundStyle(p.accent)
                Button("NEW CODE") {
                    store.regenerateOneTimePairingCode()
                }
                .font(NothingType.label(10, weight: .bold))
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Capsule().fill(p.textDisplay))
                .foregroundStyle(store.isDarkMode ? Color.black : Color.white)
                .buttonStyle(.plain)
            }
            .padding(16)
            .frame(width: 184, height: 184)
            .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderVisible, lineWidth: 1))
        }
    }

    private func pairingStepRow(_ number: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(number)
                .font(NothingType.label(10, weight: .bold))
                .foregroundStyle(p.textSecondary)
                .frame(width: 12, alignment: .leading)
            Text(text)
                .font(NothingType.body(12))
                .foregroundStyle(p.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func iconButton(systemName: String, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private var ancShortCode: String {
        switch store.deviceState.noiseControl?.mode {
        case .anc: return "ANC"
        case .transparency: return "TRN"
        case .off: return "OFF"
        case nil: return "—"
        }
    }

    private func metaRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(NothingType.label(9))
                .tracking(0.6)
                .foregroundStyle(p.textSecondary)
            Text(value)
                .font(NothingType.label(10, weight: .bold))
                .foregroundStyle(p.textPrimary)
                .lineLimit(1)
        }
    }

    private func segmentedBattery(_ label: String, _ part: BatteryPart?) -> some View {
        let level = part?.level ?? 0
        let segments = part == nil ? 0 : Int((Double(level) / 10.0).rounded())
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label)
                    .font(NothingType.label(9))
                    .foregroundStyle(p.textSecondary)
                Spacer()
                Text(part.map { "\($0.level)%" } ?? "--")
                    .font(NothingType.label(10, weight: .bold))
                    .foregroundStyle(level > 0 && level <= 15 ? p.accent : p.textDisplay)
            }
            SegmentedBar(
                filledSegments: segments,
                totalSegments: 10,
                activeColor: (level > 0 && level <= 15) ? p.accent : p.textDisplay,
                emptyColor: p.borderVisible
            )
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
    }

    private func gestureMapPill(_ signal: String, mapped: GestureMappedAction, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(signal)
                    .font(NothingType.label(8))
                    .foregroundStyle(p.textSecondary)
                Text(mapped.rawValue)
                    .font(NothingType.label(9, weight: .bold))
                    .foregroundStyle(mapped == .ignore ? p.textDisabled : (mapped == .deny ? p.accent : p.textDisplay))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(p.surfaceRaised))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderVisible, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func modeSegment(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Circle()
                    .fill(active ? p.accent : p.textDisabled.opacity(0.4))
                    .frame(width: 5, height: 5)
                Text(title)
                    .font(NothingType.label(9, weight: active ? .bold : .regular))
                    .tracking(0.6)
                    .lineLimit(1)
                    .foregroundStyle(active ? p.textDisplay : p.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(active ? p.surfaceRaised : p.black))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(active ? p.textDisplay : p.border, lineWidth: active ? 1.2 : 1))
        }
        .buttonStyle(.plain)
    }

    private func actionPill(_ title: String, filled: Bool, isDanger: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(NothingType.label(9, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(filled ? p.black : (isDanger ? p.accent : p.textPrimary))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Capsule().fill(filled ? p.textDisplay : Color.clear))
                .overlay(Capsule().stroke(isDanger ? p.accent : (filled ? p.textDisplay : p.borderVisible), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func settingRow(_ title: String, detail: String, isOn: Binding<Bool>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(NothingType.label(10, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(p.textPrimary)
                Text(detail)
                    .font(NothingType.label(9))
                    .foregroundStyle(p.textSecondary)
            }
            Spacer()
            nothingSwitch(isOn: isOn)
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(p.border).frame(height: 1) }
    }

    /// Mechanical Nothing-OS switch with unmistakable ON (Red + white knob right) vs OFF (Dark + gray knob left) states.
    private func nothingSwitch(isOn: Binding<Bool>) -> some View {
        let on = isOn.wrappedValue
        return Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 6) {
                Text(on ? "ON" : "OFF")
                    .font(NothingType.label(8, weight: .bold))
                    .foregroundStyle(on ? p.textDisplay : p.textDisabled)
                    .frame(width: 22, alignment: .trailing)

                ZStack(alignment: on ? .trailing : .leading) {
                    Capsule()
                        .fill(on ? p.accent : p.surfaceRaised)
                        .frame(width: 34, height: 18)
                        .overlay(Capsule().stroke(on ? p.accent : p.borderVisible, lineWidth: 1))

                    Circle()
                        .fill(on ? Color.white : p.textSecondary)
                        .frame(width: 12, height: 12)
                        .padding(.horizontal, 3)
                }
                .animation(.easeOut(duration: 0.14), value: on)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func riskColor(_ tier: RiskTier) -> Color {
        switch tier {
        case .safe: return p.success
        case .standard: return p.textPrimary
        case .elevated: return p.warning
        case .critical: return p.accent
        }
    }

    private func pendingQuestionCard(_ q: PendingQuestion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("QUESTION // \(q.agentName.uppercased())")
                    .font(NothingType.label(9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(q.isRisky ? p.accent : p.textSecondary)
                Spacer()
                if q.isRisky {
                    Text("SCREEN ONLY")
                        .font(NothingType.label(8, weight: .bold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(p.accent))
                }
            }
            Text(q.question)
                .font(NothingType.body(12, weight: .medium))
                .foregroundStyle(p.textDisplay)
                .fixedSize(horizontal: false, vertical: true)
            if q.isRisky {
                Text("Answer on screen — this sounds risky.")
                    .font(NothingType.label(9))
                    .foregroundStyle(p.accent)
            }
            HStack(spacing: 8) {
                ForEach(q.options, id: \.self) { opt in
                    actionPill(opt.uppercased(), filled: false) {
                        store.answerQuestion(q, choice: opt, by: "mac")
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(q.isRisky ? p.accent : p.borderVisible, lineWidth: 1))
    }

    private func todaySessionRow(_ row: DailySessionSummary) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("\(row.agentName) · \(row.repoName)")
                    .font(NothingType.body(11, weight: .medium))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(1)
                Spacer()
                Text(DurationFormatter.formatCompact(row.durationSeconds))
                    .font(NothingType.label(9))
                    .foregroundStyle(p.textSecondary)
            }
            HStack(spacing: 8) {
                Text("APPROVED \(row.approvedCount) · DENIED \(row.deniedCount)")
                    .font(NothingType.label(9))
                    .foregroundStyle(p.textSecondary)
                if row.waitedSeconds >= 1 {
                    Text("WAITED ON YOU \(DurationFormatter.formatCompact(row.waitedSeconds))")
                        .font(NothingType.label(9))
                        .foregroundStyle(p.textDisabled)
                }
            }
        }
        .padding(.vertical, 5)
        .overlay(alignment: .bottom) { Rectangle().fill(p.border).frame(height: 1) }
    }

    private func healthCheckRow(_ check: HealthCheckItem) -> some View {
        let statusColor: Color = check.status == .ok
            ? p.success
            : (check.status == .fix ? p.accent : p.textDisabled)
        return HStack(alignment: .top, spacing: 8) {
            Text(check.status.rawValue)
                .font(NothingType.label(9, weight: .bold))
                .foregroundStyle(statusColor)
                .frame(width: 36, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(check.title)
                    .font(NothingType.body(11, weight: .medium))
                    .foregroundStyle(p.textPrimary)
                Text(check.detail)
                    .font(NothingType.label(9))
                    .foregroundStyle(p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if let label = check.fixLabel, let action = check.fixActionID {
                Button(label) {
                    store.runHealthFix(action)
                }
                .font(NothingType.label(8, weight: .bold))
                .foregroundStyle(p.textDisplay)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
        .overlay(alignment: .bottom) { Rectangle().fill(p.border).frame(height: 1) }
    }

    private func generateQRCode(from string: String) -> NSImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        // Render at crisp 4x Retina scale (160pt * 4 = 640px)
        let targetPixels: CGFloat = 640
        let scale = max(4.0, (targetPixels / max(output.extent.width, 1)).rounded(.up))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: 160, height: 160))
    }
}
