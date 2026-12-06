import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI
import AgentBridge

/// Dedicated, centered macOS Welcome & Setup window built on Nothing Design System v3.0.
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

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 560),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "\(Brand.appName) — Setup"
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

/// Standalone macOS Settings window (⌘,) built on Nothing Design System v3.0.
/// First-class dark (#000000) and light (#F5F5F5) support via store.palette.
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
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "\(Brand.appName) — Settings"
        win.titlebarAppearsTransparent = true
        win.minSize = NSSize(width: 580, height: 480)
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
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Brand.appName.uppercased())
                        .font(NothingType.label(11, weight: .bold))
                        .tracking(1.6)
                        .foregroundStyle(p.textDisplay)
                    Text("SETTINGS")
                        .font(NothingType.label(11))
                        .tracking(1.2)
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    Text("v\(Brand.version)")
                        .font(NothingType.label(10))
                        .foregroundStyle(p.textDisabled)
                }
                .padding(.horizontal, 24)
                .padding(.top, 14)
                .padding(.bottom, 10)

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

    private struct ToolEntry: Identifiable {
        let id: String
        let label: String
        let kind: String
        let probePaths: [String]
    }

    private let tools: [ToolEntry] = [
        ToolEntry(id: "claude", label: "Claude Code", kind: "CLI AGENT", probePaths: [".claude", "/usr/local/bin/claude", "/opt/homebrew/bin/claude"]),
        ToolEntry(id: "cursor", label: "Cursor", kind: "EDITOR", probePaths: [".cursor", "/Applications/Cursor.app"]),
        ToolEntry(id: "codex", label: "Codex CLI", kind: "CLI AGENT", probePaths: [".codex", "/opt/homebrew/bin/codex"]),
        ToolEntry(id: "gemini", label: "Gemini CLI", kind: "CLI AGENT", probePaths: [".gemini", "/opt/homebrew/bin/gemini"]),
        ToolEntry(id: "windsurf", label: "Windsurf", kind: "EDITOR", probePaths: [".codeium/windsurf", "/Applications/Windsurf.app"]),
        ToolEntry(id: "opencode", label: "OpenCode", kind: "CLI AGENT", probePaths: [".config/opencode", "/opt/homebrew/bin/opencode"]),
        ToolEntry(id: "zed", label: "Zed", kind: "EDITOR", probePaths: [".config/zed", "/Applications/Zed.app"]),
        ToolEntry(id: "t3code", label: "T3 Code", kind: "MCP CLIENT", probePaths: [".config/t3code"]),
        ToolEntry(id: "cline", label: "Cline / Roo", kind: "VS CODE", probePaths: ["Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev"]),
    ]

    var body: some View {
        let p = store.palette
        ZStack {
            p.black.ignoresSafeArea()
            DotMatrixBackground(dotColor: p.border.opacity(store.isDarkMode ? 0.55 : 0.45))

            VStack(alignment: .leading, spacing: 0) {
                topNavigation(p: p)
                Rectangle().fill(p.border).frame(height: 1)

                Group {
                    switch step {
                    case 0: step1Tools(p: p)
                    case 1: step2TryIt(p: p)
                    default: step3Phone(p: p)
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

    // MARK: - Top Navigation (Tertiary Layer)

    private func topNavigation(p: NothingPalette) -> some View {
        HStack(alignment: .center, spacing: 0) {
            Text(Brand.appName.uppercased())
                .font(NothingType.label(11, weight: .bold))
                .tracking(1.8)
                .foregroundStyle(p.textDisplay)

            Spacer()

            HStack(spacing: 20) {
                navStep(index: 0, label: "01  TOOLS", p: p)
                navStep(index: 1, label: "02  TEST", p: p)
                navStep(index: 2, label: "03  PHONE", p: p)
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 18)
    }

    private func navStep(index: Int, label: String, p: NothingPalette) -> some View {
        Button {
            step = index
        } label: {
            Text(label)
                .font(NothingType.label(10, weight: step == index ? .bold : .regular))
                .tracking(1.1)
                .foregroundStyle(step == index ? p.textDisplay : p.textDisabled)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Step 01: Connect Tools

    private func step1Tools(p: NothingPalette) -> some View {
        let connectedCount = tools.filter { store.installedAgentStatuses[$0.id] == true }.count
        let detectedUnconnected = tools.filter { detectedTools.contains($0.id) && store.installedAgentStatuses[$0.id] != true }

        return VStack(alignment: .leading, spacing: 24) {
            // Asymmetric hero: oversized step numeral left, headline + one-line context right
            HStack(alignment: .top, spacing: 24) {
                Text("01")
                    .font(NothingType.display(42))
                    .foregroundStyle(p.textDisplay)
                    .frame(width: 56, alignment: .leading)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Connect your coding tools")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(p.textDisplay)
                    Text("When an agent pauses for permission, Earshot tells you in your earbuds or phone. You step in without staying glued to the screen.")
                        .font(NothingType.body(13))
                        .foregroundStyle(p.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Primary action bar — inverted monochrome pill + subtle text link
            HStack(spacing: 16) {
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
                    let title = !detectedUnconnected.isEmpty
                        ? "CONNECT DETECTED (\(detectedUnconnected.count))"
                        : (connectedCount > 0 ? "RECONNECT ALL" : "CONNECT ALL TOOLS")
                    Text(title)
                        .font(NothingType.label(10, weight: .bold))
                        .tracking(1.1)
                        .foregroundStyle(p.black)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(p.textDisplay))
                }
                .buttonStyle(.plain)

                if connectedCount > 0 {
                    Text("[\(connectedCount) CONNECTED]")
                        .font(NothingType.label(10))
                        .tracking(0.8)
                        .foregroundStyle(p.success)
                } else if !detectedTools.isEmpty {
                    Text("[\(detectedTools.count) FOUND ON THIS MAC]")
                        .font(NothingType.label(10))
                        .tracking(0.8)
                        .foregroundStyle(p.textSecondary)
                }

                Spacer()
            }

            // Hairline list — no heavy boxed cards
            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 0) {
                    ForEach(tools) { tool in
                        let connected = store.installedAgentStatuses[tool.id] == true
                        let detected = detectedTools.contains(tool.id)
                        Button {
                            store.installCLISymlink()
                            store.installAgentHooks(agent: tool.id)
                            store.refreshAgentHookStatuses()
                        } label: {
                            HStack(spacing: 12) {
                                Text(tool.label)
                                    .font(NothingType.body(13, weight: .medium))
                                    .foregroundStyle(p.textPrimary)
                                Text(tool.kind)
                                    .font(NothingType.label(9))
                                    .tracking(0.9)
                                    .foregroundStyle(p.textDisabled)
                                Spacer()
                                if connected {
                                    Text("CONNECTED")
                                        .font(NothingType.label(10))
                                        .tracking(0.8)
                                        .foregroundStyle(p.success)
                                } else if detected {
                                    Text("DETECTED — CONNECT")
                                        .font(NothingType.label(10))
                                        .tracking(0.8)
                                        .foregroundStyle(p.textDisplay)
                                } else {
                                    Text("CONNECT")
                                        .font(NothingType.label(10))
                                        .tracking(0.8)
                                        .foregroundStyle(p.textSecondary)
                                }
                            }
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Rectangle().fill(p.border).frame(height: 1)
                    }
                }
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 28)
    }

    // MARK: - Step 02: Hear It Once

    private func step2TryIt(p: NothingPalette) -> some View {
        VStack(alignment: .leading, spacing: 32) {
            HStack(alignment: .top, spacing: 24) {
                Text("02")
                    .font(NothingType.display(42))
                    .foregroundStyle(p.textDisplay)
                    .frame(width: 56, alignment: .leading)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Hear it once")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(p.textDisplay)
                    Text("Trigger one harmless test prompt (echo hello). The notch at the top of your screen will drop down and read it aloud.")
                        .font(NothingType.body(13))
                        .foregroundStyle(p.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Primary action floating on the canvas — never boxed
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 16) {
                    Button {
                        demoSent = true
                        store.sendOnboardingTestApproval()
                        onRequestNotchExpand()
                    } label: {
                        Text(demoSent ? "SEND ANOTHER TEST" : "SEND TEST PROMPT")
                            .font(NothingType.label(10, weight: .bold))
                            .tracking(1.1)
                            .foregroundStyle(p.black)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                            .background(Capsule().fill(p.textDisplay))
                    }
                    .buttonStyle(.plain)

                    if demoCompleted {
                        Text("[APPROVED — YOU'RE READY]")
                            .font(NothingType.label(10, weight: .bold))
                            .tracking(0.9)
                            .foregroundStyle(p.success)
                    } else if demoSent {
                        Text("[LOOK AT THE TOP NOTCH — TAP APPROVE OR DENY]")
                            .font(NothingType.label(10))
                            .tracking(0.8)
                            .foregroundStyle(p.warning)
                    }
                }
            }
            .padding(.leading, 80)

            // Safety contract — clean 2-row specification table, zero cards
            VStack(alignment: .leading, spacing: 0) {
                Text("THE SAFETY RULE")
                    .font(NothingType.label(10))
                    .tracking(1.2)
                    .foregroundStyle(p.textDisabled)
                    .padding(.bottom, 10)

                Rectangle().fill(p.border).frame(height: 1)
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text("SAFE")
                        .font(NothingType.label(10, weight: .bold))
                        .tracking(1.0)
                        .foregroundStyle(p.success)
                        .frame(width: 72, alignment: .leading)
                    Text("Tests, reads, status checks. Approve from earbuds, phone, or notch.")
                        .font(NothingType.body(13))
                        .foregroundStyle(p.textPrimary)
                }
                .padding(.vertical, 12)

                Rectangle().fill(p.border).frame(height: 1)
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text("RISKY")
                        .font(NothingType.label(10, weight: .bold))
                        .tracking(1.0)
                        .foregroundStyle(p.accent)
                        .frame(width: 72, alignment: .leading)
                    Text("Deletes, git push, production deploys, .env edits. Always stays on your Mac screen.")
                        .font(NothingType.body(13))
                        .foregroundStyle(p.textPrimary)
                }
                .padding(.vertical, 12)
                Rectangle().fill(p.border).frame(height: 1)
            }
            .padding(.leading, 80)

            Spacer()
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 28)
    }

    // MARK: - Step 03: Optional Phone Pairing

    private func step3Phone(p: NothingPalette) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .top, spacing: 24) {
                Text("03")
                    .font(NothingType.display(42))
                    .foregroundStyle(p.textDisplay)
                    .frame(width: 56, alignment: .leading)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Text("Pair your phone")
                            .font(.system(size: 22, weight: .regular))
                            .foregroundStyle(p.textDisplay)
                        Text("OPTIONAL")
                            .font(NothingType.label(9))
                            .tracking(1.1)
                            .foregroundStyle(p.textDisabled)
                    }
                    Text("Point your iPhone or Android camera at this code on the same Wi-Fi. No app store download needed.")
                        .font(NothingType.body(13))
                        .foregroundStyle(p.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let claim = store.pendingPairingClaim {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("PAIRING REQUEST — \(claim.deviceName.uppercased())")
                            .font(NothingType.label(10, weight: .bold))
                            .tracking(1.0)
                            .foregroundStyle(p.textDisplay)
                        Text("Confirm this is your device to finish encrypted pairing.")
                            .font(NothingType.body(12))
                            .foregroundStyle(p.textSecondary)
                    }
                    Spacer()
                    Button("DENY") { store.resolvePairingClaim(allow: false) }
                        .font(NothingType.label(10, weight: .bold))
                        .foregroundStyle(p.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                        .buttonStyle(.plain)
                    Button("ALLOW") { store.resolvePairingClaim(allow: true) }
                        .font(NothingType.label(10, weight: .bold))
                        .foregroundStyle(p.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(p.textDisplay))
                        .buttonStyle(.plain)
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 16)
                .background(p.surface)
                .overlay(Rectangle().stroke(p.borderVisible, lineWidth: 1))
                .padding(.leading, 80)
            }

            HStack(alignment: .top, spacing: 28) {
                if let url = store.activePairingURL, let qr = Self.makeQRImage(from: url) {
                    Image(nsImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 164, height: 164)
                        .padding(12)
                        .background(Color.white)
                        .overlay(Rectangle().stroke(p.borderVisible, lineWidth: 1))
                } else {
                    Rectangle()
                        .fill(p.surface)
                        .frame(width: 188, height: 188)
                        .overlay(Rectangle().stroke(p.borderVisible, lineWidth: 1))
                        .overlay(
                            Button("GENERATE QR") { store.regenerateOneTimePairingCode() }
                                .font(NothingType.label(10, weight: .bold))
                                .tracking(1.0)
                                .foregroundStyle(p.textDisplay)
                                .buttonStyle(.plain)
                        )
                }

                VStack(alignment: .leading, spacing: 14) {
                    specRow(label: "NETWORK", value: "Local Wi-Fi only", p: p)
                    specRow(label: "ENCRYPTION", value: "X25519 + AES-256-GCM", p: p)
                    specRow(label: "EXPIRY", value: "One-time, 2 minutes", p: p)

                    Button("REFRESH CODE") {
                        store.regenerateOneTimePairingCode()
                    }
                    .font(NothingType.label(10, weight: .bold))
                    .tracking(1.0)
                    .foregroundStyle(p.interactive)
                    .padding(.top, 4)
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.leading, 80)

            Spacer()
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 28)
    }

    private func specRow(label: String, value: String, p: NothingPalette) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(NothingType.label(9))
                .tracking(1.1)
                .foregroundStyle(p.textDisabled)
            Text(value)
                .font(NothingType.body(13))
                .foregroundStyle(p.textPrimary)
        }
    }

    // MARK: - Footer

    private func footerBar(p: NothingPalette) -> some View {
        HStack(spacing: 16) {
            Button("SETTINGS") {
                onOpenSettings()
            }
            .font(NothingType.label(10))
            .tracking(1.0)
            .foregroundStyle(p.textSecondary)
            .buttonStyle(.plain)

            Spacer()

            if step > 0 {
                Button("BACK") {
                    step -= 1
                }
                .font(NothingType.label(10))
                .tracking(1.0)
                .foregroundStyle(p.textPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .overlay(Capsule().stroke(p.borderVisible, lineWidth: 1))
                .buttonStyle(.plain)
            }

            if step < 2 {
                Button("CONTINUE") {
                    step += 1
                }
                .font(NothingType.label(10, weight: .bold))
                .tracking(1.1)
                .foregroundStyle(p.black)
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .background(Capsule().fill(p.textDisplay))
                .buttonStyle(.plain)
            } else {
                Button("FINISH SETUP") {
                    onFinish()
                }
                .font(NothingType.label(10, weight: .bold))
                .tracking(1.1)
                .foregroundStyle(p.black)
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .background(Capsule().fill(p.textDisplay))
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 16)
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
        return NSImage(cgImage: cgImage, size: NSSize(width: 164, height: 164))
    }
}
