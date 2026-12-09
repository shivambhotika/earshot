import SwiftUI
import AgentBridge
import AudioEngine

/// Compact, human-friendly Settings built on Nothing Design System v3.0.
/// Progressive disclosure keeps common controls effortless while preserving every power feature.
public struct PilotSettingsView: View {
    public enum SectionTab: String, CaseIterable {
        case tools = "TOOLS"
        case audio = "AUDIO"
        case network = "PHONE"
        case health = "HEALTH"
    }

    @Bindable var store: PilotStore
    let p: NothingPalette
    @State private var selectedSection: SectionTab = .tools
    @State private var showAllTools = false
    @State private var showAdvancedAudio = false
    @State private var showAdvancedNetwork = false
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
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .overlay(Rectangle().fill(p.border).frame(height: 1), alignment: .bottom)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 22) {
                    switch selectedSection {
                    case .tools:
                        toolsSection
                        generalSection
                    case .audio:
                        audioSection
                    case .network:
                        phoneAndNetworkSection
                    case .health:
                        permissionsSection
                        recentActivitySection
                        healthSection
                        updatesAndAboutSection
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
        }
    }

    // MARK: - Section 1: Tools & General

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

    private var toolsSection: some View {
        let connectedEntries = Self.harnessCatalog.filter { entry in
            guard let cliKey = entry.cliKey else { return false }
            return store.installedAgentStatuses[cliKey] == true
        }
        let visibleEntries = (showAllTools || connectedEntries.isEmpty) ? Self.harnessCatalog : connectedEntries
        let hiddenCount = Self.harnessCatalog.count - visibleEntries.count

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionHeader("CONNECTED TOOLS")
                Spacer()
                Button("CONNECT ALL") {
                    store.installCLISymlink()
                    store.installAgentHooks(agent: "all")
                    store.refreshAgentHookStatuses()
                }
                .font(NothingType.label(9, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(p.black)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(p.textDisplay))
                .buttonStyle(.plain)
            }

            VStack(spacing: 0) {
                Rectangle().fill(p.border).frame(height: 1)
                ForEach(visibleEntries, id: \.policyID) { entry in
                    harnessRow(entry: entry)
                    Rectangle().fill(p.border).frame(height: 1)
                }
            }

            if hiddenCount > 0 {
                Button("Show \(hiddenCount) more tools & MCP proxy") {
                    showAllTools = true
                }
                .font(NothingType.body(12))
                .foregroundStyle(p.interactive)
                .buttonStyle(.plain)
            } else if showAllTools && !connectedEntries.isEmpty {
                Button("Show connected only") {
                    showAllTools = false
                }
                .font(NothingType.body(12))
                .foregroundStyle(p.textSecondary)
                .buttonStyle(.plain)
            }

            if let msg = store.claudeHookSetupMessage ?? store.cliInstallMessage {
                Text(msg)
                    .font(NothingType.label(9))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(2)
            }
        }
        .onAppear { store.refreshAgentHookStatuses() }
    }

    private func harnessRow(entry: (policyID: String, cliKey: String?, label: String)) -> some View {
        let pol = store.harnessPolicies.first(where: { $0.harnessID == entry.policyID })
            ?? HarnessPolicy(harnessID: entry.policyID, displayName: entry.label)
        let isConnected = entry.cliKey.map { store.installedAgentStatuses[$0] == true } ?? true
        let isExpanded = expandedHarnessID == entry.policyID

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    if let cliKey = entry.cliKey {
                        store.installCLISymlink()
                        store.installAgentHooks(agent: cliKey)
                        store.refreshAgentHookStatuses()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(isConnected ? p.success : p.textDisabled)
                            .frame(width: 6, height: 6)
                        Text(entry.label)
                            .font(NothingType.body(12, weight: .medium))
                            .foregroundStyle(p.textPrimary)
                    }
                }
                .buttonStyle(.plain)

                if !pol.rules.isEmpty {
                    Text("\(pol.rules.count)")
                        .font(NothingType.label(8, weight: .bold))
                        .foregroundStyle(p.textSecondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                }

                Spacer()

                if isConnected {
                    HStack(spacing: 2) {
                        ForEach(HarnessMode.allCases, id: \.self) { mode in
                            Button(mode.label) {
                                store.setHarnessMode(entry.policyID, mode: mode)
                            }
                            .font(NothingType.label(8, weight: .bold))
                            .foregroundStyle(pol.mode == mode ? p.black : p.textSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(pol.mode == mode ? p.textDisplay : Color.clear))
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(2)
                    .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))

                    Button(isExpanded ? "Hide" : "Rules") {
                        expandedHarnessID = isExpanded ? nil : entry.policyID
                    }
                    .font(NothingType.body(11))
                    .foregroundStyle(isExpanded ? p.textDisplay : p.textSecondary)
                    .buttonStyle(.plain)
                } else if let cliKey = entry.cliKey {
                    Button("CONNECT") {
                        store.installCLISymlink()
                        store.installAgentHooks(agent: cliKey)
                        store.refreshAgentHookStatuses()
                    }
                    .font(NothingType.label(8, weight: .bold))
                    .foregroundStyle(p.textDisplay)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                    .buttonStyle(.plain)
                }
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        ForEach([HarnessPreset.strict, .balanced, .handsFreeSafe], id: \.self) { preset in
                            Button(preset.label) {
                                store.setHarnessPreset(entry.policyID, preset: preset)
                            }
                            .font(NothingType.label(8, weight: .bold))
                            .foregroundStyle(pol.preset == preset ? p.black : p.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(pol.preset == preset ? p.textDisplay : Color.clear))
                            .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                            .buttonStyle(.plain)
                        }
                        Spacer()
                        Button(addingRuleForHarnessID == entry.policyID ? "Cancel" : "+ Add rule") {
                            if addingRuleForHarnessID == entry.policyID {
                                addingRuleForHarnessID = nil
                            } else {
                                draftToolPattern = entry.policyID == "mcp-proxy" ? "mcp:postgres:*" : "Bash"
                                draftMatchPattern = ""
                                draftActionChoice = "auto_allow"
                                addingRuleForHarnessID = entry.policyID
                            }
                        }
                        .font(NothingType.body(11))
                        .foregroundStyle(p.interactive)
                        .buttonStyle(.plain)
                    }

                    Text(pol.preset.summary)
                        .font(NothingType.body(11))
                        .foregroundStyle(p.textSecondary)

                    if addingRuleForHarnessID == entry.policyID {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                TextField("Tool (Bash, Edit, mcp:*)", text: $draftToolPattern)
                                    .textFieldStyle(.roundedBorder)
                                    .font(NothingType.body(11))
                                TextField("Match (pytest, infra/**)", text: $draftMatchPattern)
                                    .textFieldStyle(.roundedBorder)
                                    .font(NothingType.body(11))
                            }
                            HStack(spacing: 4) {
                                ForEach([
                                    ("auto_allow", "AUTO-ALLOW"),
                                    ("elevated", "ELEVATED"),
                                    ("critical", "CRITICAL"),
                                    ("deny", "DENY")
                                ], id: \.0) { key, title in
                                    Button(title) { draftActionChoice = key }
                                        .font(NothingType.label(8, weight: .bold))
                                        .foregroundStyle(draftActionChoice == key ? (key == "deny" || key == "critical" ? Color.white : p.black) : p.textSecondary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(draftActionChoice == key ? (key == "deny" || key == "critical" ? p.accent : p.textDisplay) : Color.clear))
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
                                .foregroundStyle(p.black)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(p.textDisplay))
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(8)
                        .background(p.surface)
                        .overlay(Rectangle().stroke(p.borderVisible, lineWidth: 1))
                    }

                    ForEach(pol.rules) { rule in
                        HStack(spacing: 8) {
                            Text(rule.overrideTier?.displayBadge ?? rule.action.label)
                                .font(NothingType.label(8, weight: .bold))
                                .foregroundStyle(rule.action == .deny || rule.overrideTier == .critical ? p.accent : (rule.action == .autoAllow ? p.success : p.textDisplay))
                            Text(rule.label)
                                .font(NothingType.body(11))
                                .foregroundStyle(p.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Button("×") {
                                store.removeHarnessRule(harnessID: entry.policyID, ruleID: rule.id)
                            }
                            .font(NothingType.body(13))
                            .foregroundStyle(p.textSecondary)
                            .buttonStyle(.plain)
                        }
                    }

                    Text("Elevated & Critical actions always require your Mac screen.")
                        .font(NothingType.body(11))
                        .foregroundStyle(p.textDisabled)
                }
                .padding(.leading, 14)
                .padding(.bottom, 6)
            }
        }
        .padding(.vertical, 9)
    }

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("GENERAL")
            VStack(spacing: 0) {
                Rectangle().fill(p.border).frame(height: 1)
                HStack {
                    Text("Appearance")
                        .font(NothingType.body(12))
                        .foregroundStyle(p.textPrimary)
                    Spacer()
                    ForEach(AppAppearanceMode.allCases) { mode in
                        Button(mode.rawValue) { store.appearanceMode = mode }
                            .font(NothingType.label(8, weight: .bold))
                            .foregroundStyle(store.appearanceMode == mode ? p.black : p.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(store.appearanceMode == mode ? p.textDisplay : Color.clear))
                            .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                            .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 9)
                Rectangle().fill(p.border).frame(height: 1)

                switchRow("Launch Earshot at login", isOn: $store.launchAtLoginEnabled)
                Rectangle().fill(p.border).frame(height: 1)

                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text("Keep Mac awake while agents work")
                                .font(NothingType.body(12))
                                .foregroundStyle(p.textPrimary)
                            if store.isKeepingMacAwake {
                                Text("AWAKE")
                                    .font(NothingType.label(8, weight: .bold))
                                    .foregroundStyle(p.success)
                            }
                        }
                        Text("Releases automatically when all agents go idle.")
                            .font(NothingType.body(11))
                            .foregroundStyle(p.textDisabled)
                    }
                    Spacer()
                    Toggle("", isOn: $store.keepAwakeWhileAgentsActive)
                        .labelsHidden()
                        .toggleStyle(NothingToggleStyle(palette: p))
                }
                .padding(.vertical, 8)
                Rectangle().fill(p.border).frame(height: 1)

                switchRow("Trackpad haptics on approve & deny", isOn: $store.hapticsEnabled)
                Rectangle().fill(p.border).frame(height: 1)

                switchRow("Presentation mode (pause alerts & redact paths)", isOn: $store.presentationModeEnabled)
                Rectangle().fill(p.border).frame(height: 1)

                switchRow("Auto-hide notch when idle", isOn: $store.autoHideNotch)
                Rectangle().fill(p.border).frame(height: 1)

                switchRow("Require Touch ID for Critical approvals", isOn: $store.touchIDForCriticalEnabled)
                Rectangle().fill(p.border).frame(height: 1)
            }
        }
    }

    // MARK: - Section 2: Audio & Earbuds

    private var audioSection: some View {
        let caps = store.activeHeadphoneCapabilities
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    sectionHeader("EARBUDS & VOICE")
                    Spacer()
                    Text(caps.brand.rawValue.uppercased())
                        .font(NothingType.label(9, weight: .bold))
                        .foregroundStyle(p.textSecondary)
                }

                Text(store.headphoneCapabilityLine)
                    .font(NothingType.body(13, weight: .medium))
                    .foregroundStyle(p.textDisplay)
                Text("Double-tap Next to approve safe steps (3s undo), Previous to deny. Voice: \(store.bestAppleVoiceLabel).")
                    .font(NothingType.body(12))
                    .foregroundStyle(p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 0) {
                Rectangle().fill(p.border).frame(height: 1)
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text("Auto-silence voice during calls")
                                .font(NothingType.body(12))
                                .foregroundStyle(p.textPrimary)
                            if store.isCallDetectedActive {
                                Text("CALL ACTIVE")
                                    .font(NothingType.label(8, weight: .bold))
                                    .foregroundStyle(p.warning)
                            }
                        }
                        Text("Switches to silent visual notch on Zoom, Meet, or FaceTime.")
                            .font(NothingType.body(11))
                            .foregroundStyle(p.textDisabled)
                    }
                    Spacer()
                    Toggle("", isOn: $store.autoSilenceDuringCalls)
                        .labelsHidden()
                        .toggleStyle(NothingToggleStyle(palette: p))
                }
                .padding(.vertical, 8)
                Rectangle().fill(p.border).frame(height: 1)

                if caps.supportsHeadGestures {
                    switchRow("AirPods head gestures (Nod = approve Safe, Shake = deny)", isOn: $store.airPodsHeadGesturesEnabled)
                    Rectangle().fill(p.border).frame(height: 1)
                }
                switchRow("Keep Mac microphone (prevents muffled Bluetooth audio)", isOn: $store.micLockEnabled)
                Rectangle().fill(p.border).frame(height: 1)
            }

            Button(showAdvancedAudio ? "Hide advanced audio" : "Advanced audio options") {
                showAdvancedAudio.toggle()
            }
            .font(NothingType.body(12))
            .foregroundStyle(p.interactive)
            .buttonStyle(.plain)

            if showAdvancedAudio {
                VStack(spacing: 0) {
                    Rectangle().fill(p.border).frame(height: 1)
                    switchRow("Nothing / CMF ANC shoulder tap on risky actions", isOn: $store.physicalANCTapEnabled)
                    Rectangle().fill(p.border).frame(height: 1)
                    switchRow("Route all alerts to Phone Companion (Away mode)", isOn: $store.forcePhoneMode)
                    Rectangle().fill(p.border).frame(height: 1)
                    switchRow("Gate non-terminal Claude apps too", isOn: $store.watchNonCLIClaudeApps)
                    Rectangle().fill(p.border).frame(height: 1)
                    switchRow("Use Kokoro local voice (~350 MB download)", isOn: Binding(
                        get: { store.selectedTTSModel.contains("Kokoro") },
                        set: { enabled in
                            store.selectedTTSModel = enabled ? "Kokoro-82M (int8)" : "Apple Neural (Built-in)"
                        }
                    ))
                    Rectangle().fill(p.border).frame(height: 1)
                }
            }
        }
    }

    // MARK: - Section 3: Phone & Network

    private var phoneAndNetworkSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    sectionHeader("PAIRED PHONES")
                    Spacer()
                    Button("PAIR PHONE") { store.openPairingView() }
                        .font(NothingType.label(9, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(p.black)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(p.textDisplay))
                        .buttonStyle(.plain)
                }

                if store.pairedDevices.isEmpty {
                    Text("No phone paired yet. Optional — pair your phone to approve safe commands when you step away.")
                        .font(NothingType.body(12))
                        .foregroundStyle(p.textSecondary)
                } else {
                    VStack(spacing: 0) {
                        Rectangle().fill(p.border).frame(height: 1)
                        ForEach(store.pairedDevices) { dev in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(dev.name)
                                        .font(NothingType.body(12, weight: .medium))
                                        .foregroundStyle(p.textPrimary)
                                    Text("\(dev.platform.capitalized) · \(dev.approvalCeiling.displayBadge) · \(RelativeDateTimeFormatter().localizedString(for: dev.lastSeenAt, relativeTo: Date()))")
                                        .font(NothingType.body(11))
                                        .foregroundStyle(p.textSecondary)
                                }
                                Spacer()
                                if dev.approvalCeiling == .full {
                                    Button("Lower to Safe") { store.lowerPairedDeviceCeiling(id: dev.id) }
                                        .font(NothingType.body(11))
                                        .foregroundStyle(p.textSecondary)
                                        .buttonStyle(.plain)
                                        .padding(.trailing, 8)
                                }
                                Button("Remove") { store.removePairedDevice(id: dev.id) }
                                    .font(NothingType.body(11))
                                    .foregroundStyle(p.accent)
                                    .buttonStyle(.plain)
                            }
                            .padding(.vertical, 9)
                            Rectangle().fill(p.border).frame(height: 1)
                        }
                    }
                }
            }

            Button(showAdvancedNetwork ? "Hide advanced network & HTTPS" : "Advanced network, HTTPS & Shortcuts") {
                showAdvancedNetwork.toggle()
            }
            .font(NothingType.body(12))
            .foregroundStyle(p.interactive)
            .buttonStyle(.plain)

            if showAdvancedNetwork {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Network trust")
                            .font(NothingType.body(12))
                            .foregroundStyle(p.textPrimary)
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

                    switchRow("Advertise on local Wi-Fi (Bonjour)", isOn: Binding(
                        get: { store.advertiseOnCurrentNetwork },
                        set: { store.setAdvertiseOnCurrentNetwork($0) }
                    ))

                    HStack(spacing: 10) {
                        Button(store.localLANHTTPSBundle != nil ? "LOCAL LAN HTTPS ✓" : "ENABLE LOCAL LAN HTTPS") {
                            store.enableLocalLANHTTPS()
                        }
                        .font(NothingType.label(9, weight: .bold))
                        .foregroundStyle(store.localLANHTTPSBundle != nil ? p.success : p.textDisplay)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .overlay(Capsule().stroke(store.localLANHTTPSBundle != nil ? p.success.opacity(0.6) : p.borderVisible, lineWidth: 1))
                        .buttonStyle(.plain)

                        if store.localLANHTTPSBundle != nil {
                            Button("Copy iPhone profile") { store.copyLocalCAProfileURL() }
                                .font(NothingType.body(11))
                                .foregroundStyle(p.interactive)
                                .buttonStyle(.plain)
                        }
                    }

                    HStack(spacing: 10) {
                        Button(store.tailscaleServeActive ? "TAILSCALE HTTPS ✓" : "ENABLE TAILSCALE HTTPS") {
                            store.enableTailscaleHTTPS()
                        }
                        .font(NothingType.label(9, weight: .bold))
                        .foregroundStyle(store.tailscaleServeActive ? p.success : p.textDisplay)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .overlay(Capsule().stroke(store.tailscaleServeActive ? p.success.opacity(0.6) : p.borderVisible, lineWidth: 1))
                        .buttonStyle(.plain)

                        Button("Copy iOS Shortcut") { store.copyShortcutApproveSafeCommand() }
                            .font(NothingType.body(11))
                            .foregroundStyle(p.interactive)
                            .buttonStyle(.plain)
                    }

                    if let msg = store.localLANHTTPSMessage ?? store.tailscaleServeMessage {
                        Text(msg)
                            .font(NothingType.body(11))
                            .foregroundStyle(p.textSecondary)
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    // MARK: - Section 4: Permissions, Activity, Health & Updates

    private var permissionsSection: some View {
        let rows = MacPermissionsHelper.currentRows()
        return VStack(alignment: .leading, spacing: 10) {
            sectionHeader("MACOS PERMISSIONS")
            VStack(spacing: 0) {
                Rectangle().fill(p.border).frame(height: 1)
                ForEach(rows) { row in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(row.granted == true ? p.success : (row.granted == false ? p.accent : p.textDisabled))
                            .frame(width: 6, height: 6)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.title)
                                .font(NothingType.body(12, weight: .medium))
                                .foregroundStyle(p.textPrimary)
                            Text(row.subtitle)
                                .font(NothingType.body(11))
                                .foregroundStyle(p.textSecondary)
                        }
                        Spacer()
                        if row.granted == true {
                            Text("GRANTED")
                                .font(NothingType.label(8, weight: .bold))
                                .foregroundStyle(p.success)
                        } else {
                            Button("Open Settings") {
                                MacPermissionsHelper.openSettings(row.settingsURL)
                            }
                            .font(NothingType.body(11))
                            .foregroundStyle(p.interactive)
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 8)
                    Rectangle().fill(p.border).frame(height: 1)
                }
            }
        }
    }

    @ObservedObject private var afterMeeting = AfterMeetingController.shared
    @ObservedObject private var usage = UsageController.shared
    @ObservedObject private var aware = MacAwarenessController.shared

    private var macAwarenessSettingsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionHeader("MAC AWARENESS")
                Spacer()
                Button("Test alerts") { aware.fireTestAlert() }
                    .font(NothingType.body(11))
                    .foregroundStyle(p.interactive)
                    .buttonStyle(.plain)
            }
            Text("Earshot watches your battery, lid, earbuds and screen so agents don't stall without you knowing. It never changes your Mac's settings.")
                .font(NothingType.body(12))
                .foregroundStyle(p.textSecondary)

            switchRow("Mac awareness (master)", isOn: $aware.config.masterEnabled)
            if aware.config.masterEnabled {
                switchRow("Keep Mac awake while agents work", isOn: $aware.config.smartKeepAwake)
                switchRow("Lid closed / sleep recovery", isOn: $aware.config.lidClosed)
                switchRow("Battery saver at 20% & unplugged", isOn: $aware.config.batterySaver)
                switchRow("Thermal & Low Power Mode", isOn: $aware.config.thermalAndLPM)
                switchRow("Earbuds dying or switched", isOn: $aware.config.earbudsDying)
                switchRow("Go quiet when the camera is on", isOn: $aware.config.cameraQuiet)
                switchRow("Mac restarted mid-task recovery", isOn: $aware.config.restartRecovery)
                HStack {
                    Text("Remind me after")
                        .font(NothingType.body(12))
                        .foregroundStyle(p.textPrimary)
                    Spacer()
                    HStack(spacing: 4) {
                        ForEach([(2, "2 min"), (5, "5 min"), (0, "Never")], id: \.0) { mins, label in
                            Button(label) { aware.config.escalationMinutes = mins }
                                .font(NothingType.label(9, weight: .bold))
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(Capsule().fill(aware.config.escalationMinutes == mins ? p.accent : p.surface))
                                .foregroundStyle(aware.config.escalationMinutes == mins ? Color.white : p.textSecondary)
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var usageSettingsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("USAGE (CLAUDE & CODEX)")

            HStack {
                Text("Right side shows")
                    .font(NothingType.body(12))
                    .foregroundStyle(p.textPrimary)
                Spacer()
                HStack(spacing: 4) {
                    ForEach(DormantPillRightMode.allCases, id: \.self) { mode in
                        Button(mode.rawValue) {
                            usage.dormantPillRightMode = mode
                        }
                        .font(NothingType.label(9, weight: .bold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(usage.dormantPillRightMode == mode ? p.accent : p.surface))
                        .foregroundStyle(usage.dormantPillRightMode == mode ? Color.white : p.textSecondary)
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Claude Code statusLine")
                        .font(NothingType.body(12))
                        .foregroundStyle(p.textPrimary)
                    Text(statuslineSubtitle)
                        .font(NothingType.body(10))
                        .foregroundStyle(p.textSecondary)
                }
                Spacer()
                switch usage.statuslineState {
                case .notInstalled:
                    Button("Show Claude usage") { usage.installClaudeStatusline(wrapExisting: false) }
                        .font(NothingType.body(11)).foregroundStyle(p.interactive).buttonStyle(.plain)
                case .existingThirdParty:
                    Button("Wrap existing") { usage.installClaudeStatusline(wrapExisting: true) }
                        .font(NothingType.body(11)).foregroundStyle(p.interactive).buttonStyle(.plain)
                case .installedDirect, .installedWrapped:
                    Button("Turn off & restore") { usage.uninstallClaudeStatusline() }
                        .font(NothingType.body(11)).foregroundStyle(p.accent).buttonStyle(.plain)
                }
            }

            if let msg = usage.setupStatusMessage {
                Text(msg).font(NothingType.body(10)).foregroundStyle(p.textSecondary)
            }

            switchRow("Ping when rate limit resets", isOn: $usage.resetPingEnabled)

            Text("Local only — zero network calls, zero message text. Cursor & Gemini usage: not available.")
                .font(NothingType.body(10))
                .foregroundStyle(p.textDisabled)
        }
        .onAppear { usage.refreshStatuslineState() }
    }

    private var statuslineSubtitle: String {
        switch usage.statuslineState {
        case .notInstalled: return "Not enabled · backs up ~/.claude/settings.json first"
        case .installedDirect: return "Active · prints 5h / wk / ctx in Claude Code"
        case .installedWrapped: return "Wrap mode · preserves your custom statusLine output"
        case .existingThirdParty(let cmd): return "Existing statusLine detected (\(cmd.prefix(32)))"
        }
    }

    private var afterMeetingAndNotesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("AFTER THE MEETING (BETA)")

            switchRow("After the meeting (beta)", isOn: $afterMeeting.config.enabled)

            if afterMeeting.config.enabled {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Circle().fill(afterMeeting.claudeInstalled ? p.success : p.accent).frame(width: 7, height: 7)
                        Text("Claude Code installed").font(NothingType.body(12)).foregroundStyle(p.textPrimary)
                        Spacer()
                        Button("Check") { afterMeeting.refreshPrerequisites() }
                            .font(NothingType.body(11)).foregroundStyle(p.interactive).buttonStyle(.plain)
                    }
                    HStack {
                        Circle().fill(!afterMeeting.detectedGranolaServers.isEmpty ? p.success : p.accent).frame(width: 7, height: 7)
                        Text(afterMeeting.detectedGranolaServers.isEmpty ? "Granola MCP not connected" : "Granola MCP: \(afterMeeting.detectedGranolaServers.joined(separator: ", "))")
                            .font(NothingType.body(12)).foregroundStyle(p.textPrimary)
                        Spacer()
                        Button("Setup") {
                            if let url = URL(string: GranolaMCPDiscovery.officialDocsURL) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .font(NothingType.body(11)).foregroundStyle(p.interactive).buttonStyle(.plain)
                    }
                    HStack {
                        Circle().fill((afterMeeting.config.defaultRepoPath?.isEmpty == false) ? p.success : p.accent).frame(width: 7, height: 7)
                        Text(afterMeeting.config.defaultRepoPath ?? "No default project folder")
                            .font(NothingType.body(11)).foregroundStyle(p.textSecondary).lineLimit(1)
                        Spacer()
                        Button("Choose…") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            if panel.runModal() == .OK, let url = panel.url {
                                afterMeeting.config.defaultRepoPath = url.path
                            }
                        }
                        .font(NothingType.body(11)).foregroundStyle(p.interactive).buttonStyle(.plain)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))

                Text("Action items from your meetings are sent to Claude (Anthropic) to pick out the coding tasks. Earshot never reads Granola's files directly. Uses your own Granola and Claude Code accounts.")
                    .font(NothingType.body(11))
                    .foregroundStyle(p.textSecondary)

                switchRow("Trigger on calls (5+ min)", isOn: $afterMeeting.config.triggerOnCalls)
                switchRow("Only my tasks", isOn: $afterMeeting.config.onlyMyTasks)
                switchRow("Read tasks aloud", isOn: $afterMeeting.config.readTasksAloud)

                HStack(spacing: 10) {
                    Button("Meeting ended") { afterMeeting.handleMeetingEnded(immediateFirstCheck: true) }
                        .font(NothingType.body(11)).foregroundStyle(p.interactive).buttonStyle(.plain)
                    if let notice = afterMeeting.statusNotice {
                        Text(notice).font(NothingType.body(11)).foregroundStyle(p.textSecondary).lineLimit(1)
                    }
                }
            }

            Rectangle().fill(p.border).frame(height: 1)

            sectionHeader("SESSION NOTES & AWAY CARD")
            switchRow("Save session notes (Markdown)", isOn: $afterMeeting.sessionNoteConfig.enabled)
            if afterMeeting.sessionNoteConfig.enabled {
                HStack {
                    Text(afterMeeting.sessionNoteConfig.folderPath)
                        .font(NothingType.body(11)).foregroundStyle(p.textSecondary).lineLimit(1)
                    Spacer()
                    Button("Folder…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        if panel.runModal() == .OK, let url = panel.url {
                            afterMeeting.sessionNoteConfig.folderPath = url.path
                        }
                    }
                    .font(NothingType.body(11)).foregroundStyle(p.interactive).buttonStyle(.plain)
                }
            }
            switchRow("Include project name on Away Card", isOn: $afterMeeting.awayCardIncludeProjectName)

            HStack(spacing: 12) {
                Button("Copy as Markdown") {
                    afterMeeting.copySessionNoteMarkdown(repoName: store.agentSnapshot.sessions.first?.repoName ?? "workspace")
                }
                .font(NothingType.body(11)).foregroundStyle(p.interactive).buttonStyle(.plain)
                Button("Share Away Card") {
                    afterMeeting.shareAwayCard(projectName: store.agentSnapshot.sessions.first?.repoName)
                }
                .font(NothingType.body(11)).foregroundStyle(p.accent).buttonStyle(.plain)
            }
        }
        .onAppear { afterMeeting.refreshPrerequisites() }
    }

    private var recentActivitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            macAwarenessSettingsSection
            Rectangle().fill(p.border).frame(height: 1).padding(.vertical, 6)
            usageSettingsSection
            Rectangle().fill(p.border).frame(height: 1).padding(.vertical, 6)
            afterMeetingAndNotesSection
            Rectangle().fill(p.border).frame(height: 1).padding(.vertical, 6)
            HStack {
                sectionHeader("WHILE YOU WERE AWAY")
                Spacer()
                if !store.gitCheckpoints.isEmpty {
                    Button("Undo last Git turn") {
                        store.undoLastGitCheckpoint()
                    }
                    .font(NothingType.body(11))
                    .foregroundStyle(p.interactive)
                    .buttonStyle(.plain)
                }
            }

            if store.recentActivityLog.isEmpty {
                Text("Recent approvals and denials will appear here.")
                    .font(NothingType.body(12))
                    .foregroundStyle(p.textSecondary)
            } else {
                VStack(spacing: 0) {
                    Rectangle().fill(p.border).frame(height: 1)
                    ForEach(store.recentActivityLog.prefix(8)) { item in
                        HStack(spacing: 10) {
                            Text(item.outcome)
                                .font(NothingType.label(8, weight: .bold))
                                .foregroundStyle(item.outcome == "DENIED" ? p.accent : p.success)
                                .frame(width: 58, alignment: .leading)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.summary)
                                    .font(NothingType.body(11))
                                    .foregroundStyle(p.textPrimary)
                                    .lineLimit(1)
                                Text("\(item.agentName) · \(item.decidedBy)")
                                    .font(NothingType.body(10))
                                    .foregroundStyle(p.textDisabled)
                            }
                            Spacer()
                            Text(item.timestamp, style: .time)
                                .font(NothingType.label(9))
                                .foregroundStyle(p.textDisabled)
                        }
                        .padding(.vertical, 7)
                        Rectangle().fill(p.border).frame(height: 1)
                    }
                }
            }
        }
    }

    private var healthSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionHeader("SYSTEM HEALTH")
                Spacer()
                Button("Refresh") { store.refreshHealthChecks() }
                    .font(NothingType.body(12))
                    .foregroundStyle(p.interactive)
                    .buttonStyle(.plain)
            }

            VStack(spacing: 0) {
                Rectangle().fill(p.border).frame(height: 1)
                ForEach(store.healthChecks) { item in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(item.status == .ok ? p.success : (item.status == .fix ? p.accent : p.textDisabled))
                            .frame(width: 6, height: 6)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .font(NothingType.body(12, weight: .medium))
                                .foregroundStyle(p.textPrimary)
                            Text(item.detail)
                                .font(NothingType.body(11))
                                .foregroundStyle(p.textSecondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        if let label = item.fixLabel, let actionID = item.fixActionID {
                            Button(label) { store.runHealthFix(actionID) }
                                .font(NothingType.label(8, weight: .bold))
                                .foregroundStyle(p.textDisplay)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 8)
                    Rectangle().fill(p.border).frame(height: 1)
                }
            }
        }
        .onAppear { store.refreshHealthChecks() }
    }

    private var updatesAndAboutSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionHeader("UPDATES · v\(Brand.version)")
                Spacer()
                ForEach(["stable", "beta"], id: \.self) { ch in
                    Button(ch.uppercased()) { store.updateChannel = ch }
                        .font(NothingType.label(8, weight: .bold))
                        .foregroundStyle(store.updateChannel == ch ? p.black : p.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(store.updateChannel == ch ? p.textDisplay : Color.clear))
                        .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                        .buttonStyle(.plain)
                }
                Button("Check") { store.checkForUpdates(silent: false) }
                    .font(NothingType.body(12))
                    .foregroundStyle(p.interactive)
                    .buttonStyle(.plain)
            }

            if let upd = store.availableUpdate {
                HStack(spacing: 10) {
                    Button("INSTALL v\(upd.version) & RELAUNCH") { store.installAvailableUpdate() }
                        .font(NothingType.label(9, weight: .bold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(p.accent))
                        .buttonStyle(.plain)
                    Button("Skip") { store.skipAvailableUpdate() }
                        .font(NothingType.body(12))
                        .foregroundStyle(p.textSecondary)
                        .buttonStyle(.plain)
                }
            }

            if let status = store.updateStatusMessage {
                Text(status)
                    .font(NothingType.body(11))
                    .foregroundStyle(p.textSecondary)
            }

            HStack(spacing: 14) {
                Button("Install CLI") { store.installCLISymlink() }
                    .font(NothingType.body(12))
                    .foregroundStyle(p.textPrimary)
                    .buttonStyle(.plain)
                Button("Copy MCP Proxy") { store.copyMCPProxyTemplate() }
                    .font(NothingType.body(12))
                    .foregroundStyle(p.textPrimary)
                    .buttonStyle(.plain)
                Button(store.isZshHookInstalled ? "Zsh hook ✓" : "Add Zsh hook") {
                    store.toggleZshLongCommandHook(enable: !store.isZshHookInstalled)
                }
                .font(NothingType.body(12))
                .foregroundStyle(store.isZshHookInstalled ? p.success : p.textSecondary)
                .buttonStyle(.plain)

                Spacer()

                if confirmingUninstall {
                    Button("Keep data") {
                        confirmingUninstall = false
                        store.uninstallEarshotFromApp(deleteData: false)
                    }
                    .font(NothingType.body(11))
                    .foregroundStyle(p.textPrimary)
                    .buttonStyle(.plain)
                    Button("Delete all") {
                        confirmingUninstall = false
                        store.uninstallEarshotFromApp(deleteData: true)
                    }
                    .font(NothingType.body(11, weight: .medium))
                    .foregroundStyle(p.accent)
                    .buttonStyle(.plain)
                    Button("Cancel") { confirmingUninstall = false }
                        .font(NothingType.body(11))
                        .foregroundStyle(p.textSecondary)
                        .buttonStyle(.plain)
                } else {
                    Button("Uninstall…") { confirmingUninstall = true }
                        .font(NothingType.body(12))
                        .foregroundStyle(p.accent)
                        .buttonStyle(.plain)
                }
            }
            .padding(.top, 4)
        }
    }

    // MARK: - Helpers

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(NothingType.label(9, weight: .bold))
            .tracking(1.1)
            .foregroundStyle(p.textDisabled)
    }

    private func switchRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(NothingType.body(12))
                .foregroundStyle(p.textPrimary)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(NothingToggleStyle(palette: p))
        }
        .padding(.vertical, 8)
    }
}
