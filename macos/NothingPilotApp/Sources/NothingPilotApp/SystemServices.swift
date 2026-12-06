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
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var items: [HealthCheckItem] = []

        // 1. App running
        items.append(HealthCheckItem(
            id: "app_running",
            title: "App running",
            status: .ok,
            detail: "\(Brand.appName) \(Brand.version)",
            isBlocking: false,
            fixLabel: nil,
            fixActionID: nil
        ))

        // 2. Server listening
        items.append(HealthCheckItem(
            id: "server_listening",
            title: "Server listening",
            status: store.isBridgeRunning ? .ok : .fix,
            detail: store.isBridgeRunning ? "Listening on 127.0.0.1:\(store.pairing.port)" : PlainErrorFormatter.format(.portInUse).message,
            isBlocking: true,
            fixLabel: store.isBridgeRunning ? nil : "RESTART",
            fixActionID: "restart:bridge"
        ))

        // 3. Hooks installed (per agent)
        let installedAgents = store.installedAgentStatuses.filter { $0.value }.map { $0.key.capitalized }.sorted()
        items.append(HealthCheckItem(
            id: "hooks",
            title: "Hooks installed",
            status: !installedAgents.isEmpty ? .ok : .fix,
            detail: installedAgents.isEmpty ? "No agent hooks installed yet" : installedAgents.joined(separator: ", "),
            isBlocking: true,
            fixLabel: installedAgents.isEmpty ? "INSTALL" : nil,
            fixActionID: "install:claude"
        ))

        // 4. MCP registered
        let claudeText = (try? String(contentsOf: home.appendingPathComponent(".claude/settings.json"), encoding: .utf8)) ?? ""
        let cursorText = (try? String(contentsOf: home.appendingPathComponent(".cursor/mcp.json"), encoding: .utf8)) ?? ""
        let geminiText = (try? String(contentsOf: home.appendingPathComponent(".gemini/settings.json"), encoding: .utf8)) ?? ""
        let mcpOK = claudeText.contains("\"\(Brand.mcpServerKey)\"") || cursorText.contains("\"\(Brand.mcpServerKey)\"") || geminiText.contains("\"\(Brand.mcpServerKey)\"") || claudeText.contains("\"nothing-pilot\"")
        items.append(HealthCheckItem(
            id: "mcp",
            title: "MCP registered",
            status: mcpOK ? .ok : .fix,
            detail: mcpOK ? "\(Brand.cliName) mcp configured" : "Not registered yet",
            isBlocking: false,
            fixLabel: mcpOK ? nil : "INSTALL",
            fixActionID: "install:claude"
        ))

        // 5. Headphones connected
        let hasHeadphones = store.deviceState.isConnected || (store.standardBluetoothAudioName?.isEmpty == false)
        items.append(HealthCheckItem(
            id: "headphones",
            title: "Headphones connected",
            status: hasHeadphones ? .ok : .off,
            detail: store.headphoneCapabilityLine,
            isBlocking: false,
            fixLabel: hasHeadphones ? nil : "BLUETOOTH",
            fixActionID: "prefs:bluetooth"
        ))

        // 6. Phone last seen
        let phoneOK = !store.pairedDevices.isEmpty || store.agentSnapshot.lastPairedDevice != nil
        let phoneDetail: String = {
            if let dev = store.pairedDevices.first {
                let rel = RelativeDateTimeFormatter().localizedString(for: dev.lastSeenAt, relativeTo: Date())
                return "\(dev.name) · \(rel)"
            }
            if let last = store.agentSnapshot.lastPairedDevice {
                return "\(last.family) connected"
            }
            return "Optional — no phone paired"
        }()
        items.append(HealthCheckItem(
            id: "phone",
            title: "Phone last seen",
            status: phoneOK ? .ok : .off,
            detail: phoneDetail,
            isBlocking: false,
            fixLabel: phoneOK ? nil : "PAIR",
            fixActionID: "open:pairing"
        ))

        // 7. Notarized signature valid
        let bundlePath = Bundle.main.bundlePath
        var notarizedOK = false
        if bundlePath.hasSuffix(".app") {
            let sp = Process()
            sp.executableURL = URL(fileURLWithPath: "/usr/sbin/spctl")
            sp.arguments = ["--assess", "--type", "execute", bundlePath]
            sp.standardOutput = Pipe()
            sp.standardError = Pipe()
            try? sp.run()
            sp.waitUntilExit()
            notarizedOK = (sp.terminationStatus == 0)
        }
        items.append(HealthCheckItem(
            id: "notarized",
            title: "Notarized signature valid",
            status: notarizedOK ? .ok : .off,
            detail: notarizedOK ? "Verified by Apple Gatekeeper" : "Local or beta build",
            isBlocking: false,
            fixLabel: nil,
            fixActionID: nil
        ))

        // 8. Keychain readable
        let kc = PairingKeychainStore.loadBasePairingKey()
        let kcOK = (kc.key != nil) || !kc.needsRepair
        items.append(HealthCheckItem(
            id: "keychain",
            title: "Keychain readable",
            status: kcOK ? .ok : .fix,
            detail: kcOK ? "Pairing secrets stored in macOS Keychain" : "Re-pair your phone to refresh Keychain access",
            isBlocking: !kcOK,
            fixLabel: kcOK ? nil : "PAIR",
            fixActionID: "open:pairing"
        ))

        // 9. Update channel
        items.append(HealthCheckItem(
            id: "update_channel",
            title: "Update channel",
            status: .ok,
            detail: store.updateChannel.capitalized,
            isBlocking: false,
            fixLabel: "CHECK",
            fixActionID: "check:updates"
        ))

        // 10. Free port
        items.append(HealthCheckItem(
            id: "port",
            title: "Free port (47321)",
            status: store.isBridgeRunning ? .ok : .fix,
            detail: store.isBridgeRunning ? "Owned by \(Brand.appName)" : "Port 47321 is busy",
            isBlocking: !store.isBridgeRunning,
            fixLabel: store.isBridgeRunning ? nil : "RESTART",
            fixActionID: "restart:bridge"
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
