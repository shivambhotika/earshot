import SwiftUI
import AgentBridge
import AudioEngine

/// Dedicated Settings screen inside the Notch (`CockpitScreen.settings`), keeping `PILOT`, `BUDS`, and `VOICE`
/// tabs completely focused on live actions and status.
public struct PilotSettingsView: View {
    @Bindable var store: PilotStore
    let p: NothingPalette

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                agentsIntegrationCard
                networkAndPhoneCard
                defaultsAndSafetyCard
                updatesCard
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
        }
    }

    private var agentsIntegrationCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("AGENT INTEGRATIONS")
                    .font(NothingType.label(9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(p.textSecondary)
                Spacer()
                Button("CONNECT ALL") {
                    store.installCLISymlink()
                    store.installAgentHooks(agent: "all")
                }
                .font(NothingType.label(8, weight: .bold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(p.interactive))
                .buttonStyle(.plain)
            }

            HStack(spacing: 6) {
                agentPill(id: "claude", label: "CLAUDE CODE")
                agentPill(id: "cursor", label: "CURSOR")
                agentPill(id: "codex", label: "CODEX CLI")
                agentPill(id: "gemini", label: "GEMINI CLI")
            }

            HStack(spacing: 8) {
                Button("INSTALL CLI (~/.local/bin/pilot)") {
                    store.installCLISymlink()
                }
                .font(NothingType.label(8, weight: .bold))
                .foregroundStyle(p.textDisplay)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                .buttonStyle(.plain)

                Button(store.isZshHookInstalled ? "ZSH HOOK ✓" : "ADD ZSH HOOK") {
                    store.toggleZshLongCommandHook(enable: !store.isZshHookInstalled)
                }
                .font(NothingType.label(8, weight: .bold))
                .foregroundStyle(store.isZshHookInstalled ? p.success : p.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                .buttonStyle(.plain)
            }

            Toggle(isOn: $store.watchNonCLIClaudeApps) {
                Text("Gate non-terminal Claude apps too (off = T3 Code / Moshi / SDK stay watch-only)")
                    .font(NothingType.label(8))
                    .foregroundStyle(p.textSecondary)
            }
            .toggleStyle(.checkbox)

            if let msg = store.claudeHookSetupMessage ?? store.cliInstallMessage {
                Text(msg)
                    .font(NothingType.label(8))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(2)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
    }

    private func agentPill(id: String, label: String) -> some View {
        let active = store.installedAgentStatuses[id] == true
        return Button {
            store.installAgentHooks(agent: id)
        } label: {
            Text(active ? "\(label) ✓" : label)
                .font(NothingType.label(8, weight: .bold))
                .foregroundStyle(active ? p.success : p.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(p.black))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(active ? p.success.opacity(0.6) : p.borderVisible, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var networkAndPhoneCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("NETWORK, TAILSCALE & iPHONE")
                    .font(NothingType.label(9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(p.textSecondary)
                Spacer()
                Button("PAIR QR") { store.openPairingView() }
                    .font(NothingType.label(8, weight: .bold))
                    .foregroundStyle(p.interactive)
                    .buttonStyle(.plain)
            }

            HStack {
                Text("TRUST (\(store.networkTrustInfo.trust.rawValue))")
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
                Text("Advertise anonymous Bonjour on this network")
                    .font(NothingType.label(8))
                    .foregroundStyle(p.textSecondary)
            }
            .toggleStyle(.checkbox)

            HStack(spacing: 6) {
                if let magic = store.tailscaleMagicDNS {
                    Text(store.tailscaleServeActive ? "HTTPS LIVE: \(magic)" : "TAILSCALE: \(magic)")
                        .font(NothingType.label(8, weight: .bold))
                        .foregroundStyle(store.tailscaleServeActive ? p.success : p.textPrimary)
                        .lineLimit(1)
                } else {
                    Text("TAILSCALE HTTPS (for iPhone full approvals & Web Push)")
                        .font(NothingType.label(8))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                Button(store.tailscaleServeActive ? "HTTPS ON ✓" : "ENABLE HTTPS") {
                    store.enableTailscaleHTTPS()
                }
                .font(NothingType.label(8, weight: .bold))
                .foregroundStyle(store.tailscaleServeActive ? p.success : p.interactive)
                .buttonStyle(.plain)
                Button("COPY CMD") { store.copyTailscaleServeCommand() }
                    .font(NothingType.label(8, weight: .bold))
                    .foregroundStyle(p.textSecondary)
                    .buttonStyle(.plain)
            }

            if let tsMsg = store.tailscaleServeMessage {
                Text(tsMsg)
                    .font(NothingType.label(8))
                    .foregroundStyle(p.textSecondary)
            }

            if !store.tailscaleServeActive {
                Text("This token is sent unencrypted on your Wi-Fi; it can only approve safe steps.")
                    .font(NothingType.label(8))
                    .foregroundStyle(p.textSecondary)
            }

            HStack(spacing: 8) {
                Button("COPY iOS SHORTCUT ACTION") { store.copyShortcutApproveSafeCommand() }
                    .font(NothingType.label(8, weight: .bold))
                    .foregroundStyle(p.textDisplay)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                    .buttonStyle(.plain)

                Button("RESET SHORTCUT TOKEN") { store.rotateShortcutToken() }
                    .font(NothingType.label(8, weight: .bold))
                    .foregroundStyle(p.textSecondary)
                    .buttonStyle(.plain)

                Spacer()
                let pushCount = store.agentSnapshot.webPushSubscribedCount ?? 0
                if pushCount > 0 {
                    Text("WEB PUSH: \(pushCount)")
                        .font(NothingType.label(8, weight: .bold))
                        .foregroundStyle(p.success)
                }
            }

            if !store.pairedDevices.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("PAIRED PHONES (\(store.pairedDevices.count))")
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
    }

    private var defaultsAndSafetyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("APPEARANCE & DEFAULTS")
                    .font(NothingType.label(9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(p.textSecondary)
                Spacer()
                ForEach(AppAppearanceMode.allCases) { mode in
                    Button(mode.rawValue) { store.appearanceMode = mode }
                        .font(NothingType.label(8, weight: .bold))
                        .foregroundStyle(store.appearanceMode == mode ? Color.white : p.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(store.appearanceMode == mode ? p.interactive : Color.clear))
                        .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                        .buttonStyle(.plain)
                }
            }

            Toggle("Auto-hide notch when idle", isOn: $store.autoHideNotch)
                .font(NothingType.label(9)).foregroundStyle(p.textPrimary).toggleStyle(.checkbox)
            Toggle("Keep Mac mic on buds connect (5s window, off by default)", isOn: $store.micLockEnabled)
                .font(NothingType.label(9)).foregroundStyle(p.textPrimary).toggleStyle(.checkbox)
            Toggle("Shoulder tap on Elevated/Critical in ANC (experimental)", isOn: $store.physicalANCTapEnabled)
                .font(NothingType.label(9)).foregroundStyle(p.textPrimary).toggleStyle(.checkbox)
            Toggle("Require Touch ID for Critical approvals on Mac", isOn: $store.touchIDForCriticalEnabled)
                .font(NothingType.label(9)).foregroundStyle(p.textPrimary).toggleStyle(.checkbox)
            Toggle("Route all alerts to Phone Companion (Away override)", isOn: $store.forcePhoneMode)
                .font(NothingType.label(9)).foregroundStyle(p.textPrimary).toggleStyle(.checkbox)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
    }

    private var updatesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("UPDATES (v0.3.0)")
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

            Toggle("Check for signed updates automatically", isOn: $store.checkForUpdatesEnabled)
                .font(NothingType.label(8)).foregroundStyle(p.textSecondary).toggleStyle(.checkbox)

            if let upd = store.availableUpdate {
                HStack(spacing: 8) {
                    Button("INSTALL v\(upd.version) & RELAUNCH") { store.installAvailableUpdate() }
                        .font(NothingType.label(9, weight: .bold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(p.accent))
                        .buttonStyle(.plain)
                    Button("SKIP") { store.skipAvailableUpdate() }
                        .font(NothingType.label(9, weight: .bold))
                        .foregroundStyle(p.textSecondary)
                        .buttonStyle(.plain)
                }
            }
            if let status = store.updateStatusMessage {
                Text(status)
                    .font(NothingType.label(8))
                    .foregroundStyle(p.textSecondary)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
    }
}
