import SwiftUI
import AgentBridge
import AudioEngine

/// Part D3 + D5: Clean Settings screen split into Basic, Advanced, and Health.
public struct PilotSettingsView: View {
    public enum SectionTab: String, CaseIterable {
        case basic = "BASIC"
        case advanced = "ADVANCED"
        case health = "HEALTH"
    }

    @Bindable var store: PilotStore
    let p: NothingPalette
    @State private var selectedSection: SectionTab = .basic
    @State private var confirmingUninstall = false

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(SectionTab.allCases, id: \.self) { tab in
                    Button(tab.rawValue) {
                        selectedSection = tab
                        if tab == .health { store.refreshHealthChecks() }
                    }
                    .font(NothingType.label(9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(selectedSection == tab ? Color.white : p.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(selectedSection == tab ? p.interactive : Color.clear))
                    .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 8)
            .overlay(Rectangle().fill(p.border).frame(height: 1), alignment: .bottom)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    switch selectedSection {
                    case .basic:
                        agentsBasicCard
                        earbudsBasicCard
                        phoneBasicCard
                        alertsBasicCard
                        updatesCard
                        aboutCard
                    case .advanced:
                        networkAndTailscaleAdvancedCard
                        shortcutsAndPushAdvancedCard
                        audioAndHardwareAdvancedCard
                        mcpAndUninstallAdvancedCard
                    case .health:
                        healthChecksCard
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
            }
        }
    }

    // MARK: - Basic Settings

    private var agentsBasicCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("AGENTS")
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
                Button("INSTALL CLI (~/.local/bin/\(Brand.cliName))") {
                    store.installCLISymlink()
                }
                .font(NothingType.label(8, weight: .bold))
                .foregroundStyle(p.textDisplay)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                .buttonStyle(.plain)
            }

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

    private var earbudsBasicCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("EARBUDS & HEADPHONES")
                .font(NothingType.label(9, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(p.textSecondary)
            Text(store.headphoneCapabilityLine)
                .font(NothingType.body(11))
                .foregroundStyle(p.textDisplay)
            Text("Safe steps: double-tap Next to approve (3s undo), Previous to deny, Play/Pause to repeat. Elevated and Critical steps always need your screen.")
                .font(NothingType.label(8))
                .foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
    }

    private var phoneBasicCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("PHONE")
                    .font(NothingType.label(9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(p.textSecondary)
                Spacer()
                Button("PAIR PHONE") { store.openPairingView() }
                    .font(NothingType.label(8, weight: .bold))
                    .foregroundStyle(p.interactive)
                    .buttonStyle(.plain)
            }

            if store.pairedDevices.isEmpty {
                Text("No phones paired yet. Optional — pair a phone to approve when you walk away.")
                    .font(NothingType.label(8))
                    .foregroundStyle(p.textSecondary)
            } else {
                ForEach(store.pairedDevices) { dev in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(dev.name)
                                .font(NothingType.body(11))
                                .foregroundStyle(p.textPrimary)
                            Text("\(dev.platform.capitalized) · last seen \(RelativeDateTimeFormatter().localizedString(for: dev.lastSeenAt, relativeTo: Date()))")
                                .font(NothingType.label(8))
                                .foregroundStyle(p.textSecondary)
                        }
                        Spacer()
                        Button("REMOVE") { store.removePairedDevice(id: dev.id) }
                            .font(NothingType.label(8, weight: .bold))
                            .foregroundStyle(p.accent)
                            .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
    }

    private var alertsBasicCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("ALERTS & APPEARANCE")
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
            Toggle("Require Touch ID for Critical approvals on Mac", isOn: $store.touchIDForCriticalEnabled)
                .font(NothingType.label(9)).foregroundStyle(p.textPrimary).toggleStyle(.checkbox)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
    }

    private var updatesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("UPDATES (v\(Brand.version))")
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

            Toggle("Check for signed updates automatically (plain GET, no identifiers)", isOn: $store.checkForUpdatesEnabled)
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

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("ABOUT \(Brand.appName.uppercased())")
                .font(NothingType.label(9, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(p.textSecondary)
            Text("\(Brand.appName) \(Brand.version) — \(Brand.oneLiner)")
                .font(NothingType.body(11))
                .foregroundStyle(p.textPrimary)
            Text(Brand.nonAffiliationNotice)
                .font(NothingType.label(8))
                .foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
    }

    // MARK: - Advanced Settings (Part D3 + B3.1 + B3.5)

    private var networkAndTailscaleAdvancedCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("NETWORK TRUST & TAILSCALE HTTPS")
                .font(NothingType.label(9, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(p.textSecondary)
            Text("Controls local Bonjour discovery and private Tailscale HTTPS for iPhone Web Push. No traffic goes to Earshot servers.")
                .font(NothingType.label(8))
                .foregroundStyle(p.textSecondary)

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
                Text("Advertise on this network via Bonjour (local LAN only)")
                    .font(NothingType.label(8))
                    .foregroundStyle(p.textPrimary)
            }
            .toggleStyle(.checkbox)

            HStack(spacing: 8) {
                Button(store.tailscaleServeActive ? "TAILSCALE HTTPS ✓" : "ENABLE TAILSCALE HTTPS") {
                    store.enableTailscaleHTTPS()
                }
                .font(NothingType.label(8, weight: .bold))
                .foregroundStyle(store.tailscaleServeActive ? p.success : p.textDisplay)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .overlay(Capsule().stroke(store.tailscaleServeActive ? p.success.opacity(0.6) : p.borderVisible, lineWidth: 1))
                .buttonStyle(.plain)

                if let magic = store.tailscaleMagicDNS {
                    Text(magic)
                        .font(NothingType.label(8))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                }
            }
            if let tsMsg = store.tailscaleServeMessage {
                Text(tsMsg)
                    .font(NothingType.label(8))
                    .foregroundStyle(p.textSecondary)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
    }

    private var shortcutsAndPushAdvancedCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("iOS SHORTCUTS & WEB PUSH")
                .font(NothingType.label(9, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(p.textSecondary)
            Text("Web Push sends an encrypted blob through Apple/Google push servers (no plaintext). Shortcuts can only approve Safe steps.")
                .font(NothingType.label(8))
                .foregroundStyle(p.textSecondary)

            if !store.tailscaleServeActive {
                Text("This token is sent unencrypted on your Wi-Fi; it can only approve safe steps.")
                    .font(NothingType.label(8))
                    .foregroundStyle(p.accent)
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
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
    }

    private var audioAndHardwareAdvancedCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("VOICE, AUDIO & HARDWARE (OFF BY DEFAULT)")
                .font(NothingType.label(9, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(p.textSecondary)

            Toggle("Keep Mac mic on buds connect (prevents Bluetooth HFP quality drop; local only)", isOn: $store.micLockEnabled)
                .font(NothingType.label(8)).foregroundStyle(p.textPrimary).toggleStyle(.checkbox)
            Toggle("Shoulder tap on Elevated/Critical in ANC (experimental; Nothing/CMF only)", isOn: $store.physicalANCTapEnabled)
                .font(NothingType.label(8)).foregroundStyle(p.textPrimary).toggleStyle(.checkbox)
            Toggle("Route all alerts to Phone Companion (Away override)", isOn: $store.forcePhoneMode)
                .font(NothingType.label(8)).foregroundStyle(p.textPrimary).toggleStyle(.checkbox)
            Toggle("Gate non-terminal Claude apps too (off = IDE/SDK stay watch-only)", isOn: $store.watchNonCLIClaudeApps)
                .font(NothingType.label(8)).foregroundStyle(p.textPrimary).toggleStyle(.checkbox)

            Toggle(isOn: Binding(
                get: { store.selectedTTSModel.contains("Kokoro") },
                set: { enabled in
                    store.selectedTTSModel = enabled ? "Kokoro-82M (int8)" : "Apple Neural (Built-in)"
                }
            )) {
                Text("Use Kokoro local voice — Downloads the Kokoro voice and Python packages (~350 MB) the first time")
                    .font(NothingType.label(8))
                    .foregroundStyle(p.textPrimary)
            }
            .toggleStyle(.checkbox)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
    }

    private var mcpAndUninstallAdvancedCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("CLI, MCP & UNINSTALL")
                .font(NothingType.label(9, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(p.textSecondary)
            Text("MCP runs locally via `\(Brand.cliName) mcp` over stdio. Zsh hook notifies you when long terminal commands finish.")
                .font(NothingType.label(8))
                .foregroundStyle(p.textSecondary)

            HStack(spacing: 8) {
                Button(store.isZshHookInstalled ? "ZSH HOOK ✓" : "ADD ZSH HOOK") {
                    store.toggleZshLongCommandHook(enable: !store.isZshHookInstalled)
                }
                .font(NothingType.label(8, weight: .bold))
                .foregroundStyle(store.isZshHookInstalled ? p.success : p.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                .buttonStyle(.plain)

                Spacer()

                if confirmingUninstall {
                    Button("KEEP DATA") {
                        confirmingUninstall = false
                        store.uninstallEarshotFromApp(deleteData: false)
                    }
                    .font(NothingType.label(8, weight: .bold))
                    .foregroundStyle(p.textDisplay)
                    .buttonStyle(.plain)

                    Button("DELETE KEYS TOO") {
                        confirmingUninstall = false
                        store.uninstallEarshotFromApp(deleteData: true)
                    }
                    .font(NothingType.label(8, weight: .bold))
                    .foregroundStyle(p.accent)
                    .buttonStyle(.plain)

                    Button("CANCEL") { confirmingUninstall = false }
                        .font(NothingType.label(8, weight: .bold))
                        .foregroundStyle(p.textSecondary)
                        .buttonStyle(.plain)
                } else {
                    Button("UNINSTALL \(Brand.appName.uppercased())…") {
                        confirmingUninstall = true
                    }
                    .font(NothingType.label(8, weight: .bold))
                    .foregroundStyle(p.accent)
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
    }

    // MARK: - Health (Part D5: 10 green/red rows with Fix buttons)

    private var healthChecksCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("HEALTH CHECK (10 CHECKS)")
                    .font(NothingType.label(9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(p.textSecondary)
                Spacer()
                Button("REFRESH") { store.refreshHealthChecks() }
                    .font(NothingType.label(8, weight: .bold))
                    .foregroundStyle(p.interactive)
                    .buttonStyle(.plain)
            }

            ForEach(store.healthChecks) { item in
                HStack(spacing: 8) {
                    Circle()
                        .fill(item.status == .ok ? p.success : (item.status == .fix ? p.accent : p.textDisabled))
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title)
                            .font(NothingType.body(11))
                            .foregroundStyle(p.textPrimary)
                        Text(item.detail)
                            .font(NothingType.label(8))
                            .foregroundStyle(p.textSecondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    if let label = item.fixLabel, let actionID = item.fixActionID {
                        Button(label) { store.runHealthFix(actionID) }
                            .font(NothingType.label(8, weight: .bold))
                            .foregroundStyle(p.textDisplay)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                            .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
    }
}
