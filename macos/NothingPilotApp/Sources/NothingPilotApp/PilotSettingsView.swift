import SwiftUI
import AgentBridge
import AudioEngine

/// Nothing Design System v3.0 Settings view split into 4 focused tabs: Tools, Audio, Network, Health.
public struct PilotSettingsView: View {
    public enum SectionTab: String, CaseIterable {
        case tools = "TOOLS"
        case audio = "AUDIO"
        case network = "NETWORK"
        case health = "HEALTH"
    }

    @Bindable var store: PilotStore
    let p: NothingPalette
    @State private var selectedSection: SectionTab = .tools
    @State private var confirmingUninstall = false
    @State private var expandedHarnessID: String? = nil
    @State private var addingRuleForHarnessID: String? = nil
    @State private var draftToolPattern: String = "Bash"
    @State private var draftMatchPattern: String = ""
    @State private var draftActionChoice: String = "auto_allow"

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 20) {
                ForEach(SectionTab.allCases, id: \.self) { tab in
                    Button {
                        selectedSection = tab
                        if tab == .health { store.refreshHealthChecks() }
                    } label: {
                        VStack(spacing: 6) {
                            Text(tab.rawValue)
                                .font(NothingType.label(10, weight: selectedSection == tab ? .bold : .regular))
                                .tracking(1.1)
                                .foregroundStyle(selectedSection == tab ? p.textDisplay : p.textDisabled)
                            Rectangle()
                                .fill(selectedSection == tab ? p.textDisplay : Color.clear)
                                .frame(height: 1.5)
                        }
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .overlay(Rectangle().fill(p.border).frame(height: 1), alignment: .bottom)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    switch selectedSection {
                    case .tools:
                        agentsBasicCard
                        alertsBasicCard
                        updatesCard
                    case .audio:
                        earbudsBasicCard
                        audioAndHardwareAdvancedCard
                    case .network:
                        phoneBasicCard
                        networkAndTailscaleAdvancedCard
                        shortcutsAndPushAdvancedCard
                    case .health:
                        healthChecksCard
                        mcpAndUninstallAdvancedCard
                        aboutCard
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
            }
        }
    }

    // MARK: - Basic Settings: Universal Per-Harness Control Deck

    private static let harnessCatalog: [(policyID: String, cliKey: String?, label: String)] = [
        ("claude-code", "claude", "Claude Code"),
        ("cursor", "cursor", "Cursor"),
        ("codex", "codex", "Codex CLI"),
        ("gemini-cli", "gemini", "Gemini CLI"),
        ("opencode", "opencode", "OpenCode"),
        ("windsurf", "windsurf", "Windsurf"),
        ("zed", "zed", "Zed"),
        ("t3code", "t3code", "T3 Code"),
        ("cline", "cline", "Cline / Roo"),
        ("mcp-proxy", nil, "MCP Proxy"),
    ]

    private var agentsBasicCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("CONNECTED TOOLS & RULES")
                    .font(NothingType.label(10, weight: .bold))
                    .tracking(1.1)
                    .foregroundStyle(p.textSecondary)
                Spacer()
                Button("CONNECT ALL") {
                    store.installCLISymlink()
                    store.installAgentHooks(agent: "all")
                }
                .font(NothingType.label(9, weight: .bold))
                .tracking(0.9)
                .foregroundStyle(p.black)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(Capsule().fill(p.textDisplay))
                .buttonStyle(.plain)
            }

            VStack(spacing: 6) {
                ForEach(Self.harnessCatalog, id: \.policyID) { entry in
                    harnessPolicyRow(entry: entry)
                }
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
        .onAppear { store.refreshAgentHookStatuses() }
    }

    private func harnessPolicyRow(entry: (policyID: String, cliKey: String?, label: String)) -> some View {
        let pol = store.harnessPolicies.first(where: { $0.harnessID == entry.policyID })
            ?? HarnessPolicy(harnessID: entry.policyID, displayName: entry.label)
        let isConnected = entry.cliKey.map { store.installedAgentStatuses[$0] == true } ?? true
        let isExpanded = expandedHarnessID == entry.policyID

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let cliKey = entry.cliKey {
                    Button {
                        store.installAgentHooks(agent: cliKey)
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(isConnected ? p.success : p.textDisabled)
                                .frame(width: 6, height: 6)
                            Text(entry.label)
                                .font(NothingType.body(11, weight: .medium))
                                .foregroundStyle(p.textPrimary)
                        }
                    }
                    .buttonStyle(.plain)
                } else {
                    HStack(spacing: 4) {
                        Circle().fill(p.interactive).frame(width: 6, height: 6)
                        Text(entry.label)
                            .font(NothingType.body(11, weight: .medium))
                            .foregroundStyle(p.textPrimary)
                    }
                }

                if !pol.rules.isEmpty {
                    Text("\(pol.rules.count)R")
                        .font(NothingType.label(8, weight: .bold))
                        .foregroundStyle(p.interactive)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .overlay(Capsule().stroke(p.interactive.opacity(0.5), lineWidth: 1))
                }

                Spacer()

                // Compact 3-state mode switcher: GATE | WATCH | OFF
                HStack(spacing: 2) {
                    ForEach(HarnessMode.allCases, id: \.self) { mode in
                        Button(mode.label) {
                            store.setHarnessMode(entry.policyID, mode: mode)
                        }
                        .font(NothingType.label(7, weight: .bold))
                        .foregroundStyle(pol.mode == mode ? p.black : p.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(pol.mode == mode ? p.textDisplay : Color.clear))
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Capsule().fill(p.black))
                .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))

                Button(isExpanded ? "RULES ▴" : "RULES ▾") {
                    expandedHarnessID = isExpanded ? nil : entry.policyID
                }
                .font(NothingType.label(8, weight: .bold))
                .foregroundStyle(isExpanded ? p.textDisplay : p.textSecondary)
                .buttonStyle(.plain)
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    // Preset pills
                    HStack(spacing: 4) {
                        ForEach([HarnessPreset.strict, .balanced, .handsFreeSafe], id: \.self) { preset in
                            Button(preset.label) {
                                store.setHarnessPreset(entry.policyID, preset: preset)
                            }
                            .font(NothingType.label(7, weight: .bold))
                            .foregroundStyle(pol.preset == preset ? p.black : p.textSecondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(pol.preset == preset ? p.textDisplay : Color.clear))
                            .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                            .buttonStyle(.plain)
                        }
                        Spacer()
                        Button(addingRuleForHarnessID == entry.policyID ? "CANCEL" : "+ RULE") {
                            if addingRuleForHarnessID == entry.policyID {
                                addingRuleForHarnessID = nil
                            } else {
                                draftToolPattern = entry.policyID == "mcp-proxy" ? "mcp:postgres:*" : "Bash"
                                draftMatchPattern = ""
                                draftActionChoice = "auto_allow"
                                addingRuleForHarnessID = entry.policyID
                            }
                        }
                        .font(NothingType.label(8, weight: .bold))
                        .foregroundStyle(p.interactive)
                        .buttonStyle(.plain)
                    }

                    Text(pol.preset.summary)
                        .font(NothingType.label(8))
                        .foregroundStyle(p.textSecondary)

                    // Inline + Add Rule composer
                    if addingRuleForHarnessID == entry.policyID {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                TextField("Tool (Bash, Edit|Write, mcp:* )", text: $draftToolPattern)
                                    .textFieldStyle(.roundedBorder)
                                    .font(NothingType.label(9))
                                TextField("Match/Path (pytest, infra/**)", text: $draftMatchPattern)
                                    .textFieldStyle(.roundedBorder)
                                    .font(NothingType.label(9))
                            }
                            HStack(spacing: 4) {
                                ForEach([
                                    ("auto_allow", "AUTO-ALLOW SAFE"),
                                    ("elevated", "RAISE ELEVATED"),
                                    ("critical", "RAISE CRITICAL"),
                                    ("deny", "DENY")
                                ], id: \.0) { key, title in
                                    Button(title) { draftActionChoice = key }
                                        .font(NothingType.label(7, weight: .bold))
                                        .foregroundStyle(draftActionChoice == key ? Color.white : p.textSecondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(draftActionChoice == key ? (key == "deny" || key == "critical" ? p.accent : p.interactive) : Color.clear))
                                        .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                                        .buttonStyle(.plain)
                                }
                                Spacer()
                                Button("SAVE") {
                                    let isPath = draftMatchPattern.contains("/") || draftMatchPattern.contains("*")
                                    let action: PolicyRuleAction = (draftActionChoice == "auto_allow") ? .autoAllow : (draftActionChoice == "deny" ? .deny : .gate)
                                    let tier: RiskTier? = (draftActionChoice == "elevated") ? .elevated : (draftActionChoice == "critical" ? .critical : nil)
                                    store.addHarnessRule(
                                        harnessID: entry.policyID,
                                        label: "\(draftToolPattern)\(draftMatchPattern.isEmpty ? "" : " · \(draftMatchPattern)")",
                                        toolPattern: draftToolPattern,
                                        commandPattern: isPath ? nil : draftMatchPattern,
                                        pathGlob: isPath ? draftMatchPattern : nil,
                                        mcpServer: nil,
                                        action: action,
                                        overrideTier: tier
                                    )
                                    addingRuleForHarnessID = nil
                                }
                                .font(NothingType.label(8, weight: .bold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(p.success))
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(p.black))
                    }

                    // Existing custom rules
                    ForEach(pol.rules) { rule in
                        HStack(spacing: 6) {
                            Text(rule.overrideTier?.displayBadge ?? rule.action.label)
                                .font(NothingType.label(7, weight: .bold))
                                .foregroundStyle(rule.action == .deny || rule.overrideTier == .critical ? p.accent : (rule.action == .autoAllow ? p.success : p.textDisplay))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                            Text(rule.label)
                                .font(NothingType.label(8))
                                .foregroundStyle(p.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Button("×") {
                                store.removeHarnessRule(harnessID: entry.policyID, ruleID: rule.id)
                            }
                            .font(NothingType.label(10, weight: .bold))
                            .foregroundStyle(p.textSecondary)
                            .buttonStyle(.plain)
                        }
                    }

                    Text("Safety floor active: Elevated & Critical actions always require your screen.")
                        .font(NothingType.label(7))
                        .foregroundStyle(p.textDisabled)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(p.black.opacity(0.6)))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(p.black.opacity(0.35)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: 1))
    }

    private var earbudsBasicCard: some View {
        let caps = store.activeHeadphoneCapabilities
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("EARBUDS & HEADPHONES")
                    .font(NothingType.label(9, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(p.textSecondary)
                Spacer()
                Text(caps.brand.rawValue)
                    .font(NothingType.label(7, weight: .bold))
                    .foregroundStyle(p.interactive)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .overlay(Capsule().stroke(p.interactive.opacity(0.5), lineWidth: 1))
            }
            Text(store.headphoneCapabilityLine)
                .font(NothingType.body(11))
                .foregroundStyle(p.textDisplay)
            Text("Safe steps: double-tap Next to approve (3s undo), Previous to deny, Play/Pause to repeat. Elevated and Critical steps always need your screen.")
                .font(NothingType.label(8))
                .foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if caps.supportsHeadGestures {
                Toggle("AirPods Head Gestures (Nod = approve Safe only, Shake = deny)", isOn: $store.airPodsHeadGesturesEnabled)
                    .font(NothingType.label(8))
                    .foregroundStyle(p.textPrimary)
                    .toggleStyle(.checkbox)
            }

            Text("Voice: \(store.bestAppleVoiceLabel) · Core ML Neural Engine pack optional (0 MB bundled)")
                .font(NothingType.label(8))
                .foregroundStyle(p.textSecondary)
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
                        .foregroundStyle(store.appearanceMode == mode ? p.black : p.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(store.appearanceMode == mode ? p.textDisplay : Color.clear))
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
                        .foregroundStyle(store.updateChannel == ch ? p.black : p.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(store.updateChannel == ch ? p.textDisplay : Color.clear))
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
                        .foregroundStyle(store.networkTrustInfo.trust == level ? p.black : p.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(store.networkTrustInfo.trust == level ? p.textDisplay : Color.clear))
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

            Divider().overlay(p.border)

            Text("LOCAL LAN HTTPS (CONSTRAINED CA — NO TAILSCALE NEEDED)")
                .font(NothingType.label(8, weight: .bold))
                .foregroundStyle(p.textSecondary)
            Text("Generates a local CA name-constrained strictly to .local & private LAN IPs — mathematically cannot sign public websites.")
                .font(NothingType.label(8))
                .foregroundStyle(p.textSecondary)
            HStack(spacing: 8) {
                Button(store.localLANHTTPSBundle != nil ? "LOCAL CA READY ✓" : "ENABLE LOCAL LAN HTTPS") {
                    store.enableLocalLANHTTPS()
                }
                .font(NothingType.label(8, weight: .bold))
                .foregroundStyle(store.localLANHTTPSBundle != nil ? p.success : p.textDisplay)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .overlay(Capsule().stroke(store.localLANHTTPSBundle != nil ? p.success.opacity(0.6) : p.borderVisible, lineWidth: 1))
                .buttonStyle(.plain)

                if store.localLANHTTPSBundle != nil {
                    Button("COPY iPHONE PROFILE (.mobileconfig)") {
                        store.copyLocalCAProfileURL()
                    }
                    .font(NothingType.label(8, weight: .bold))
                    .foregroundStyle(p.interactive)
                    .buttonStyle(.plain)
                }
            }
            if let lanMsg = store.localLANHTTPSMessage {
                Text(lanMsg)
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
            Text("MCP runs locally via `\(Brand.cliName) mcp` over stdio. Wrap any other MCP server with `\(Brand.cliName) mcp-proxy` to gate individual MCP tools in T3 Code, OpenCode, Zed, Windsurf, or Cline.")
                .font(NothingType.label(8))
                .foregroundStyle(p.textSecondary)

            HStack(spacing: 8) {
                Button("COPY MCP-PROXY TEMPLATE") {
                    store.copyMCPProxyTemplate()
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
