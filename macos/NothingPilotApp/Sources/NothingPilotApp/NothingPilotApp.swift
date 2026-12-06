import AppKit
import SwiftUI
import AgentBridge

@main
@MainActor
final class NothingPilotApplication: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var snoozeMenuItem: NSMenuItem?
    private var store: PilotStore?
    private var notchController: NotchWindowController?

    static func main() {
        let app = NSApplication.shared
        let delegate = NothingPilotApplication()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance guard: prevent duplicate menu bar icons & port 47321 / RFCOMM conflicts
        let myPID = ProcessInfo.processInfo.processIdentifier
        let bundleID = Bundle.main.bundleIdentifier ?? "com.nothingpilot.app"
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != myPID }
        if !others.isEmpty {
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

        setupMenuBar()
        setupKeyboardShortcuts()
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
        let showItem = NSMenuItem(title: "Show cockpit", action: #selector(toggleCockpit), keyEquivalent: " ")
        showItem.keyEquivalentModifierMask = [.option, .shift]
        menu.addItem(showItem)

        let muteItem = NSMenuItem(title: "Mute voice", action: #selector(toggleMute), keyEquivalent: "m")
        muteItem.keyEquivalentModifierMask = [.command]
        menu.addItem(muteItem)

        let snoozeItem = NSMenuItem(title: "Snooze 30 min", action: #selector(toggleSnooze), keyEquivalent: "")
        self.snoozeMenuItem = snoozeItem
        menu.addItem(snoozeItem)

        let noiseItem = NSMenuItem(title: "Change noise control", action: #selector(cycleNoise), keyEquivalent: "a")
        noiseItem.keyEquivalentModifierMask = [.option, .shift]
        menu.addItem(noiseItem)

        let voiceItem = NSMenuItem(title: "Talk to Pilot", action: #selector(toggleVoice), keyEquivalent: "v")
        voiceItem.keyEquivalentModifierMask = [.option, .shift]
        menu.addItem(voiceItem)

        menu.addItem(NSMenuItem(title: "Pair phone…", action: #selector(pairPhone), keyEquivalent: ""))

        menu.addItem(NSMenuItem.separator())
        let reconnectItem = NSMenuItem(title: "Reconnect buds", action: #selector(reconnectEarbuds), keyEquivalent: "r")
        reconnectItem.keyEquivalentModifierMask = [.command]
        menu.addItem(reconnectItem)

        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit Nothing Pilot", action: #selector(quitApp), keyEquivalent: "q"))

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
            }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let store, let item = snoozeMenuItem else { return }
        if store.isSnoozed {
            item.title = "Resume alerts (\(store.snoozeRemainingMinutes) min left)"
        } else {
            item.title = "Snooze 30 min"
        }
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

    @objc private func pairPhone() {
        notchController?.openPairing()
    }

    @objc private func cycleNoise() {
        store?.cycleNoiseMode()
    }

    @objc private func reconnectEarbuds() {
        store?.reconnect()
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}
