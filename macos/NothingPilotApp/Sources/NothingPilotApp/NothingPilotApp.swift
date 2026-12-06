import AppKit
import SwiftUI
import AgentBridge

@main
@MainActor
final class NothingPilotApplication: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var snoozeMenuItem: NSMenuItem?
    private var presentationMenuItem: NSMenuItem?
    private var store: PilotStore?
    private var notchController: NotchWindowController?
    private var welcomeController: WelcomeSetupWindowController?
    private var settingsController: SettingsWindowController?

    private static let reopenNotification = NSNotification.Name("com.earshot.app.reopen")

    static func main() {
        let app = NSApplication.shared
        let delegate = NothingPilotApplication()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance guard: signal the running instance to surface Setup or Notch before exiting
        let myPID = ProcessInfo.processInfo.processIdentifier
        let bundleID = Bundle.main.bundleIdentifier ?? "com.nothingpilot.app"
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != myPID }
        if !others.isEmpty {
            DistributedNotificationCenter.default().post(name: Self.reopenNotification, object: nil)
            others.first?.activate()
            NSApp.terminate(nil)
            return
        }

        let useSim = CommandLine.arguments.contains("--simulator")
        let store = PilotStore(useSimulator: useSim)
        self.store = store

        let notch = NotchWindowController(store: store)
        self.notchController = notch
        notch.show()

        let settings = SettingsWindowController(store: store)
        self.settingsController = settings

        let welcome = WelcomeSetupWindowController(
            store: store,
            onRequestNotchExpand: { [weak notch] in
                notch?.setExpanded(true)
            },
            onOpenSettings: { [weak settings] in
                settings?.show()
            }
        )
        self.welcomeController = welcome

        DistributedNotificationCenter.default().addObserver(
            forName: Self.reopenNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleReopenRequest()
            }
        }

        setupMenuBar()
        setupKeyboardShortcuts()

        store.onMenuBarBadgeChanged = { [weak self] pendingCount, isPaused in
            self?.updateMenuBarBadge(pendingCount: pendingCount, isPaused: isPaused)
        }
        store.onOpenSettingsWindowRequested = { [weak self] in
            self?.notchController?.setExpanded(false)
            self?.settingsController?.show()
        }
        store.isWelcomeWindowVisible = { [weak self] in
            self?.welcomeController?.isVisible == true
        }
        store.refreshSystemUnlocksState()

        // First launch: immediately open the centered Welcome & Setup window so the user isn't left guessing
        if !store.onboardingDismissed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak welcome] in
                welcome?.show()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        handleReopenRequest()
        return true
    }

    private func handleReopenRequest() {
        if store?.onboardingDismissed == false {
            welcomeController?.show()
        } else {
            notchController?.setExpanded(true)
        }
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            // Ear Prompt mark as a template image, so macOS tints it for light/dark menu bars
            if let mark = Bundle.main.image(forResource: "MenuBarIcon") {
                mark.isTemplate = true
                mark.size = NSSize(width: 18, height: 18)
                mark.accessibilityDescription = Brand.appName
                button.image = mark
            } else {
                button.image = NSImage(systemSymbolName: "earbuds", accessibilityDescription: Brand.appName)
            }
        }

        let menu = NSMenu()
        menu.delegate = self

        let showItem = NSMenuItem(title: "Open \(Brand.appName) Notch", action: #selector(toggleCockpit), keyEquivalent: " ")
        showItem.keyEquivalentModifierMask = [.option, .shift]
        menu.addItem(showItem)

        menu.addItem(NSMenuItem(title: "Setup & Connected Tools…", action: #selector(openWelcomeSetup), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Pair Phone (QR)…", action: #selector(pairPhone), keyEquivalent: ""))

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettingsWindow), keyEquivalent: ",")
        settingsItem.keyEquivalentModifierMask = [.command]
        menu.addItem(settingsItem)

        menu.addItem(NSMenuItem.separator())

        let muteItem = NSMenuItem(title: "Mute Voice", action: #selector(toggleMute), keyEquivalent: "m")
        muteItem.keyEquivalentModifierMask = [.command]
        menu.addItem(muteItem)

        let snoozeItem = NSMenuItem(title: "Snooze 30 min", action: #selector(toggleSnooze), keyEquivalent: "")
        self.snoozeMenuItem = snoozeItem
        menu.addItem(snoozeItem)

        let presItem = NSMenuItem(title: "Pause All (Presentation Mode)", action: #selector(togglePresentationMode), keyEquivalent: "")
        self.presentationMenuItem = presItem
        menu.addItem(presItem)

        let voiceItem = NSMenuItem(title: "Push to Steer (Voice)", action: #selector(toggleVoice), keyEquivalent: "v")
        voiceItem.keyEquivalentModifierMask = [.option, .shift]
        menu.addItem(voiceItem)

        let noiseItem = NSMenuItem(title: "Change Noise Control", action: #selector(cycleNoise), keyEquivalent: "a")
        noiseItem.keyEquivalentModifierMask = [.option, .shift]
        menu.addItem(noiseItem)

        menu.addItem(NSMenuItem.separator())
        let reconnectItem = NSMenuItem(title: "Reconnect Earbuds", action: #selector(reconnectEarbuds), keyEquivalent: "r")
        reconnectItem.keyEquivalentModifierMask = [.command]
        menu.addItem(reconnectItem)

        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit \(Brand.appName)", action: #selector(quitApp), keyEquivalent: "q"))

        for menuItem in menu.items {
            menuItem.target = self
        }
        item.menu = menu
        self.statusItem = item
    }

    private func setupKeyboardShortcuts() {
        NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let flags = event.modifierFlags.intersection([.option, .shift, .command, .control])
            guard flags == [.option, .shift] else { return }
            if event.keyCode == 49 { // Space
                Task { @MainActor in self?.notchController?.toggleExpanded() }
            } else if event.charactersIgnoringModifiers?.lowercased() == "a" {
                Task { @MainActor in self?.store?.cycleNoiseMode() }
            } else if event.charactersIgnoringModifiers?.lowercased() == "v" {
                Task { @MainActor in self?.store?.toggleVoiceListening() }
            } else if event.charactersIgnoringModifiers?.lowercased() == "y" {
                Task { @MainActor in self?.store?.approveCurrentSafeViaHotkey() }
            } else if event.charactersIgnoringModifiers?.lowercased() == "n" {
                Task { @MainActor in self?.store?.denyCurrentViaHotkey() }
            } else if event.charactersIgnoringModifiers?.lowercased() == "z" {
                Task { @MainActor in self?.store?.undoLastGitCheckpoint() }
            }
        }
    }

    private func updateMenuBarBadge(pendingCount: Int, isPaused: Bool) {
        guard let button = statusItem?.button else { return }
        if isPaused {
            button.title = " PAUSED"
        } else if pendingCount > 0 {
            button.title = " • \(pendingCount)"
        } else {
            button.title = ""
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let store else { return }
        if let item = snoozeMenuItem {
            if store.isSnoozed {
                item.title = "Resume Alerts (\(store.snoozeRemainingMinutes) min left)"
            } else {
                item.title = "Snooze 30 min"
            }
        }
        if let pres = presentationMenuItem {
            pres.state = store.presentationModeEnabled ? .on : .off
            pres.title = store.presentationModeEnabled
                ? "Resume from Presentation Mode"
                : "Pause All (Presentation Mode)"
        }
    }

    @objc private func togglePresentationMode() {
        store?.presentationModeEnabled.toggle()
    }

    @objc private func toggleSnooze() {
        guard let store else { return }
        if store.isSnoozed {
            store.resumeFromSnooze()
        } else {
            store.snooze(minutes: 30)
        }
    }

    @objc private func toggleMute() {
        store?.isMuted.toggle()
    }

    @objc private func toggleVoice() {
        store?.toggleVoiceListening()
    }

    @objc private func toggleCockpit() {
        notchController?.toggleExpanded()
    }

    @objc private func openWelcomeSetup() {
        welcomeController?.show()
    }

    @objc private func openSettingsWindow() {
        settingsController?.show()
    }

    @objc private func pairPhone() {
        notchController?.openPairing()
    }

    @objc private func cycleNoise() {
        store?.cycleNoiseMode()
    }

    @objc private func reconnectEarbuds() {
        store?.reconnect()
    }

    func applicationWillTerminate(_ notification: Notification) {
        store?.releaseAwakeAssertionOnQuit()
    }

    @objc private func quitApp() {
        store?.releaseAwakeAssertionOnQuit()
        NSApplication.shared.terminate(nil)
    }
}
