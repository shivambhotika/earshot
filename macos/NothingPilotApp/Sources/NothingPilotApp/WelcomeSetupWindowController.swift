import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI
import AgentBridge

/// Compact, calm, Nothing-styled Welcome & Setup window (520×440).
/// Never auto-collapses on outside clicks or macOS permission dialogs.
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

        let targetSize = NSSize(width: 520, height: 440)
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: targetSize),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = Brand.appName
        win.titlebarAppearsTransparent = true
        win.backgroundColor = store.isDarkMode ? .black : NSColor(white: 0.96, alpha: 1.0)
        win.isMovableByWindowBackground = true
        win.isReleasedWhenClosed = false
        win.minSize = targetSize
        win.maxSize = targetSize
        win.delegate = self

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
        .frame(width: targetSize.width, height: targetSize.height)

        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: targetSize)
        win.contentView = hosting
        win.setContentSize(targetSize)
        win.center()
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

/// Compact, focused macOS Settings window (500×460) built on Nothing Design System v3.0.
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

        let targetSize = NSSize(width: 500, height: 460)
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: targetSize),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "\(Brand.appName) Settings"
        win.titlebarAppearsTransparent = true
        win.backgroundColor = store.isDarkMode ? .black : NSColor(white: 0.96, alpha: 1.0)
        win.isReleasedWhenClosed = false
        win.minSize = targetSize
        win.maxSize = targetSize
        win.delegate = self

        let rootView = SettingsWindowRootView(store: store)
            .frame(width: targetSize.width, height: targetSize.height)
        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: targetSize)
        win.contentView = hosting
        win.setContentSize(targetSize)
        win.center()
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
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Brand.appName.uppercased())
                        .font(NothingType.label(10, weight: .bold))
                        .tracking(1.6)
                        .foregroundStyle(p.textDisplay)
                    Text("SETTINGS")
                        .font(NothingType.label(10))
                        .tracking(1.2)
                        .foregroundStyle(p.textDisabled)
                    Spacer()
                    Text("v\(Brand.version)")
                        .font(NothingType.label(9))
                        .foregroundStyle(p.textDisabled)
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 6)

                PilotSettingsView(store: store, p: p)
            }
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
    @State private var showAllTools: Bool = false
    @State private var showQRInline: Bool = false

    private struct ToolEntry: Identifiable {
        let id: String
        let label: String
        let probePaths: [String]
    }

    private let tools: [ToolEntry] = [
        ToolEntry(id: "claude", label: "Claude Code", probePaths: [".claude", "/usr/local/bin/claude", "/opt/homebrew/bin/claude"]),
        ToolEntry(id: "cursor", label: "Cursor", probePaths: [".cursor", "/Applications/Cursor.app"]),
        ToolEntry(id: "codex", label: "Codex CLI", probePaths: [".codex", "/opt/homebrew/bin/codex"]),
        ToolEntry(id: "gemini", label: "Gemini CLI", probePaths: [".gemini", "/opt/homebrew/bin/gemini"]),
        ToolEntry(id: "windsurf", label: "Windsurf", probePaths: [".codeium/windsurf", "/Applications/Windsurf.app"]),
        ToolEntry(id: "opencode", label: "OpenCode", probePaths: [".config/opencode", "/opt/homebrew/bin/opencode"]),
        ToolEntry(id: "zed", label: "Zed", probePaths: [".config/zed", "/Applications/Zed.app"]),
        ToolEntry(id: "t3code", label: "T3 Code", probePaths: [".config/t3code"]),
        ToolEntry(id: "cline", label: "Cline / Roo", probePaths: ["Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev"]),
    ]

    var body: some View {
        let p = store.palette
        ZStack {
            p.black.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 0) {
                topBar(p: p)
                Rectangle().fill(p.border).frame(height: 1)

                Group {
                    switch step {
                    case 0: step1Tools(p: p)
                    case 1: step2Demo(p: p)
                    default: step3Ready(p: p)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                Rectangle().fill(p.border).frame(height: 1)
                footerBar(p: p)
            }
        }
        .preferredColorScheme(store.isDarkMode ? .dark : .light)
        .onAppear {
            store.refreshAgentHookStatuses()
            detectInstalledTools()
        }
        .onChange(of: showQRInline) { _, show in
            if show {
                store.openPairingView(showInNotch: false)
                onSharingProtectionChanged(true)
            } else {
                store.closePairingView()
                onSharingProtectionChanged(false)
            }
        }
        .onChange(of: step) { _, newStep in
            if newStep != 2 && showQRInline {
                showQRInline = false
            }
        }
        .onChange(of: store.currentApproval?.id) { oldID, newID in
            if demoSent && oldID != nil && newID == nil {
                demoCompleted = true
            }
        }
    }

    // MARK: - Top Bar

    private func topBar(p: NothingPalette) -> some View {
        HStack {
            Text(Brand.appName.uppercased())
                .font(NothingType.label(10, weight: .bold))
                .tracking(1.6)
                .foregroundStyle(p.textDisplay)
            Spacer()
            HStack(spacing: 16) {
                stepTab(0, "01 TOOLS", p: p)
                stepTab(1, "02 TRY IT", p: p)
                stepTab(2, "03 READY", p: p)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    private func stepTab(_ index: Int, _ label: String, p: NothingPalette) -> some View {
        Button {
            step = index
        } label: {
            Text(label)
                .font(NothingType.label(9, weight: step == index ? .bold : .regular))
                .tracking(1.0)
                .foregroundStyle(step == index ? p.textDisplay : p.textDisabled)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Step 01: Connect Tools (Progressive Disclosure)

    private func step1Tools(p: NothingPalette) -> some View {
        let relevantTools = tools.filter { detectedTools.contains($0.id) || store.installedAgentStatuses[$0.id] == true }
        let displayedTools = (showAllTools || relevantTools.isEmpty) ? tools : relevantTools
        let hiddenCount = tools.count - displayedTools.count

        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Connect your coding tools")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(p.textDisplay)
                Text(relevantTools.isEmpty
                     ? "Earshot notifies you when AI coding tools ask for permission. Pick any tool below, or skip straight to the demo."
                     : "We found \(relevantTools.count) coding tool\(relevantTools.count == 1 ? "" : "s") on your Mac. Connect them in one click.")
                    .font(NothingType.body(13))
                    .foregroundStyle(p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 0) {
                    ForEach(displayedTools) { tool in
                        let connected = store.installedAgentStatuses[tool.id] == true
                        HStack {
                            Text(tool.label)
                                .font(NothingType.body(13, weight: .medium))
                                .foregroundStyle(p.textPrimary)
                            Spacer()
                            if connected {
                                Text("CONNECTED")
                                    .font(NothingType.label(9, weight: .bold))
                                    .tracking(0.8)
                                    .foregroundStyle(p.success)
                            } else {
                                Button("CONNECT") {
                                    store.installCLISymlink()
                                    store.installAgentHooks(agent: tool.id)
                                    store.refreshAgentHookStatuses()
                                }
                                .font(NothingType.label(9, weight: .bold))
                                .tracking(0.8)
                                .foregroundStyle(p.textDisplay)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 10)
                        Rectangle().fill(p.border).frame(height: 1)
                    }

                    if hiddenCount > 0 {
                        Button("Show \(hiddenCount) more supported tools") {
                            showAllTools = true
                        }
                        .font(NothingType.body(12))
                        .foregroundStyle(p.interactive)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 12)
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(24)
    }

    // MARK: - Step 02: 5-Second Live Demo

    private func step2Demo(p: NothingPalette) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Try a 5-second live prompt")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(p.textDisplay)
                Text("Click below to simulate an AI agent asking to run a safe command. The notch at the top of your screen will drop down.")
                    .font(NothingType.body(13))
                    .foregroundStyle(p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 14) {
                Button {
                    demoSent = true
                    store.sendOnboardingTestApproval()
                    onRequestNotchExpand()
                } label: {
                    Text(demoSent ? "SEND AGAIN" : "TRY LIVE PROMPT")
                        .font(NothingType.label(10, weight: .bold))
                        .tracking(1.0)
                        .foregroundStyle(p.black)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(p.textDisplay))
                }
                .buttonStyle(.plain)

                if demoCompleted {
                    Text("[DONE — THAT'S HOW IT WORKS]")
                        .font(NothingType.label(9, weight: .bold))
                        .foregroundStyle(p.success)
                } else if demoSent {
                    Text("[LOOK UP AT THE NOTCH]")
                        .font(NothingType.label(9))
                        .foregroundStyle(p.warning)
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                Rectangle().fill(p.border).frame(height: 1)
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text("SAFE")
                        .font(NothingType.label(9, weight: .bold))
                        .foregroundStyle(p.success)
                        .frame(width: 52, alignment: .leading)
                    Text("Tests & reads — approve from earbuds, phone, or notch.")
                        .font(NothingType.body(12))
                        .foregroundStyle(p.textPrimary)
                }
                .padding(.vertical, 11)
                Rectangle().fill(p.border).frame(height: 1)
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text("RISKY")
                        .font(NothingType.label(9, weight: .bold))
                        .foregroundStyle(p.accent)
                        .frame(width: 52, alignment: .leading)
                    Text("Deletes, push & secrets — always stays on your Mac screen.")
                        .font(NothingType.body(12))
                        .foregroundStyle(p.textPrimary)
                }
                .padding(.vertical, 11)
                Rectangle().fill(p.border).frame(height: 1)
            }

            Spacer()
        }
        .padding(24)
    }

    // MARK: - Step 03: Ready + Optional Phone Pair

    private func step3Ready(p: NothingPalette) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("You're all set")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(p.textDisplay)
                Text("Earshot stays quietly in your menu bar and top notch. Open it anytime with ⌥⇧Space.")
                    .font(NothingType.body(13))
                    .foregroundStyle(p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if showQRInline {
                if let claim = store.pendingPairingClaim {
                    HStack(spacing: 10) {
                        Text("Pair \(claim.deviceName)?")
                            .font(NothingType.body(12, weight: .medium))
                            .foregroundStyle(p.textDisplay)
                        Spacer()
                        Button("DENY") { store.resolvePairingClaim(allow: false) }
                            .font(NothingType.label(9, weight: .bold))
                            .foregroundStyle(p.textSecondary)
                            .buttonStyle(.plain)
                        Button("ALLOW") { store.resolvePairingClaim(allow: true) }
                            .font(NothingType.label(9, weight: .bold))
                            .foregroundStyle(p.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(p.textDisplay))
                            .buttonStyle(.plain)
                    }
                    .padding(10)
                    .background(p.surface)
                    .overlay(Rectangle().stroke(p.borderVisible, lineWidth: 1))
                }

                HStack(alignment: .top, spacing: 18) {
                    if let url = store.activePairingURL, let qr = Self.makeQRImage(from: url) {
                        Image(nsImage: qr)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 140, height: 140)
                            .padding(8)
                            .background(Color.white)
                            .overlay(Rectangle().stroke(p.borderVisible, lineWidth: 1))
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Scan with your phone camera")
                            .font(NothingType.body(13, weight: .medium))
                            .foregroundStyle(p.textDisplay)
                        Text("Same Wi-Fi · End-to-end encrypted · Expires in 2 min.\niPhone tip: open in Safari → Share → Add to Home Screen.")
                            .font(NothingType.body(11))
                            .foregroundStyle(p.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Hide QR") { showQRInline = false }
                            .font(NothingType.body(12))
                            .foregroundStyle(p.interactive)
                            .buttonStyle(.plain)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Rectangle().fill(p.border).frame(height: 1)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Want to approve from your phone?")
                                .font(NothingType.body(13, weight: .medium))
                                .foregroundStyle(p.textPrimary)
                            Text("Optional — scan a one-time QR code on your Wi-Fi.")
                                .font(NothingType.body(12))
                                .foregroundStyle(p.textSecondary)
                        }
                        Spacer()
                        Button("PAIR PHONE") { showQRInline = true }
                            .font(NothingType.label(9, weight: .bold))
                            .tracking(0.8)
                            .foregroundStyle(p.textDisplay)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                            .buttonStyle(.plain)
                    }
                    .padding(.vertical, 14)
                    Rectangle().fill(p.border).frame(height: 1)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Launch Earshot at login")
                                .font(NothingType.body(13, weight: .medium))
                                .foregroundStyle(p.textPrimary)
                            Text("Starts quietly in your menu bar after a Mac restart.")
                                .font(NothingType.body(12))
                                .foregroundStyle(p.textSecondary)
                        }
                        Spacer()
                        Toggle("", isOn: $store.launchAtLoginEnabled)
                            .labelsHidden()
                            .toggleStyle(NothingToggleStyle(palette: p))
                    }
                    .padding(.vertical, 12)
                    Rectangle().fill(p.border).frame(height: 1)
                }
            }

            Spacer()
        }
        .padding(24)
    }

    // MARK: - Footer

    private func footerBar(p: NothingPalette) -> some View {
        let detectedUnconnected = tools.filter { detectedTools.contains($0.id) && store.installedAgentStatuses[$0.id] != true }

        return HStack(spacing: 12) {
            Button {
                onOpenSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(p.textSecondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Settings (⌘,)")

            Spacer()

            if step > 0 {
                Button {
                    step -= 1
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Back")
                            .font(NothingType.body(12))
                    }
                    .foregroundStyle(p.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }

            if step == 0 && !detectedUnconnected.isEmpty {
                Button("CONNECT & CONTINUE") {
                    store.installCLISymlink()
                    for tool in detectedUnconnected {
                        store.installAgentHooks(agent: tool.id)
                    }
                    store.refreshAgentHookStatuses()
                    step = 1
                }
                .font(NothingType.label(10, weight: .bold))
                .tracking(1.0)
                .foregroundStyle(p.black)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Capsule().fill(p.textDisplay))
                .buttonStyle(.plain)
            } else if step < 2 {
                Button("CONTINUE") { step += 1 }
                    .font(NothingType.label(10, weight: .bold))
                    .tracking(1.0)
                    .foregroundStyle(p.black)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(p.textDisplay))
                    .buttonStyle(.plain)
            } else {
                Button("START USING EARSHOT") { onFinish() }
                    .font(NothingType.label(10, weight: .bold))
                    .tracking(1.0)
                    .foregroundStyle(p.black)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(p.textDisplay))
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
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
        return NSImage(cgImage: cgImage, size: NSSize(width: 140, height: 140))
    }
}
