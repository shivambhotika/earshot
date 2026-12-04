import SwiftUI
import NothingProtocol

public struct NotchCockpitView: View {
    @Bindable var store: PilotStore
    let onExpandChanged: (Bool) -> Void

    @State private var isRingingLeft = false
    @State private var isRingingRight = false

    public var body: some View {
        ZStack(alignment: .top) {
            if store.isExpanded {
                expandedCockpit
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            } else {
                dormantPill
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.24, dampingFraction: 0.84), value: store.isExpanded)
    }

    // MARK: - Dormant Notch Pill

    private var dormantPill: some View {
        HStack(spacing: 12) {
            // Left wing: Agent status dot
            HStack(spacing: 6) {
                Circle()
                    .fill(NothingTheme.safeGreen)
                    .frame(width: 7, height: 7)
                Text("PILOT")
                    .font(NothingTheme.mono(10, weight: .bold))
                    .foregroundStyle(NothingTheme.textPrimary)
            }

            Spacer(minLength: 36)

            // Right wing: Earbuds battery + ANC badge
            HStack(spacing: 6) {
                if let nc = store.deviceState.noiseControl {
                    Image(systemName: nc.mode == .anc ? "earbuds" : (nc.mode == .transparency ? "waveform" : "speaker.slash"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(nc.mode == .anc ? NothingTheme.nothingRed : NothingTheme.textSecondary)
                } else {
                    Image(systemName: "earbuds")
                        .font(.system(size: 10))
                        .foregroundStyle(NothingTheme.textSecondary)
                }

                if let level = store.deviceState.battery.lowestPrimaryLevel {
                    Text("\(level)%")
                        .font(NothingTheme.mono(10, weight: .semibold))
                        .foregroundStyle(level <= 15 ? NothingTheme.nothingRed : NothingTheme.textPrimary)
                } else {
                    Text(store.deviceState.isConnected ? "SYNC" : "OFF")
                        .font(NothingTheme.mono(9, weight: .medium))
                        .foregroundStyle(NothingTheme.textSecondary)
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(width: 248, height: 34)
        .background(
            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: 16,
                bottomTrailingRadius: 16,
                topTrailingRadius: 0
            )
            .fill(NothingTheme.obsidian)
            .overlay(
                UnevenRoundedRectangle(
                    topLeadingRadius: 0,
                    bottomLeadingRadius: 16,
                    bottomTrailingRadius: 16,
                    topTrailingRadius: 0
                )
                .stroke(NothingTheme.border, lineWidth: 0.75)
            )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            store.isExpanded = true
            onExpandChanged(true)
        }
    }

    // MARK: - Expanded Cockpit

    private var expandedCockpit: some View {
        VStack(spacing: 0) {
            // Top Header & Tab Switcher
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(CockpitTab.allCases) { tab in
                        Button {
                            store.selectedTab = tab
                        } label: {
                            Text(tab.rawValue)
                                .font(NothingTheme.mono(10, weight: .bold))
                                .foregroundStyle(store.selectedTab == tab ? NothingTheme.obsidian : NothingTheme.textSecondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule()
                                        .fill(store.selectedTab == tab ? NothingTheme.textPrimary : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(Capsule().fill(NothingTheme.surface))

                Spacer()

                Button {
                    store.isExpanded = false
                    onExpandChanged(false)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(NothingTheme.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(NothingTheme.surface))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            DotDivider()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    switch store.selectedTab {
                    case .nothingX:
                        nothingXTab
                    case .agents:
                        agentsTab
                    case .audio:
                        audioTab
                    }
                }
                .padding(16)
            }
        }
        .frame(width: 440, height: 360)
        .background(
            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: 24,
                bottomTrailingRadius: 24,
                topTrailingRadius: 0
            )
            .fill(NothingTheme.obsidian)
            .overlay(
                UnevenRoundedRectangle(
                    topLeadingRadius: 0,
                    bottomLeadingRadius: 24,
                    bottomTrailingRadius: 24,
                    topTrailingRadius: 0
                )
                .stroke(NothingTheme.border, lineWidth: 1)
            )
        )
    }

    // MARK: - Tab 2: Nothing X Hardware Controls

    private var nothingXTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Connection & Battery Card
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(connectionDotColor)
                            .frame(width: 7, height: 7)
                        Text(store.deviceState.deviceName ?? "SCANNING NOTHING / CMF...")
                            .font(NothingTheme.dotHeader(12))
                            .foregroundStyle(NothingTheme.textPrimary)
                    }
                    if case .contention(_, let msg) = store.deviceState.connection {
                        Text(msg)
                            .font(NothingTheme.mono(9))
                            .foregroundStyle(NothingTheme.amber)
                    } else if let fw = store.deviceState.firmwareVersion {
                        Text("FW \(fw) • \(store.useSimulator ? "SIMULATOR" : "RFCOMM LIVE")")
                            .font(NothingTheme.mono(9))
                            .foregroundStyle(NothingTheme.textSecondary)
                    } else {
                        Text(store.useSimulator ? "SIMULATOR MODE" : "CONNECT BUDS IN MAC BLUETOOTH")
                            .font(NothingTheme.mono(9))
                            .foregroundStyle(NothingTheme.textSecondary)
                    }
                }

                Spacer()

                Button("RECONNECT") {
                    store.reconnect()
                }
                .font(NothingTheme.mono(9, weight: .bold))
                .foregroundStyle(NothingTheme.textPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Capsule().fill(NothingTheme.surfaceElevated))
                .buttonStyle(.plain)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14).fill(NothingTheme.surface))

            // Battery Row
            if store.deviceState.isConnected {
                HStack(spacing: 8) {
                    batteryTile(label: "LEFT", part: store.deviceState.battery.left)
                    batteryTile(label: "RIGHT", part: store.deviceState.battery.right)
                    batteryTile(label: "CASE", part: store.deviceState.battery.caseUnit)
                }

                // Noise Control
                if let caps = store.deviceState.capabilities, caps.supportsANC || caps.supportsTransparency {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("NOISE CONTROL")
                                .font(NothingTheme.mono(9, weight: .bold))
                                .foregroundStyle(NothingTheme.textSecondary)
                            Spacer()
                            if store.deviceState.noiseControl?.mode == .anc {
                                Button("TEST ANC TAP") {
                                    store.triggerANCTap()
                                }
                                .font(NothingTheme.mono(9, weight: .bold))
                                .foregroundStyle(NothingTheme.nothingRed)
                                .buttonStyle(.plain)
                            }
                        }

                        HStack(spacing: 6) {
                            noiseButton(title: "ANC", mode: .anc)
                            noiseButton(title: "TRANSPARENCY", mode: .transparency)
                            noiseButton(title: "OFF", mode: .off)
                        }

                        if store.deviceState.noiseControl?.mode == .anc, !caps.ancStrengths.isEmpty {
                            HStack(spacing: 6) {
                                ForEach(caps.ancStrengths, id: \.self) { strength in
                                    ancStrengthPill(strength)
                                }
                                if caps.supportsAdaptiveANC {
                                    ancStrengthPill(.adaptive)
                                }
                            }
                        }
                    }
                }

                // Ultra Bass / Bass Enhance
                if let caps = store.deviceState.capabilities, caps.bassSteps > 0 {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(caps.brand == .cmf ? "ULTRA BASS" : "BASS ENHANCE")
                                .font(NothingTheme.mono(9, weight: .bold))
                                .foregroundStyle(NothingTheme.textSecondary)
                            Spacer()
                            let isOn = store.deviceState.bass?.isEnabled ?? false
                            Text(isOn ? "LEVEL \(store.deviceState.bass?.level ?? 1)" : "OFF")
                                .font(NothingTheme.mono(9, weight: .bold))
                                .foregroundStyle(isOn ? NothingTheme.nothingRed : NothingTheme.textSecondary)
                        }

                        HStack(spacing: 6) {
                            bassPill(title: "OFF", enabled: false, level: 1)
                            let maxLevel = caps.bassSteps == 3 ? 2 : 5
                            ForEach(1...maxLevel, id: \.self) { lvl in
                                bassPill(title: "\(lvl)", enabled: true, level: lvl)
                            }
                        }
                    }
                }

                // EQ / Listening Mode Presets
                if let caps = store.deviceState.capabilities {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(caps.brand == .cmf ? "DIRAC / EQ PRESETS" : "EQUALIZER")
                            .font(NothingTheme.mono(9, weight: .bold))
                            .foregroundStyle(NothingTheme.textSecondary)

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
                            ForEach(caps.eq.presets) { preset in
                                let active = store.deviceState.eqPresetID == preset.id
                                Button {
                                    store.setEQPreset(id: preset.id)
                                } label: {
                                    Text(preset.label.uppercased())
                                        .font(NothingTheme.mono(9, weight: .bold))
                                        .lineLimit(1)
                                        .foregroundStyle(active ? NothingTheme.obsidian : NothingTheme.textPrimary)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 6)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8)
                                                .fill(active ? NothingTheme.textPrimary : NothingTheme.surface)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                // Quick Toggles + Find My Buds
                HStack(spacing: 8) {
                    toggleChip(
                        title: "LOW LATENCY",
                        isOn: store.deviceState.lowLatencyEnabled ?? false
                    ) {
                        store.setLowLatency(!(store.deviceState.lowLatencyEnabled ?? false))
                    }

                    if store.deviceState.capabilities?.supportsInEarDetection == true {
                        toggleChip(
                            title: "IN-EAR",
                            isOn: store.deviceState.inEarDetectionEnabled ?? false
                        ) {
                            store.setInEarDetection(!(store.deviceState.inEarDetectionEnabled ?? false))
                        }
                    }

                    toggleChip(
                        title: isRingingLeft ? "STOP L" : "RING L",
                        isOn: isRingingLeft
                    ) {
                        isRingingLeft.toggle()
                        store.ring(side: .left, on: isRingingLeft)
                    }

                    toggleChip(
                        title: isRingingRight ? "STOP R" : "RING R",
                        isOn: isRingingRight
                    ) {
                        isRingingRight.toggle()
                        store.ring(side: .right, on: isRingingRight)
                    }
                }
            }

            // Desktop Superpowers Row
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("MIC-LOCK (ANTI-HFP GUARD)")
                        .font(NothingTheme.mono(9, weight: .bold))
                        .foregroundStyle(NothingTheme.textPrimary)
                    Text("Locked to: \(store.lockedMicName)")
                        .font(NothingTheme.mono(9))
                        .foregroundStyle(NothingTheme.textSecondary)
                }
                Spacer()
                Toggle("", isOn: $store.micLockEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(NothingTheme.nothingRed)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12).fill(NothingTheme.surface))

            // Hardware Simulator Toggle
            HStack {
                Text("CMF BUDS SIMULATOR MODE")
                    .font(NothingTheme.mono(9, weight: .medium))
                    .foregroundStyle(NothingTheme.textSecondary)
                Spacer()
                Toggle("", isOn: Binding(
                    get: { store.useSimulator },
                    set: { store.toggleSimulator($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(NothingTheme.nothingRed)
            }
            .padding(.horizontal, 4)
        }
    }

    // MARK: - Tab 1: Agents (Preview — wired in Issue #3)

    private var agentsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("AI AGENT COCKPIT")
                        .font(NothingTheme.dotHeader(12))
                        .foregroundStyle(NothingTheme.textPrimary)
                    Text("Claude Code, Codex & MCP bridge — Issue #3 next")
                        .font(NothingTheme.mono(10))
                        .foregroundStyle(NothingTheme.textSecondary)
                }
                Spacer()
                Circle()
                    .fill(NothingTheme.safeGreen)
                    .frame(width: 8, height: 8)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14).fill(NothingTheme.surface))

            VStack(alignment: .leading, spacing: 6) {
                Text("EARBUD SIGNALING MODE")
                    .font(NothingTheme.mono(9, weight: .bold))
                    .foregroundStyle(NothingTheme.textSecondary)
                HStack(spacing: 6) {
                    ForEach(EarbudAudioMode.allCases) { mode in
                        Button {
                            store.audioMode = mode
                        } label: {
                            Text(mode.rawValue.uppercased())
                                .font(NothingTheme.mono(9, weight: .bold))
                                .foregroundStyle(store.audioMode == mode ? NothingTheme.obsidian : NothingTheme.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(store.audioMode == mode ? NothingTheme.textPrimary : NothingTheme.surface)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Tab 3: Audio & AFK

    private var audioTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            toggleRow(title: "A1: SPATIAL EARCONS", subtitle: "Left = Done • Right = Approval • Center = Risk", isOn: $store.spatialEarconsEnabled)
            toggleRow(title: "A2: PHYSICAL ANC TAP", subtitle: "Brief 1.5s Transparency pulse on urgent approval", isOn: $store.physicalANCTapEnabled)

            VStack(alignment: .leading, spacing: 4) {
                Text("LOCAL FREE TTS ENGINE")
                    .font(NothingTheme.mono(9, weight: .bold))
                    .foregroundStyle(NothingTheme.textPrimary)
                Text("macOS Neural AVSpeechSynthesizer (Default) • Kokoro-82M (Phase 2)")
                    .font(NothingTheme.mono(9))
                    .foregroundStyle(NothingTheme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12).fill(NothingTheme.surface))
        }
    }

    // MARK: - Helpers

    private var connectionDotColor: Color {
        switch store.deviceState.connection {
        case .connected: return NothingTheme.safeGreen
        case .contention: return NothingTheme.amber
        case .scanning: return NothingTheme.textSecondary
        case .disconnected: return NothingTheme.nothingRed
        }
    }

    private func batteryTile(label: String, part: BatteryPart?) -> some View {
        VStack(spacing: 4) {
            Text(label)
                .font(NothingTheme.mono(8, weight: .bold))
                .foregroundStyle(NothingTheme.textSecondary)
            if let part {
                HStack(spacing: 2) {
                    Text("\(part.level)%")
                        .font(NothingTheme.mono(13, weight: .bold))
                        .foregroundStyle(part.level <= 15 ? NothingTheme.nothingRed : NothingTheme.textPrimary)
                    if part.isCharging {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(NothingTheme.safeGreen)
                    }
                }
            } else {
                Text("—")
                    .font(NothingTheme.mono(13))
                    .foregroundStyle(NothingTheme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(NothingTheme.surface))
    }

    private func noiseButton(title: String, mode: NoiseControlMode) -> some View {
        let active = store.deviceState.noiseControl?.mode == mode
        return Button {
            store.setNoiseMode(mode, strength: store.deviceState.noiseControl?.strength ?? .high)
        } label: {
            Text(title)
                .font(NothingTheme.mono(9, weight: .bold))
                .foregroundStyle(active ? .white : NothingTheme.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(active ? NothingTheme.nothingRed : NothingTheme.surface)
                )
        }
        .buttonStyle(.plain)
    }

    private func ancStrengthPill(_ strength: ANCStrength) -> some View {
        let active = store.deviceState.noiseControl?.strength == strength
        return Button {
            store.setNoiseMode(.anc, strength: strength)
        } label: {
            Text(strength.rawValue.uppercased())
                .font(NothingTheme.mono(8, weight: .bold))
                .foregroundStyle(active ? NothingTheme.obsidian : NothingTheme.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(active ? NothingTheme.textPrimary : NothingTheme.surface)
                )
        }
        .buttonStyle(.plain)
    }

    private func bassPill(title: String, enabled: Bool, level: Int) -> some View {
        let current = store.deviceState.bass
        let active = enabled ? (current?.isEnabled == true && current?.level == level) : (current?.isEnabled == false)
        return Button {
            store.setBass(enabled: enabled, level: level)
        } label: {
            Text(title)
                .font(NothingTheme.mono(9, weight: .bold))
                .foregroundStyle(active ? NothingTheme.obsidian : NothingTheme.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(active ? NothingTheme.textPrimary : NothingTheme.surface)
                )
        }
        .buttonStyle(.plain)
    }

    private func toggleChip(title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(NothingTheme.mono(8, weight: .bold))
                .foregroundStyle(isOn ? .white : NothingTheme.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(isOn ? NothingTheme.nothingRed : NothingTheme.surface)
                )
        }
        .buttonStyle(.plain)
    }

    private func toggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(NothingTheme.mono(9, weight: .bold))
                    .foregroundStyle(NothingTheme.textPrimary)
                Text(subtitle)
                    .font(NothingTheme.mono(9))
                    .foregroundStyle(NothingTheme.textSecondary)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(NothingTheme.nothingRed)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(NothingTheme.surface))
    }
}
