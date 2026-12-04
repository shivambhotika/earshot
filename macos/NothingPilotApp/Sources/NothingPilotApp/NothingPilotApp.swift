import AppKit
import SwiftUI

@main
@MainActor
final class NothingPilotApplication: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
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
                mark.accessibilityDescription = "Nothing Pilot"
                button.image = mark
            } else {
                button.image = NSImage(systemSymbolName: "earbuds", accessibilityDescription: "Nothing Pilot")
            }
        }

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Toggle Notch Cockpit (⌥⇧Space)", action: #selector(toggleCockpit), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Mute / Unmute All Voice", action: #selector(toggleMute), keyEquivalent: "m"))
        menu.addItem(NSMenuItem(title: "Cycle Noise Control (⌥⇧A)", action: #selector(cycleNoise), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Voice Steer / Listen (⌥⇧V)", action: #selector(toggleVoice), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Reconnect Earbuds", action: #selector(reconnectEarbuds), keyEquivalent: "r"))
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

    @objc private func toggleMute() {
        store?.isMuted.toggle()
    }

    @objc private func toggleVoice() {
        store?.toggleVoiceListening()
    }

    @objc private func toggleCockpit() {
        notchController?.toggleExpanded()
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
