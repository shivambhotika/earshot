import Foundation
import AppKit
import ServiceManagement
import LocalAuthentication
import AVFoundation
import Speech
import EventKit
import AgentBridge

/// Real macOS Touch ID / password authenticator for Critical approvals.
public struct LocalAuthenticationGate: CriticalAuthenticator {
    public init() {}

    public static var isAvailable: Bool {
        var err: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &err)
    }

    public func authenticate(reason: String) async -> Bool {
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
            return false
        }
        return await withCheckedContinuation { cont in
            ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
                cont.resume(returning: success)
            }
        }
    }
}

/// Manages `SMAppService.mainApp` for Launch at Login (macOS 13+).
@MainActor
public enum LoginItemManager {
    public enum Status: String, Equatable {
        case enabled
        case disabled
        case requiresApproval
    }

    public static func currentStatus() -> Status {
        switch SMAppService.mainApp.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        default: return .disabled
        }
    }

    @discardableResult
    public static func setEnabled(_ enabled: Bool) -> Status {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Fall through and return actual SMAppService status
        }
        return currentStatus()
    }

    public static func openLoginItemsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Opens a repository folder in Finder or Terminal.
@MainActor
public enum RepoOpener {
    public static func openInFinder(_ path: String) {
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    public static func openInTerminal(_ path: String) {
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-a", "Terminal", path]
        try? proc.run()
    }
}

public enum HealthStatus: String, Equatable, Sendable {
    case ok = "[OK]"
    case fix = "[FIX]"
    case off = "[OFF]"
}

public struct HealthCheckItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let status: HealthStatus
    public let detail: String
    public let isBlocking: Bool
    public let fixLabel: String?
    public let fixActionID: String?
}

@MainActor
public enum HealthCheckRunner {
    public static func runAll(store: PilotStore) -> [HealthCheckItem] {
        var items: [HealthCheckItem] = []

        // 1. Bluetooth permission
        items.append(HealthCheckItem(
            id: "bluetooth",
            title: "Bluetooth",
            status: store.deviceState.isConnected ? .ok : .off,
            detail: store.deviceState.isConnected ? (store.deviceState.deviceName ?? "Connected") : "No buds connected",
            isBlocking: false,
            fixLabel: store.deviceState.isConnected ? nil : "OPEN",
            fixActionID: "prefs:bluetooth"
        ))

        // 2. Microphone permission
        let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        items.append(HealthCheckItem(
            id: "mic",
            title: "Microphone",
            status: micStatus == .authorized ? .ok : .fix,
            detail: micStatus == .authorized ? "Allowed" : "Needed for voice commands",
            isBlocking: false,
            fixLabel: micStatus == .authorized ? nil : "OPEN",
            fixActionID: "prefs:mic"
        ))

        // 3. Speech recognition permission
        let speechStatus = SFSpeechRecognizer.authorizationStatus()
        items.append(HealthCheckItem(
            id: "speech",
            title: "Speech recognition",
            status: speechStatus == .authorized ? .ok : .off,
            detail: speechStatus == .authorized ? "On-device ready" : "Optional for voice steer",
            isBlocking: false,
            fixLabel: speechStatus == .authorized ? nil : "OPEN",
            fixActionID: "prefs:speech"
        ))

        // 4. Automation (media players)
        items.append(HealthCheckItem(
            id: "automation",
            title: "Media automation",
            status: store.media.state.jsBlockedBrowser == nil ? .ok : .fix,
            detail: store.media.state.jsBlockedBrowser.map { "Enable Apple Events JS in \($0)" } ?? "Spotify, Music & browsers",
            isBlocking: false,
            fixLabel: store.media.state.jsBlockedBrowser == nil ? nil : "OPEN",
            fixActionID: "prefs:automation"
        ))

        // 5. Calendar permission
        let calAuth = EKEventStore.authorizationStatus(for: .event)
        let calOK = calAuth == .fullAccess
        items.append(HealthCheckItem(
            id: "calendar",
            title: "Calendar (meetings)",
            status: calOK ? .ok : .off,
            detail: calOK ? "Meeting aware ready" : "Optional — off by default",
            isBlocking: false,
            fixLabel: calOK ? nil : "OPEN",
            fixActionID: "prefs:calendar"
        ))

        // 6. Claude Code hooks
        let claudeSettingsPath = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json").path
        let hooksInstalled = (try? String(contentsOfFile: claudeSettingsPath, encoding: .utf8))?.contains("claude-hook.sh") == true
        items.append(HealthCheckItem(
            id: "claude_hooks",
            title: "Claude Code hooks",
            status: hooksInstalled ? .ok : .fix,
            detail: hooksInstalled ? "Installed" : "Not installed yet",
            isBlocking: true,
            fixLabel: hooksInstalled ? nil : "INSTALL",
            fixActionID: "install:claude"
        ))

        // 7. Other agents (Cursor / Codex / Gemini)
        let otherCount = store.installedHarnesses.filter { !$0.lowercased().contains("claude") }.count
        items.append(HealthCheckItem(
            id: "other_agents",
            title: "Other agents (MCP)",
            status: otherCount > 0 ? .ok : .off,
            detail: otherCount > 0 ? "\(otherCount) detected" : "None detected",
            isBlocking: false,
            fixLabel: nil,
            fixActionID: nil
        ))

        // 8. Bridge port 47321
        items.append(HealthCheckItem(
            id: "bridge",
            title: "Bridge port 47321",
            status: store.isBridgeRunning ? .ok : .fix,
            detail: store.isBridgeRunning ? "Listening on 127.0.0.1:47321" : "Port 47321 in use",
            isBlocking: true,
            fixLabel: nil,
            fixActionID: nil
        ))

        // 9. Buds connected
        items.append(HealthCheckItem(
            id: "buds",
            title: "Nothing / CMF buds",
            status: store.deviceState.isConnected ? .ok : .off,
            detail: store.deviceState.isConnected ? (store.deviceState.deviceName ?? "Linked") : "Not connected",
            isBlocking: false,
            fixLabel: store.deviceState.isConnected ? nil : "OPEN",
            fixActionID: "prefs:bluetooth"
        ))

        // 10. Phone paired
        let phoneOK = store.agentSnapshot.lastPairedDevice != nil || store.hasEverPairedPhone
        items.append(HealthCheckItem(
            id: "phone",
            title: "Phone companion",
            status: phoneOK ? .ok : .off,
            detail: store.agentSnapshot.lastPairedDevice.map { "\($0.family) paired" } ?? (phoneOK ? "Previously paired" : "Not paired yet"),
            isBlocking: false,
            fixLabel: phoneOK ? nil : "PAIR",
            fixActionID: "open:pairing"
        ))

        // 11. CLI installed
        let cliPath = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/pilot").path
        let cliOK = FileManager.default.fileExists(atPath: cliPath)
        items.append(HealthCheckItem(
            id: "cli",
            title: "Command line tool (pilot)",
            status: cliOK ? .ok : .off,
            detail: cliOK ? "~/.local/bin/pilot" : "Not installed",
            isBlocking: false,
            fixLabel: cliOK ? nil : "INSTALL",
            fixActionID: "install:cli"
        ))

        // 12. Login item
        let login = LoginItemManager.currentStatus()
        items.append(HealthCheckItem(
            id: "login_item",
            title: "Open at login",
            status: login == .enabled ? .ok : (login == .requiresApproval ? .fix : .off),
            detail: login == .enabled ? "Enabled" : (login == .requiresApproval ? "Needs approval in System Settings" : "Off"),
            isBlocking: false,
            fixLabel: login == .requiresApproval ? "OPEN" : nil,
            fixActionID: "prefs:login"
        ))

        return items
    }

    public static func openSystemSettings(for actionID: String) {
        let map: [String: String] = [
            "prefs:bluetooth": "x-apple.systempreferences:com.apple.BluetoothSettings",
            "prefs:mic": "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone",
            "prefs:speech": "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition",
            "prefs:automation": "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation",
            "prefs:calendar": "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars",
            "prefs:login": "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
        ]
        if let raw = map[actionID], let url = URL(string: raw) {
            NSWorkspace.shared.open(url)
        }
    }
}
