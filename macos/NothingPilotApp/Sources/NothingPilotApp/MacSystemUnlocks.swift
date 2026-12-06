import AppKit
import AVFoundation
import Foundation
import IOKit.pwr_mgt
import ServiceManagement
import Speech
import AgentBridge

/// Native macOS Launch at Login controller (macOS 13+ SMAppService).
@MainActor
public enum LaunchAtLoginManager {
    public static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    @discardableResult
    public static func setEnabled(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }
            return SMAppService.mainApp.status == .enabled
        } catch {
            return SMAppService.mainApp.status == .enabled
        }
    }
}

/// Prevents Mac idle sleep ONLY while an AI coding agent is actively running or waiting for approval.
/// Automatically releases the IOKit assertion the moment all agents go idle.
@MainActor
public final class AgentAwakeAssertionManager {
    private var assertionID: IOPMAssertionID = 0
    public private(set) var isHoldingAssertion: Bool = false

    public init() {}

    public func update(enabled: Bool, hasActiveAgentWork: Bool) {
        let shouldHold = enabled && hasActiveAgentWork
        if shouldHold && !isHoldingAssertion {
            var id: IOPMAssertionID = 0
            let reason = "Earshot: Active AI coding agent session" as CFString
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason,
                &id
            )
            if result == kIOReturnSuccess {
                assertionID = id
                isHoldingAssertion = true
            }
        } else if !shouldHold && isHoldingAssertion {
            release()
        }
    }

    public func release() {
        guard isHoldingAssertion else { return }
        IOPMAssertionRelease(assertionID)
        assertionID = 0
        isHoldingAssertion = false
    }
}

/// Subtle Force Touch trackpad haptics for tactile confirmation on MacBook trackpads.
@MainActor
public enum TrackpadHaptics {
    public static func approve(enabled: Bool) {
        guard enabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    public static func deny(enabled: Bool) {
        guard enabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }

    public static func criticalHoldComplete(enabled: Bool) {
        guard enabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}

/// Live macOS permission status checks + 1-click System Settings deep links.
@MainActor
public enum MacPermissionsHelper {
    public struct PermissionRow: Identifiable, Sendable {
        public let id: String
        public let title: String
        public let subtitle: String
        public let granted: Bool?
        public let settingsURL: String
    }

    public static func currentRows() -> [PermissionRow] {
        let axGranted = AXIsProcessTrusted()
        let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        let micGranted: Bool? = (micStatus == .authorized) ? true : (micStatus == .denied || micStatus == .restricted ? false : nil)
        let speechStatus = SFSpeechRecognizer.authorizationStatus()
        let speechGranted: Bool? = (speechStatus == .authorized) ? true : (speechStatus == .denied || speechStatus == .restricted ? false : nil)

        return [
            PermissionRow(
                id: "accessibility",
                title: "Accessibility",
                subtitle: "Global shortcuts (⌥⇧Space, ⌥⇧Y/N/Z) & IDE focus",
                granted: axGranted,
                settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            ),
            PermissionRow(
                id: "microphone",
                title: "Microphone",
                subtitle: "Push-to-Steer voice instructions",
                granted: micGranted,
                settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
            ),
            PermissionRow(
                id: "speech",
                title: "Speech Recognition",
                subtitle: "On-device dictation (never sent to cloud)",
                granted: speechGranted,
                settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"
            ),
            PermissionRow(
                id: "bluetooth",
                title: "Bluetooth",
                subtitle: "Earbuds ANC, battery & head gestures",
                granted: nil,
                settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
            ),
            PermissionRow(
                id: "localnetwork",
                title: "Local Network",
                subtitle: "Pair your phone over Wi-Fi",
                granted: nil,
                settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork"
            ),
        ]
    }

    public static func openSettings(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }
}

/// Compact "While You Were Away" receipt entry for recent approvals, denials, and undos.
public struct ActivityReceipt: Identifiable, Sendable {
    public let id: String
    public let timestamp: Date
    public let agentName: String
    public let summary: String
    public let outcome: String // "APPROVED", "DENIED", "UNDONE"
    public let decidedBy: String

    public init(
        id: String = UUID().uuidString,
        timestamp: Date = Date(),
        agentName: String,
        summary: String,
        outcome: String,
        decidedBy: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.agentName = agentName
        self.summary = summary
        self.outcome = outcome
        self.decidedBy = decidedBy
    }
}

/// Extracts a compact 4-line inline diff preview for Edit/Write/Patch approval cards.
public enum InlineDiffExtractor {
    public struct DiffLine: Identifiable, Sendable {
        public let id: Int
        public let prefix: String // "+", "-", or " "
        public let text: String
    }

    public static func extract(from approval: PendingApproval, maxLines: Int = 4) -> [DiffLine] {
        let tool = approval.toolName.lowercased()
        let isEditTool = tool.contains("edit") || tool.contains("write") || tool.contains("patch") || tool.contains("replace")
        let raw = approval.rawCommand
        guard !raw.isEmpty else { return [] }

        let lines = raw.components(separatedBy: .newlines)
        var picked: [DiffLine] = []

        // First look for explicit unified diff lines (+/-)
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("+++"), !trimmed.hasPrefix("---") else { continue }
            if line.hasPrefix("+") || line.hasPrefix("-") {
                picked.append(DiffLine(id: picked.count, prefix: String(line.prefix(1)), text: String(line.dropFirst()).trimmingCharacters(in: .whitespaces)))
                if picked.count >= maxLines { break }
            }
        }
        if !picked.isEmpty { return picked }

        // Fallback for Edit/Write JSON or structured previews: show up to 4 compact lines
        guard isEditTool else { return [] }
        for line in lines where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            let clean = line.trimmingCharacters(in: .whitespaces)
            if clean.hasPrefix("old") || clean.contains("\"old_string\"") {
                picked.append(DiffLine(id: picked.count, prefix: "-", text: clean))
            } else if clean.hasPrefix("new") || clean.contains("\"new_string\"") {
                picked.append(DiffLine(id: picked.count, prefix: "+", text: clean))
            } else if lines.count > 1 {
                picked.append(DiffLine(id: picked.count, prefix: " ", text: clean))
            }
            if picked.count >= maxLines { break }
        }
        return picked
    }
}
