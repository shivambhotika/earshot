import SwiftUI
import CoreImage.CIFilterBuiltins
import NothingProtocol
import AgentBridge
import AudioEngine

/// MacBook Notch Cockpit redesigned strictly with Nothing Design System v3.0:
/// - OLED Dark (#000000) & Printed Paper Light (#F5F5F5)
/// - Three-Layer asymmetric hierarchy (oversized display metric, tight body, ALL CAPS mono labels)
/// - Zero gradients, zero shadows, zero spring/bounce, max 16px radius, red #D71921 ONLY for urgent signals.
public struct NotchCockpitView: View {
    @Bindable var store: PilotStore
    let geometry: NotchGeometry
    let onExpandChanged: (Bool) -> Void

    @State private var steerDrafts: [String: String] = [:]
    @State private var voiceCommandInput: String = ""
    @State private var isRingingLeft = false
    @State private var isRingingRight = false

    private var p: NothingPalette { store.palette }

    public var body: some View {
        ZStack(alignment: .top) {
            if store.isExpanded {
                expandedCockpit
                    .transition(.opacity)
            } else {
                dormantPill
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.easeOut(duration: 0.18), value: store.isExpanded)
    }

    // MARK: - Dormant Notch Pill (Wraps cleanly around left & right wings of the hardware camera notch)

    private var dormantPill: some View {
        let pendingCount = store.agentSnapshot.pendingApprovals.count
        let pillWidth = geometry.hasHardwareNotch ? geometry.cutoutWidth + 164 : 260
        let pillHeight = geometry.hasHardwareNotch ? max(32, geometry.notchHeight) : 34
        return HStack(spacing: 0) {
            // Left wing (strictly left of camera cutout)
            HStack(spacing: 6) {
                Circle()
                    .fill(pendingCount > 0 ? p.accent : p.success)
                    .frame(width: 6, height: 6)
                Text(pendingCount > 0 ? String(format: "%02d REQ", pendingCount) : "PILOT")
                    .font(NothingType.label(10, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(pendingCount > 0 ? p.accent : p.textDisplay)
            }
            .frame(width: geometry.hasHardwareNotch ? 82 : nil, alignment: .leading)

            if geometry.hasHardwareNotch {
                Spacer().frame(width: geometry.cutoutWidth)
            } else {
                Spacer(minLength: 24)
            }

            // Right wing (strictly right of camera cutout)
            HStack(spacing: 6) {
                Text(ancShortCode)
                    .font(NothingType.label(9))
                    .tracking(0.6)
                    .foregroundStyle(p.textSecondary)

                if let level = store.deviceState.battery.lowestPrimaryLevel {
                    Text("\(level)%")
                        .font(NothingType.label(10, weight: .bold))
                        .foregroundStyle(level <= 15 ? p.accent : p.textDisplay)
                } else {
                    Text(store.deviceState.isConnected ? "SYNC" : "IDLE")
                        .font(NothingType.label(9))
                        .foregroundStyle(p.textDisabled)
                }
            }
            .frame(width: geometry.hasHardwareNotch ? 82 : nil, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .frame(width: pillWidth, height: pillHeight)
        .background(
            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: 14,
                bottomTrailingRadius: 14,
                topTrailingRadius: 0
            )
            .fill(p.black)
            .overlay(
                UnevenRoundedRectangle(
                    topLeadingRadius: 0,
                    bottomLeadingRadius: 14,
                    bottomTrailingRadius: 14,
                    topTrailingRadius: 0
                )
                .stroke(pendingCount > 0 ? p.accent : p.borderVisible, lineWidth: 1)
            )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            store.isExpanded = true
            onExpandChanged(true)
        }
    }

    // MARK: - Expanded Cockpit (Clears hardware camera notch completely)

    private var expandedCockpit: some View {
        let topClearance: CGFloat = geometry.hasHardwareNotch ? geometry.notchHeight + 8 : 14
        let totalHeight: CGFloat = 430 + (geometry.hasHardwareNotch ? geometry.notchHeight : 0)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    ForEach(CockpitTab.allCases) { tab in
                        let active = store.selectedTab == tab
                        Button {
                            store.selectedTab = tab
                        } label: {
                            Text(tab.rawValue)
                                .font(NothingType.label(10, weight: active ? .bold : .regular))
                                .tracking(0.8)
                                .foregroundStyle(active ? p.black : p.textSecondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(active ? p.textDisplay : Color.clear))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Capsule().fill(p.surface).overlay(Capsule().stroke(p.border, lineWidth: 1)))

                Spacer()

                Button {
                    store.isDarkMode.toggle()
                } label: {
                    Text(store.isDarkMode ? "LIGHT" : "DARK")
                        .font(NothingType.label(9))
                        .tracking(0.8)
                        .foregroundStyle(p.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                }
                .buttonStyle(.plain)

                Button {
                    store.isExpanded = false
                    onExpandChanged(false)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(p.textSecondary)
                        .frame(width: 24, height: 24)
                        .overlay(Circle().stroke(p.borderVisible, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, topClearance)
            .padding(.bottom, 12)

            Rectangle().fill(p.border).frame(height: 1)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    switch store.selectedTab {
                    case .agents: agentsTab
                    case .nothingX: nothingXTab
                    case .audio: audioAndAFKTab
                    }
                }
                .padding(16)
            }
        }
        .frame(width: 460, height: totalHeight)
        .background(
            ZStack {
                p.black
                DotMatrixBackground(dotColor: p.border)
            }
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: 0,
                    bottomLeadingRadius: 16,
                    bottomTrailingRadius: 16,
                    topTrailingRadius: 0
                )
            )
            .overlay(
                UnevenRoundedRectangle(
                    topLeadingRadius: 0,
                    bottomLeadingRadius: 16,
                    bottomTrailingRadius: 16,
                    topTrailingRadius: 0
                )
                .stroke(p.borderVisible, lineWidth: 1)
            )
        )
    }

    // MARK: - Tab 1: Agents

    private var agentsTab: some View {
        let pending = store.agentSnapshot.pendingApprovals
        return VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("PENDING APPROVALS")
                        .font(NothingType.label(10))
                        .tracking(1.0)
                        .foregroundStyle(p.textSecondary)
                    Text(String(format: "%02d", pending.count))
                        .font(NothingType.display(48))
                        .foregroundStyle(pending.isEmpty ? p.textDisplay : p.accent)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 6) {
                    metaRow("SESSIONS", "\(store.agentSnapshot.sessions.count)")
                    metaRow("PRESENCE", store.presenceState.rawValue)
                    metaRow("STATUS", store.statusMessage)
                }
            }
            .padding(.bottom, 12)
            .overlay(alignment: .bottom) { Rectangle().fill(p.border).frame(height: 1) }

            if pending.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("[NO PENDING APPROVALS — AGENTS CLEAR]")
                        .font(NothingType.label(10))
                        .tracking(0.8)
                        .foregroundStyle(p.textDisabled)

                    HStack(spacing: 8) {
                        actionPill("SIMULATE SAFE", filled: false) { store.simulateApproval(critical: false) }
                        actionPill("SIMULATE CRITICAL", filled: false, isDanger: true) { store.simulateApproval(critical: true) }
                    }
                }
            } else {
                ForEach(pending) { item in
                    approvalCard(item)
                }
            }

            if !store.agentSnapshot.sessions.isEmpty {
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
                            Text(session.status.rawValue.uppercased())
                                .font(NothingType.label(9))
                                .foregroundStyle(session.status == .errored ? p.accent : p.success)
                        }
                        .padding(.vertical, 6)
                        .overlay(alignment: .bottom) { Rectangle().fill(p.border).frame(height: 1) }
                    }
                }
            }
        }
    }

    private func approvalCard(_ item: PendingApproval) -> some View {
        let isCritical = item.riskTier == .critical
        let isPinchLive = store.activePinchApprovalID == item.id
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
                .background(RoundedRectangle(cornerRadius: 6).fill(p.surfaceRaised))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: 1))

            if isPinchLive {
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
            .background(RoundedRectangle(cornerRadius: 6).fill(p.black))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.borderVisible, lineWidth: 1))

            HStack(spacing: 8) {
                actionPill("DENY", filled: false, isDanger: true) {
                    let note = steerDrafts.removeValue(forKey: item.id)
                    store.deny(item.id, steer: note?.isEmpty == true ? nil : note)
                }
                actionPill(isCritical ? "CONFIRM CRITICAL" : "APPROVE", filled: true) {
                    let note = steerDrafts.removeValue(forKey: item.id)
                    store.approve(item.id, steer: note?.isEmpty == true ? nil : note)
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(isCritical ? p.accent : p.borderVisible, lineWidth: 1))
    }

    // MARK: - Tab 2: Nothing X Hardware

    private var nothingXTab: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(store.deviceState.deviceName?.uppercased() ?? "SCANNING HARDWARE")
                        .font(NothingType.label(10))
                        .tracking(1.0)
                        .foregroundStyle(p.textSecondary)
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(store.deviceState.battery.lowestPrimaryLevel.map { "\($0)" } ?? "--")
                            .font(NothingType.display(48))
                            .foregroundStyle(p.textDisplay)
                        Text("%")
                            .font(NothingType.label(12))
                            .foregroundStyle(p.textSecondary)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 6) {
                    metaRow("TRANSPORT", store.useSimulator ? "SIMULATOR" : "RFCOMM")
                    metaRow("FIRMWARE", store.deviceState.firmwareVersion ?? "--")
                    Button("RECONNECT") { store.reconnect() }
                        .font(NothingType.label(9, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(p.interactive)
                        .buttonStyle(.plain)
                }
            }
            .padding(.bottom, 12)
            .overlay(alignment: .bottom) { Rectangle().fill(p.border).frame(height: 1) }

            if case .contention(_, let msg) = store.deviceState.connection {
                Text("[RFCOMM BUSY: \(msg)]")
                    .font(NothingType.label(9))
                    .foregroundStyle(p.warning)
            }

            if store.deviceState.isConnected {
                HStack(spacing: 12) {
                    segmentedBattery("LEFT", store.deviceState.battery.left)
                    segmentedBattery("RIGHT", store.deviceState.battery.right)
                    segmentedBattery("CASE", store.deviceState.battery.caseUnit)
                }

                if let caps = store.deviceState.capabilities, caps.supportsANC || caps.supportsTransparency {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("NOISE CONTROL")
                                .font(NothingType.label(10))
                                .tracking(1.0)
                                .foregroundStyle(p.textSecondary)
                            Spacer()
                            if store.deviceState.noiseControl?.mode == .anc {
                                Button("TEST ANC TAP") { store.triggerANCTap() }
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
                    VStack(alignment: .leading, spacing: 8) {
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
                    VStack(alignment: .leading, spacing: 8) {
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
                    modeSegment("LOW LAT", active: store.deviceState.lowLatencyEnabled == true) {
                        store.setLowLatency(!(store.deviceState.lowLatencyEnabled ?? false))
                    }
                    if store.deviceState.capabilities?.supportsInEarDetection == true {
                        modeSegment("IN-EAR", active: store.deviceState.inEarDetectionEnabled == true) {
                            store.setInEarDetection(!(store.deviceState.inEarDetectionEnabled ?? false))
                        }
                    }
                    modeSegment(isRingingLeft ? "STOP L" : "RING L", active: isRingingLeft) {
                        isRingingLeft.toggle()
                        store.ring(side: .left, on: isRingingLeft)
                    }
                    modeSegment(isRingingRight ? "STOP R" : "RING R", active: isRingingRight) {
                        isRingingRight.toggle()
                        store.ring(side: .right, on: isRingingRight)
                    }
                }
            }

            // Phone Companion QR right at the top of Nothing X (zero scrolling needed)
            phonePairingCard

            VStack(spacing: 10) {
                settingRow("MIC-LOCK (ANTI-HFP)", detail: store.lockedMicName, isOn: $store.micLockEnabled)
                settingRow("CMF BUDS SIMULATOR", detail: "Hardware-free UI preview", isOn: Binding(
                    get: { store.useSimulator },
                    set: { store.toggleSimulator($0) }
                ))
            }
        }
    }

    // MARK: - Tab 3: Audio, Voice & Mobile AFK Pairing

    private var audioAndAFKTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("EARBUD SIGNALING MODE")
                        .font(NothingType.label(10))
                        .tracking(1.0)
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    Text("INPUT: \(store.controlStyle.rawValue.uppercased())")
                        .font(NothingType.label(9))
                        .foregroundStyle(p.textPrimary)
                }
                HStack(spacing: 6) {
                    ForEach(EarbudAudioMode.allCases) { mode in
                        let label = mode == .fullTTS ? store.controlStyle.shortModeTitle : mode.rawValue
                        modeSegment(label, active: store.audioMode == mode) {
                            store.audioMode = mode
                        }
                    }
                }
                Text("[\(store.controlStyle.shortControlBadge)]")
                    .font(NothingType.label(9))
                    .foregroundStyle(p.textDisabled)
            }

            VStack(spacing: 10) {
                settingRow("A1: SPATIAL EARCONS", detail: "L = Done • R = Approval • C = Risk", isOn: $store.spatialEarconsEnabled)
                settingRow("A2: PHYSICAL ANC TAP", detail: "1.5s Transparency pulse on approval", isOn: $store.physicalANCTapEnabled)
                settingRow("FORCE PHONE AFK MODE", detail: "Route alerts to Phone Companion", isOn: $store.forcePhoneMode)
            }

            HStack(spacing: 6) {
                actionPill("EARCON L", filled: false) { store.playTestEarcon(.agentDoneLeft) }
                actionPill("EARCON R", filled: false) { store.playTestEarcon(.approvalRight) }
                actionPill("TEST LOCAL TTS", filled: false) { store.testLocalTTS() }
            }

            // Live On-Device Speech-to-Text + Intent Tester
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("ON-DEVICE VOICE STEERING (STT)")
                        .font(NothingType.label(10))
                        .tracking(1.0)
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    Button(store.isListeningVoice ? "STOP LISTENING" : "LISTEN (⌥⇧V)") {
                        store.toggleVoiceListening()
                    }
                    .font(NothingType.label(9, weight: .bold))
                    .foregroundStyle(store.isListeningVoice ? p.accent : p.interactive)
                    .buttonStyle(.plain)
                }

                if store.isListeningVoice || !store.liveTranscript.isEmpty {
                    Text(store.liveTranscript.isEmpty ? "[LISTENING ON-DEVICE... SPEAK NOW]" : "\"\(store.liveTranscript)\"")
                        .font(NothingType.label(10))
                        .foregroundStyle(store.isListeningVoice ? p.accent : p.textPrimary)
                }

                HStack(spacing: 6) {
                    TextField("Or type intent: 'status', 'approve all safe', 'tell Claude...'", text: $voiceCommandInput)
                        .textFieldStyle(.plain)
                        .font(NothingType.body(12))
                        .foregroundStyle(p.textPrimary)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 6).fill(p.surface))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.borderVisible, lineWidth: 1))
                    Button("RUN") {
                        store.handleVoiceTranscript(voiceCommandInput)
                        voiceCommandInput = ""
                    }
                    .font(NothingType.label(10, weight: .bold))
                    .foregroundStyle(p.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(p.textDisplay))
                    .buttonStyle(.plain)
                }
            }

            // Interactive Local Model Selector (TTS & STT)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("LOCAL MODELS (FREE • OFFLINE)")
                        .font(NothingType.label(9, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    Button("RESCAN") { store.refreshSystemDiscovery() }
                        .font(NothingType.label(9, weight: .bold))
                        .foregroundStyle(p.interactive)
                        .buttonStyle(.plain)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("TTS VOICE MODEL")
                        .font(NothingType.label(8))
                        .foregroundStyle(p.textSecondary)
                    HStack(spacing: 6) {
                        ForEach(store.availableTTSModels, id: \.self) { model in
                            modeSegment(model.uppercased(), active: store.selectedTTSModel == model) {
                                store.selectedTTSModel = model
                                store.statusMessage = "[TTS: \(model)]"
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("STT SPEECH MODEL")
                        .font(NothingType.label(8))
                        .foregroundStyle(p.textSecondary)
                    HStack(spacing: 6) {
                        ForEach(store.availableSTTModels, id: \.self) { model in
                            modeSegment(model.uppercased(), active: store.selectedSTTModel == model) {
                                store.selectedSTTModel = model
                                store.statusMessage = "[STT: \(model)]"
                            }
                        }
                    }
                }

                if !store.discoveredModels.isEmpty {
                    ForEach(store.discoveredModels) { m in
                        Text("✓ [\(m.role)] \(m.name) (\(m.sizeMB) MB)")
                            .font(NothingType.label(9))
                            .foregroundStyle(p.success)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))

            // Universal Multi-Agent Harnesses Detected
            VStack(alignment: .leading, spacing: 6) {
                Text("DETECTED AGENT HARNESSES (MCP + HOOKS)")
                    .font(NothingType.label(9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(p.textSecondary)
                Text(store.installedHarnesses.isEmpty ? "Run tools/pilot-setup.sh" : store.installedHarnesses.joined(separator: " • "))
                    .font(NothingType.label(9))
                    .foregroundStyle(p.textPrimary)
                Text("CLOUD (DEVIN): POST /webhook/devin/\(store.pairing.deviceID)")
                    .font(NothingType.label(9))
                    .foregroundStyle(p.textDisabled)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
        }
    }

    private var phonePairingCard: some View {
        HStack(spacing: 14) {
            if let qr = generateQRCode(from: store.pairing.localCompanionURL) {
                Image(nsImage: qr)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 84, height: 84)
                    .padding(6)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("PHONE COMPANION (QR)")
                    .font(NothingType.label(10, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(p.textDisplay)
                Text("Scan on same Wi-Fi to open Nothing Pilot AFK on iOS or Android. E2EE key embedded.")
                    .font(NothingType.body(11))
                    .foregroundStyle(p.textSecondary)
                Text("ID: \(store.pairing.deviceID) • :\(store.pairing.port)/mobile")
                    .font(NothingType.label(9))
                    .foregroundStyle(p.textDisabled)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(p.borderVisible, lineWidth: 1))
    }

    // MARK: - Components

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

    private func modeSegment(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(NothingType.label(9, weight: active ? .bold : .regular))
                .tracking(0.6)
                .lineLimit(1)
                .foregroundStyle(active ? p.black : p.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 6).fill(active ? p.textDisplay : p.surface))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(active ? p.textDisplay : p.borderVisible, lineWidth: 1))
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
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(p.accent)
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(p.border).frame(height: 1) }
    }

    private func riskColor(_ tier: RiskTier) -> Color {
        switch tier {
        case .safe: return p.success
        case .standard: return p.textPrimary
        case .elevated: return p.warning
        case .critical: return p.accent
        }
    }

    private func generateQRCode(from string: String) -> NSImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: 84, height: 84))
    }
}
