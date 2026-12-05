import SwiftUI
import AppKit
import NothingProtocol
import AgentBridge
import AudioEngine

/// Phase 2 & 3 BUDS tab additions: Custom 3-band EQ, Dual Connection, Read-Only Gestures, Setup Snapshot, Auto Noise Control.
struct BudsNativeSectionsView: View {
    @Bindable var store: PilotStore
    let p: NothingPalette

    @State private var eqImportInput = ""
    @State private var newPresetName = ""
    @State private var copiedEQCode = false
    @State private var confirmingDualRestart = false
    @State private var confirmingDualOffDrop = false

    var body: some View {
        let caps = store.deviceState.capabilities
        VStack(alignment: .leading, spacing: 14) {
            // 2.1 Custom 3-band EQ (hidden if model lacks customPresetID!)
            if let caps, let customID = caps.eq.customPresetID, store.deviceState.eqPresetID == customID {
                customEQSection
            }

            // 2.2 Dual Connection (hidden if model lacks dualConnection!)
            if let caps, caps.dualConnection != .none {
                dualConnectionSection(caps: caps)
            }

            // 2.3 Read-Only Gestures Table (hidden unless gestureReadVerified == true!)
            if let caps, caps.gestureReadVerified {
                gesturesSection
            }

            // 2.4 Save / Restore Buds Setup Snapshot
            if store.deviceState.isConnected {
                HStack(spacing: 8) {
                    smallPill("SAVE MY BUDS SETUP") { store.saveBudsSetupSnapshot() }
                    if store.hasSavedBudsSetup {
                        smallPill("RESTORE") { store.restoreBudsSetupSnapshot() }
                    }
                    if let status = store.budsSetupStatus {
                        Text(status)
                            .font(NothingType.label(8, weight: .bold))
                            .foregroundStyle(p.success)
                    }
                }
            }

            // Phase 3: Auto Noise Control + Focus 25 / 50 / 90
            autoANCSection
        }
    }

    private var customEQSection: some View {
        let cur = store.deviceState.customEQ
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("CUSTOM 3-BAND EQ")
                    .font(NothingType.label(9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(p.textSecondary)
                Spacer()
                if let msg = store.eqStatusMessage {
                    Text(msg)
                        .font(NothingType.label(8, weight: .bold))
                        .foregroundStyle(msg.contains("NOT A PILOT") ? p.accent : p.success)
                }
                Text("HOLD FLAT")
                    .font(NothingType.label(8, weight: .bold))
                    .foregroundStyle(p.textDisplay)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in store.holdFlatCompareStart() }
                            .onEnded { _ in store.holdFlatCompareEnd() }
                    )
            }

            eqSliderRow("BASS", value: cur.bass) { newVal in
                store.setCustomEQBands(bass: newVal, mid: cur.mid, treble: cur.treble)
            } onEnd: { newVal in
                store.setCustomEQBands(bass: newVal, mid: cur.mid, treble: cur.treble, force: true)
            }
            eqSliderRow("MID", value: cur.mid) { newVal in
                store.setCustomEQBands(bass: cur.bass, mid: newVal, treble: cur.treble)
            } onEnd: { newVal in
                store.setCustomEQBands(bass: cur.bass, mid: newVal, treble: cur.treble, force: true)
            }
            eqSliderRow("TREBLE", value: cur.treble) { newVal in
                store.setCustomEQBands(bass: cur.bass, mid: cur.mid, treble: newVal)
            } onEnd: { newVal in
                store.setCustomEQBands(bass: cur.bass, mid: cur.mid, treble: newVal, force: true)
            }

            // Built-in & saved presets
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(store.savedEQPresets) { preset in
                        HStack(spacing: 4) {
                            Button(preset.name.uppercased()) {
                                store.applySavedEQPreset(preset)
                            }
                            .font(NothingType.label(8, weight: .bold))
                            .foregroundStyle(p.textPrimary)
                            .buttonStyle(.plain)
                            if !preset.isBuiltIn {
                                Button("×") { store.deleteUserEQPreset(id: preset.id) }
                                    .font(NothingType.label(8))
                                    .foregroundStyle(p.textDisabled)
                                    .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(p.black))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.borderVisible, lineWidth: 1))
                    }
                }
            }

            // Save & Share/Import row
            HStack(spacing: 6) {
                TextField("Save preset name...", text: $newPresetName)
                    .textFieldStyle(.plain)
                    .font(NothingType.label(9))
                    .foregroundStyle(p.textPrimary)
                    .padding(5)
                    .background(RoundedRectangle(cornerRadius: 6).fill(p.black))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.borderVisible, lineWidth: 1))
                smallPill("SAVE") {
                    store.saveCurrentEQPreset(name: newPresetName)
                    newPresetName = ""
                }
                smallPill(copiedEQCode ? "[COPIED]" : "SHARE") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(store.exportCurrentEQShareCode(), forType: .string)
                    copiedEQCode = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedEQCode = false }
                }
            }

            HStack(spacing: 6) {
                TextField("Paste np-eq:1:b,m,t:Name", text: $eqImportInput)
                    .textFieldStyle(.plain)
                    .font(NothingType.label(9))
                    .foregroundStyle(p.textPrimary)
                    .padding(5)
                    .background(RoundedRectangle(cornerRadius: 6).fill(p.black))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.borderVisible, lineWidth: 1))
                if store.pendingImportedEQ != nil {
                    smallPill("APPLY") {
                        store.applyPendingImportedEQ()
                        eqImportInput = ""
                    }
                } else {
                    smallPill("IMPORT") {
                        store.parseImportEQCode(eqImportInput)
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
    }

    private func eqSliderRow(_ label: String, value: Int, onChange: @escaping (Int) -> Void, onEnd: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(NothingType.label(8, weight: .bold))
                .foregroundStyle(p.textSecondary)
                .frame(width: 48, alignment: .leading)
            Slider(
                value: Binding(
                    get: { Double(value) },
                    set: { onChange(Int($0.rounded())) }
                ),
                in: -6...6,
                step: 1,
                onEditingChanged: { editing in
                    if !editing { onEnd(value) }
                }
            )
            .controlSize(.mini)
            .tint(p.textDisplay)
            Text(value >= 0 ? "+\(value)" : "\(value)")
                .font(NothingType.label(9, weight: .bold))
                .foregroundStyle(p.textDisplay)
                .frame(width: 24, alignment: .trailing)
        }
    }

    private func dualConnectionSection(caps: DeviceCapabilities) -> some View {
        let isOn = store.deviceState.dualConnectionEnabled == true
        let connectedCount = store.deviceState.dualDevices.filter(\.isConnected).count
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("DUAL CONNECTION")
                    .font(NothingType.label(9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(p.textSecondary)
                Spacer()
                smallPill(isOn ? "ON" : "OFF") {
                    if isOn && connectedCount >= 2 {
                        confirmingDualOffDrop = true
                    } else if caps.dualConnection == .supportedWithRestart {
                        confirmingDualRestart = true
                    } else {
                        store.setDualConnectionEnabled(!isOn)
                    }
                }
            }

            if confirmingDualRestart {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your buds will restart and reconnect. Continue?")
                        .font(NothingType.body(11))
                        .foregroundStyle(p.accent)
                    HStack(spacing: 10) {
                        smallPill("YES, CONTINUE") {
                            confirmingDualRestart = false
                            store.setDualConnectionEnabled(!isOn)
                        }
                        smallPill("CANCEL") { confirmingDualRestart = false }
                    }
                }
            }

            if confirmingDualOffDrop {
                VStack(alignment: .leading, spacing: 6) {
                    Text("One device will be dropped. Your buds decide which one.")
                        .font(NothingType.body(11))
                        .foregroundStyle(p.accent)
                    HStack(spacing: 10) {
                        smallPill("TURN OFF") {
                            confirmingDualOffDrop = false
                            store.setDualConnectionEnabled(false)
                        }
                        smallPill("CANCEL") { confirmingDualOffDrop = false }
                    }
                }
            }

            if caps.dualListVerified && !store.deviceState.dualDevices.isEmpty {
                ForEach(store.deviceState.dualDevices) { dev in
                    HStack {
                        Text(dev.name)
                            .font(NothingType.body(11, weight: .medium))
                            .foregroundStyle(p.textPrimary)
                            .lineLimit(1)
                        if dev.isSelf {
                            Text("THIS MAC")
                                .font(NothingType.label(8, weight: .bold))
                                .foregroundStyle(p.success)
                        }
                        Spacer()
                        if dev.isSelf {
                            Text("CONNECTED")
                                .font(NothingType.label(8))
                                .foregroundStyle(p.textDisabled)
                        } else if caps.dualConnectVerified {
                            smallPill(dev.isConnected ? "DISCONNECT" : "CONNECT") {
                                store.setDualDeviceConnected(mac: dev.mac, connect: !dev.isConnected)
                            }
                        } else {
                            Text(dev.isConnected ? "CONNECTED" : "PAIRED")
                                .font(NothingType.label(8))
                                .foregroundStyle(p.textSecondary)
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
    }

    private var gesturesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("HARDWARE GESTURES (VIEW ONLY)")
                    .font(NothingType.label(9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(p.textSecondary)
                Spacer()
                smallPill("REFRESH") { store.refreshDualAndGestures() }
            }
            if store.deviceState.gestures.isEmpty {
                Text("No gesture slots reported yet.")
                    .font(NothingType.label(9))
                    .foregroundStyle(p.textDisabled)
            } else {
                ForEach(store.deviceState.gestures) { g in
                    HStack {
                        Text("\(g.sideLabel) · \(g.typeLabel)")
                            .font(NothingType.label(9))
                            .foregroundStyle(p.textSecondary)
                        Spacer()
                        Text(g.actionLabel.uppercased())
                            .font(NothingType.label(9, weight: .bold))
                            .foregroundStyle(p.textPrimary)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
    }

    private var autoANCSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("AUTO NOISE CONTROL")
                    .font(NothingType.label(9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(p.textSecondary)
                Spacer()
                smallPill(store.autoANCConfig.enabled ? "ON" : "OFF") {
                    store.autoANCConfig.enabled.toggle()
                }
            }

            HStack(spacing: 6) {
                Text("FOCUS")
                    .font(NothingType.label(8, weight: .bold))
                    .foregroundStyle(p.textSecondary)
                if store.focusRemainingMinutes > 0 {
                    smallPill("END FOCUS (\(store.focusRemainingMinutes)M)") { store.stopFocusSession() }
                } else {
                    ForEach([25, 50, 90], id: \.self) { m in
                        smallPill("\(m)M") { store.startFocusSession(minutes: m) }
                    }
                }
                Spacer()
            }

            if store.autoANCConfig.enabled {
                Text("Meeting → \(store.autoANCConfig.meetingMode.rawValue) · Focus → \(store.autoANCConfig.focusMode.rawValue) · Long run → \(store.autoANCConfig.longRunMode.rawValue)")
                    .font(NothingType.label(8))
                    .foregroundStyle(p.textDisabled)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
    }

    private func smallPill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(NothingType.label(8, weight: .bold))
            .foregroundStyle(p.textDisplay)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
            .buttonStyle(.plain)
    }
}

/// Phase 5 & 6.2 VOICE tab additions: Earcon pack, Voice Notes, Native Ed25519 Updater.
struct VoiceExtrasSectionsView: View {
    @Bindable var store: PilotStore
    let p: NothingPalette

    @State private var noteDraft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 5.1 Earcon Pack
            VStack(alignment: .leading, spacing: 6) {
                Text("SOUNDS PACK")
                    .font(NothingType.label(9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(p.textSecondary)
                HStack(spacing: 6) {
                    ForEach(EarconPackStyle.allCases) { pack in
                        Button(pack.rawValue) { store.earconPackStyle = pack }
                            .font(NothingType.label(9, weight: store.earconPackStyle == pack ? .bold : .regular))
                            .foregroundStyle(store.earconPackStyle == pack ? p.textDisplay : p.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 6).fill(store.earconPackStyle == pack ? p.surfaceRaised : p.black))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(store.earconPackStyle == pack ? p.textDisplay : p.border, lineWidth: 1))
                            .buttonStyle(.plain)
                    }
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))

            // 5.2 Voice Note (never approves or denies!)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("VOICE NOTE (⌥⇧N)")
                        .font(NothingType.label(9, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    if let st = store.voiceNoteStatus {
                        Text(st)
                            .font(NothingType.label(8, weight: .bold))
                            .foregroundStyle(p.success)
                    }
                }
                HStack(spacing: 6) {
                    TextField("Save a local note (never approves/denies)...", text: $noteDraft)
                        .textFieldStyle(.plain)
                        .font(NothingType.body(11))
                        .foregroundStyle(p.textPrimary)
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(p.black))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.borderVisible, lineWidth: 1))
                    Button("SAVE") {
                        store.saveVoiceNote(noteDraft)
                        noteDraft = ""
                    }
                    .font(NothingType.label(9, weight: .bold))
                    .foregroundStyle(p.textDisplay)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                    .buttonStyle(.plain)
                }
                Toggle(isOn: $store.voiceNoteRouteToAgent) {
                    Text("Send to active agent as steer text only (off by default)")
                        .font(NothingType.label(9))
                        .foregroundStyle(p.textSecondary)
                }
                .toggleStyle(.checkbox)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))

            // 6.2 Native Ed25519 Signed In-App Updater + Encrypted Mesh Handoff
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("ENCRYPTED MESH & HANDOFF")
                        .font(NothingType.label(9, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    if let ts = store.detectedTailscaleIP {
                        Text("TAILSCALE \(ts)")
                            .font(NothingType.label(8, weight: .bold))
                            .foregroundStyle(p.success)
                    } else {
                        Text("AES-256-GCM")
                            .font(NothingType.label(8, weight: .bold))
                            .foregroundStyle(p.success)
                    }
                }
                HStack(spacing: 8) {
                    Button("SEND CLIPBOARD TO PHONE") { store.sendClipboardToPhone() }
                        .font(NothingType.label(8, weight: .bold))
                        .foregroundStyle(p.textDisplay)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                        .buttonStyle(.plain)
                    if let prev = store.lastHandoffPreview {
                        Text("LAST: \(prev)")
                            .font(NothingType.label(8))
                            .foregroundStyle(p.textSecondary)
                            .lineLimit(1)
                    }
                }
                if let magic = store.tailscaleMagicDNS {
                    HStack(spacing: 6) {
                        Text("MAGICDNS: \(magic)")
                            .font(NothingType.label(8))
                            .foregroundStyle(p.success)
                            .lineLimit(1)
                        Spacer()
                        Button("COPY SERVE CMD") { store.copyTailscaleServeCommand() }
                            .font(NothingType.label(8, weight: .bold))
                            .foregroundStyle(p.interactive)
                            .buttonStyle(.plain)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("NETWORK TRUST (\(store.networkTrustInfo.trust.rawValue))")
                            .font(NothingType.label(8, weight: .bold))
                            .foregroundStyle(p.textSecondary)
                        Spacer()
                        ForEach(NetworkTrustLevel.allCases, id: \.rawValue) { level in
                            Button(level.rawValue) { store.setCurrentNetworkTrust(level) }
                                .font(NothingType.label(8, weight: .bold))
                                .foregroundStyle(store.networkTrustInfo.trust == level ? Color.white : p.textSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(store.networkTrustInfo.trust == level ? p.interactive : Color.clear))
                                .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                                .buttonStyle(.plain)
                        }
                    }
                    Toggle(isOn: Binding(
                        get: { store.advertiseOnCurrentNetwork },
                        set: { store.setAdvertiseOnCurrentNetwork($0) }
                    )) {
                        Text("ADVERTISE ON THIS NETWORK (anonymous Bonjour)")
                            .font(NothingType.label(8))
                            .foregroundStyle(p.textSecondary)
                    }
                    .toggleStyle(.checkbox)
                }
                if !store.pairedDevices.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("PAIRED DEVICES (\(store.pairedDevices.count))")
                            .font(NothingType.label(8, weight: .bold))
                            .foregroundStyle(p.textSecondary)
                        ForEach(store.pairedDevices) { dev in
                            HStack {
                                Text("\(dev.name) (\(dev.platform))")
                                    .font(NothingType.label(8))
                                    .foregroundStyle(p.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Button("REMOVE") { store.removePairedDevice(id: dev.id) }
                                    .font(NothingType.label(8, weight: .bold))
                                    .foregroundStyle(p.accent)
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("UPDATES (v0.2.4)")
                        .font(NothingType.label(9, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    ForEach(["stable", "beta"], id: \.self) { ch in
                        Button(ch.uppercased()) { store.updateChannel = ch }
                            .font(NothingType.label(8, weight: .bold))
                            .foregroundStyle(store.updateChannel == ch ? Color.white : p.textSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(store.updateChannel == ch ? p.interactive : Color.clear))
                            .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                            .buttonStyle(.plain)
                    }
                    Button("CHECK NOW") { store.checkForUpdates(silent: false) }
                        .font(NothingType.label(8, weight: .bold))
                        .foregroundStyle(p.interactive)
                        .buttonStyle(.plain)
                }
                Toggle(isOn: $store.checkForUpdatesEnabled) {
                    Text("CHECK FOR UPDATES (plain GET, no identifiers)")
                        .font(NothingType.label(9))
                        .foregroundStyle(p.textSecondary)
                }
                .toggleStyle(.checkbox)
                if let upd = store.availableUpdate {
                    HStack(spacing: 8) {
                        Button("INSTALL v\(upd.version) & RELAUNCH") {
                            store.installAvailableUpdate()
                        }
                        .font(NothingType.label(9, weight: .bold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(p.accent))
                        .buttonStyle(.plain)

                        Button("SKIP") {
                            store.skipAvailableUpdate()
                        }
                        .font(NothingType.label(9, weight: .bold))
                        .foregroundStyle(p.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                        .buttonStyle(.plain)
                    }
                }
                if let msg = store.updateStatusMessage {
                    Text(msg)
                        .font(NothingType.label(9))
                        .foregroundStyle(p.textPrimary)
                }
                if store.isHomebrewInstall {
                    Text("Homebrew install detected — you can also run `brew upgrade --cask nothing-pilot`.")
                        .font(NothingType.label(9))
                        .foregroundStyle(p.textDisabled)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
        }
    }
}
