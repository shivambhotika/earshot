import Foundation

// MARK: - Part D6: Plain-English Error Messages (Zero Raw Error Codes in UI)

public enum EarshotUserErrorKind: String, CaseIterable, Sendable {
    case portInUse
    case differentWiFi
    case hotspotMode
    case macAsleep
    case nothingXHoldingConnection
    case noHeadphones
    case agentNotOnPath
    case invalidHookJSON
    case updateSignatureFailed
}

public struct EarshotUserError: Equatable, Sendable {
    public let kind: EarshotUserErrorKind
    public let message: String
    public let actionLabel: String

    public init(kind: EarshotUserErrorKind, message: String, actionLabel: String) {
        self.kind = kind
        self.message = message
        self.actionLabel = actionLabel
    }
}

public enum PlainErrorFormatter {
    public static func format(_ kind: EarshotUserErrorKind, detail: String? = nil) -> EarshotUserError {
        switch kind {
        case .portInUse:
            return EarshotUserError(
                kind: kind,
                message: "Another app is already using port 47321 on this Mac.",
                actionLabel: "Restart Earshot"
            )
        case .differentWiFi:
            return EarshotUserError(
                kind: kind,
                message: "Your phone and Mac appear to be on different Wi-Fi networks.",
                actionLabel: "Check Wi-Fi"
            )
        case .hotspotMode:
            return EarshotUserError(
                kind: kind,
                message: "Your Mac is on a personal hotspot. Re-scan the QR code or enable Tailscale so your phone can reach it.",
                actionLabel: "Show QR Code"
            )
        case .macAsleep:
            return EarshotUserError(
                kind: kind,
                message: "Your Mac went to sleep, so Earshot paused until it wakes up.",
                actionLabel: "Reconnect"
            )
        case .nothingXHoldingConnection:
            return EarshotUserError(
                kind: kind,
                message: "Another app (such as Nothing X) is holding the earbud control channel.",
                actionLabel: "Retry Connection"
            )
        case .noHeadphones:
            return EarshotUserError(
                kind: kind,
                message: "No Bluetooth headphones are connected. You can still approve from the notch or your phone.",
                actionLabel: "Open Bluetooth Settings"
            )
        case .agentNotOnPath:
            let name = (detail?.isEmpty == false) ? detail! : "Your AI agent"
            return EarshotUserError(
                kind: kind,
                message: "\(name) wasn't found in your PATH yet. Install it or open it once, then try again.",
                actionLabel: "Re-check Agents"
            )
        case .invalidHookJSON:
            let path = (detail?.isEmpty == false) ? detail! : "your agent config file"
            return EarshotUserError(
                kind: kind,
                message: "Could not read \(path) because it has a JSON syntax error. Earshot left your file untouched.",
                actionLabel: "Open File"
            )
        case .updateSignatureFailed:
            return EarshotUserError(
                kind: kind,
                message: "This update could not be verified and was not installed. Your current version is unchanged.",
                actionLabel: "Check Again"
            )
        }
    }

    /// Maps raw system / network / OSStatus errors into plain-English messages with zero raw error codes.
    public static func mapRawError(_ raw: String) -> EarshotUserError {
        let lower = raw.lowercased()
        if lower.contains("address already in use") || lower.contains("eaddrinuse") || lower.contains("47321") {
            return format(.portInUse)
        }
        if lower.contains("signature") || lower.contains("ed25519") || lower.contains("sha-256") || lower.contains("team id") {
            return format(.updateSignatureFailed)
        }
        if lower.contains("json") || lower.contains("decode") || lower.contains("parse") {
            return format(.invalidHookJSON)
        }
        if lower.contains("rfcomm") || lower.contains("busy") || lower.contains("nothing x") {
            return format(.nothingXHoldingConnection)
        }
        if lower.contains("hotspot") {
            return format(.hotspotMode)
        }
        if lower.contains("sleep") || lower.contains("timed out") {
            return format(.macAsleep)
        }
        return format(.differentWiFi)
    }
}
