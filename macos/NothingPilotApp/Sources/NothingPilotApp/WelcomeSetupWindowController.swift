import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI
import AgentBridge

/// Dedicated, centered macOS Welcome & Setup window that never auto-collapses on outside clicks
/// or macOS permission dialogs. Appears automatically on first launch and whenever requested from
/// the menu bar or by double-clicking Earshot.app while it is already running.
@MainActor
public final class WelcomeSetupWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let store: PilotStore
    private let onRequestNotchExpand: () -> Void
    private let onOpenSettings: () -> Void

    public init(
        store: PilotStore,
        onRequestNotchExpand: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.store = store
        self.onRequestNotchExpand = onRequestNotchExpand
        self.onOpenSettings = onOpenSettings
    }

    public func show() {
        if let existing = window {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 540),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Welcome to \(Brand.appName)"
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.center()

        let rootView = WelcomeSetupView(
            store: store,
            onSharingProtectionChanged: { [weak win] protect in
                win?.sharingType = protect ? .none : .readOnly
            },
            onRequestNotchExpand: onRequestNotchExpand,
            onOpenSettings: { [weak self] in
                self?.close()
                self?.onOpenSettings()
            },
            onFinish: { [weak self] in
                self?.store.onboardingDismissed = true
                self?.close()
                self?.onRequestNotchExpand()
            }
        )
        win.contentView = NSHostingView(rootView: rootView)
        self.window = win

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    public func close() {
        store.closePairingView()
        window?.sharingType = .readOnly
        window?.orderOut(nil)
    }

    public var isVisible: Bool {
        window?.isVisible == true
    }

    public func windowWillClose(_ notification: Notification) {
        store.closePairingView()
        window?.sharingType = .readOnly
    }
}

/// Proper standalone macOS Settings window (⌘,) so settings aren't cramped inside the 376px notch.
@MainActor
public final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let store: PilotStore

    public init(store: PilotStore) {
        self.store = store
    }

    public func show() {
        if let existing = window {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 580),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "\(Brand.appName) Settings"
        win.minSize = NSSize(width: 560, height: 480)
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.center()

        let rootView = SettingsWindowRootView(store: store)
        win.contentView = NSHostingView(rootView: rootView)
        self.window = win

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }
}

private struct SettingsWindowRootView: View {
    @Bindable var store: PilotStore

    var body: some View {
        let p = store.palette
        ZStack {
            p.black.ignoresSafeArea()
            PilotSettingsView(store: store, p: p)
                .padding(.top, 6)
        }
        .preferredColorScheme(store.isDarkMode ? .dark : .light)
    }
}

private struct WelcomeSetupView: View {
    @Bindable var store: PilotStore
    let onSharingProtectionChanged: (Bool) -> Void
    let onRequestNotchExpand: () -> Void
    let onOpenSettings: () -> Void
    let onFinish: () -> Void

    @State private var step: Int = 0
    @State private var demoSent: Bool = false
    @State private var demoCompleted: Bool = false
    @State private var detectedTools: Set<String> = []

    private let p = NothingPalette(isDark: true)

    private struct ToolEntry: Identifiable {
        let id: String
        let label: String
        let subtitle: String
        let probePaths: [String]
    }

    private let tools: [ToolEntry] = [
        ToolEntry(id: "claude", label: "Claude Code", subtitle: "Anthropic terminal coding agent", probePaths: [".claude", "/usr/local/bin/claude", "/opt/homebrew/bin/claude"]),
        ToolEntry(id: "cursor", label: "Cursor", subtitle: "AI code editor & agent mode", probePaths: [".cursor", "/Applications/Cursor.app"]),
        ToolEntry(id: "codex", label: "Codex CLI", subtitle: "OpenAI terminal coding agent", probePaths: [".codex", "/opt/homebrew/bin/codex"]),
        ToolEntry(id: "gemini", label: "Gemini CLI", subtitle: "Google terminal coding agent", probePaths: [".gemini", "/opt/homebrew/bin/gemini"]),
        ToolEntry(id: "windsurf", label: "Windsurf", subtitle: "Codeium AI IDE", probePaths: [".codeium/windsurf", "/Applications/Windsurf.app"]),
        ToolEntry(id: "opencode", label: "OpenCode", subtitle: "Open-source terminal agent", probePaths: [".config/opencode", "/opt/homebrew/bin/opencode"]),
        ToolEntry(id: "zed", label: "Zed", subtitle: "High-performance AI editor", probePaths: [".config/zed", "/Applications/Zed.app"]),
        ToolEntry(id: "t3code", label: "T3 Code", subtitle: "MCP-connected coding client", probePaths: [".config/t3code"]),
        ToolEntry(id: "cline", label: "Cline / Roo", subtitle: "VS Code autonomous agent", probePaths: ["Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev"]),
    ]

    var body: some View {
        ZStack {
            p.black.ignoresSafeArea()
            DotMatrixBackground(dotColor: p.border.opacity(0.6))

            VStack(spacing: 0) {
                headerBar
                Divider().overlay(p.border)

                Group {
                    switch step {
                    case 0: step1ConnectTools
                    case 1: step2LiveDemo
                    default: step3PhoneOptional
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider().overlay(p.border)
                footerBar
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            store.refreshAgentHookStatuses()
            detectInstalledTools()
        }
        .onChange(of: step) { _, newStep in
            if newStep == 2 {
                store.openPairingView()
                onSharingProtectionChanged(true)
            } else {
                store.closePairingView()
                onSharingProtectionChanged(false)
            }
        }
        .onChange(of: store.currentApproval?.id) { oldID, newID in
            if demoSent && oldID != nil && newID == nil {
                demoCompleted = true
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Circle().fill(p.accent).frame(width: 8, height: 8)
                    Text(Brand.appName.uppercased())
                        .font(NothingType.label(11, weight: .bold))
                        .tracking(1.6)
                        .foregroundStyle(p.textDisplay)
                    Text("SETUP")
                        .font(NothingType.label(10, weight: .regular))
                        .tracking(1.2)
                        .foregroundStyle(p.textSecondary)
                }
                Text("Walk away from your Mac while your AI coding agents work.")
                    .font(NothingType.body(12))
                    .foregroundStyle(p.textSecondary)
            }
            Spacer()
            HStack(spacing: 6) {
                stepPill(index: 0, title: "1. Tools")
                stepPill(index: 1, title: "2. Try it")
                stepPill(index: 2, title: "3. Phone")
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .background(p.surface)
    }

    private func stepPill(index: Int, title: String) -> some View {
        Button(title) {
            step = index
        }
        .font(NothingType.label(9, weight: .bold))
        .foregroundStyle(step == index ? Color.white : p.textSecondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(step == index ? p.interactive : p.surfaceRaised))
        .overlay(Capsule().stroke(step == index ? p.interactive : p.borderVisible, lineWidth: 1))
        .buttonStyle(.plain)
    }

    // MARK: - Step 1: Connect Tools

    private var step1ConnectTools: some View {
        let connectedCount = tools.filter { store.installedAgentStatuses[$0.id] == true }.count
        let detectedUnconnected = tools.filter { detectedTools.contains($0.id) && store.installedAgentStatuses[$0.id] != true }

        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Which AI coding tools do you use?")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(p.textDisplay)
                Text("Earshot listens for permission prompts from your tools and lets you approve safe actions from your earbuds, phone, or Mac notch. Dangerous actions always require your screen.")
                    .font(NothingType.body(12))
                    .foregroundStyle(p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Button {
                    store.installCLISymlink()
                    if !detectedUnconnected.isEmpty {
                        for tool in detectedUnconnected {
                            store.installAgentHooks(agent: tool.id)
                        }
                    } else {
                        store.installAgentHooks(agent: "all")
                    }
                    store.refreshAgentHookStatuses()
                } label: {
                    let btnLabel = !detectedUnconnected.isEmpty
                        ? "Connect \(detectedUnconnected.count) Detected Tool\(detectedUnconnected.count == 1 ? "" : "s")"
                        : (connectedCount > 0 ? "Reconnect All Tools" : "Connect All Supported Tools")
                    Text(btnLabel)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(p.interactive))
                }
                .buttonStyle(.plain)

                if connectedCount > 0 {
                    Label("\(connectedCount) connected", systemImage: "checkmark.circle.fill")
                        .font(NothingType.body(12, weight: .medium))
                        .foregroundStyle(p.success)
                }
                Spacer()
            }

            ScrollView(.vertical, showsIndicators: true) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(tools) { tool in
                        let connected = store.installedAgentStatuses[tool.id] == true
                        let detected = detectedTools.contains(tool.id)
                        Button {
                            store.installCLISymlink()
                            store.installAgentHooks(agent: tool.id)
                            store.refreshAgentHookStatuses()
                        } label: {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(connected ? p.success : (detected ? p.warning : p.textDisabled))
                                    .frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tool.label)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(p.textDisplay)
                                    Text(tool.subtitle)
                                        .font(.system(size: 10))
                                        .foregroundStyle(p.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text(connected ? "CONNECTED" : (detected ? "CONNECT" : "ADD"))
                                    .font(NothingType.label(8, weight: .bold))
                                    .foregroundStyle(connected ? p.success : p.textPrimary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(connected ? p.success.opacity(0.14) : p.surfaceRaised))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(connected ? p.success.opacity(0.45) : p.borderVisible, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(24)
    }

    // MARK: - Step 2: Live 5-Second Demo

    private var step2LiveDemo: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("See how Earshot works in 5 seconds")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(p.textDisplay)
                Text("Click below to send a harmless test prompt (echo hello). The notch at the top of your screen will drop down and read it aloud — tap Approve or Deny to try it.")
                    .font(NothingType.body(12))
                    .foregroundStyle(p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 14) {
                if demoCompleted {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(p.success)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Nice! You just handled your first approval.")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(p.textDisplay)
                            Text("Whenever Claude Code, Cursor, or another connected agent asks to run a command, it will appear up in the notch just like that.")
                                .font(NothingType.body(12))
                                .foregroundStyle(p.textSecondary)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(p.success.opacity(0.10)))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.success.opacity(0.4), lineWidth: 1))
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: demoSent ? "waveform.circle.fill" : "earbuds")
                            .font(.system(size: 32))
                            .foregroundStyle(demoSent ? p.interactive : p.textDisplay)
                        Text(demoSent
                             ? "Look up at the top of your screen — tap Approve or Deny in the notch!"
                             : "Ready to test a simulated agent prompt?")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(p.textDisplay)
                            .multilineTextAlignment(.center)
                        Button {
                            demoSent = true
                            store.sendOnboardingTestApproval()
                            onRequestNotchExpand()
                        } label: {
                            Text(demoSent ? "Send Another Test Approval" : "Send Test Approval Now")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 10)
                                .background(RoundedRectangle(cornerRadius: 8).fill(p.interactive))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 10).fill(p.surface))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.borderVisible, lineWidth: 1))
                }

                HStack(spacing: 12) {
                    tipCard(icon: "checkmark.shield", title: "Safe actions", text: "Tests & reads can be approved from earbuds, phone, or notch.")
                    tipCard(icon: "exclamationmark.triangle", title: "Dangerous actions", text: "Deletes, git push & .env edits always stay on your screen.")
                }
            }

            Spacer()
        }
        .padding(24)
    }

    private func tipCard(icon: String, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(p.textSecondary)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(p.textDisplay)
                Text(text)
                    .font(.system(size: 11))
                    .foregroundStyle(p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
    }

    // MARK: - Step 3: Optional Phone Pairing

    private var step3PhoneOptional: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Optional: Approve from your phone")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(p.textDisplay)
                Text("Scan this one-time QR code with your iPhone or Android camera on the same Wi-Fi. No app store download needed — or skip this and just use your Mac.")
                    .font(NothingType.body(12))
                    .foregroundStyle(p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let claim = store.pendingPairingClaim {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Phone wants to pair: \(claim.deviceName)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(p.textDisplay)
                        Text("Confirm this is your phone to complete encrypted pairing.")
                            .font(NothingType.body(11))
                            .foregroundStyle(p.textSecondary)
                    }
                    Spacer()
                    Button("Deny") { store.resolvePairingClaim(allow: false) }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(p.surfaceRaised))
                        .buttonStyle(.plain)
                    Button("Allow") { store.resolvePairingClaim(allow: true) }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(p.success))
                        .buttonStyle(.plain)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 8).fill(p.surface))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.interactive, lineWidth: 1.5))
            }

            HStack(spacing: 20) {
                if let url = store.activePairingURL, let qr = Self.makeQRImage(from: url) {
                    Image(nsImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 170, height: 170)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
                } else {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(p.surface)
                        .frame(width: 190, height: 190)
                        .overlay(
                            Button("Generate QR Code") { store.regenerateOneTimePairingCode() }
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(p.interactive)
                                .buttonStyle(.plain)
                        )
                }

                VStack(alignment: .leading, spacing: 10) {
                    Label("Stays on your local Wi-Fi", systemImage: "wifi")
                        .font(NothingType.body(12))
                        .foregroundStyle(p.textPrimary)
                    Label("End-to-end encrypted (X25519)", systemImage: "lock.shield")
                        .font(NothingType.body(12))
                        .foregroundStyle(p.textPrimary)
                    Label("QR expires automatically in 2 minutes", systemImage: "clock")
                        .font(NothingType.body(12))
                        .foregroundStyle(p.textPrimary)

                    Button("Refresh QR Code") {
                        store.regenerateOneTimePairingCode()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(p.interactive)
                    .padding(.top, 4)
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 10).fill(p.surface))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.borderVisible, lineWidth: 1))

            Spacer()
        }
        .padding(24)
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            Button("Open Full Settings…") {
                onOpenSettings()
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(p.textSecondary)
            .buttonStyle(.plain)

            Spacer()

            if step > 0 {
                Button("Back") {
                    step -= 1
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(p.textPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 7).fill(p.surfaceRaised))
                .buttonStyle(.plain)
            }

            if step < 2 {
                Button("Continue") {
                    step += 1
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 7).fill(p.interactive))
                .buttonStyle(.plain)
            } else {
                Button("Finish & Open Notch") {
                    onFinish()
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 7).fill(p.success))
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(p.surface)
    }

    private func detectInstalledTools() {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var found: Set<String> = []
        for tool in tools {
            for probe in tool.probePaths {
                let fullPath = probe.hasPrefix("/") ? probe : "\(home)/\(probe)"
                if fm.fileExists(atPath: fullPath) {
                    found.insert(tool.id)
                    break
                }
            }
        }
        detectedTools = found
    }

    private static func makeQRImage(from string: String) -> NSImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: 170, height: 170))
    }
}
