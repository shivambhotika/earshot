import Foundation

public enum VoiceIntent: Equatable, Sendable {
    case status
    case approve
    case deny
    case approveAllSafe
    case steer(agentHint: String?, instruction: String)
    case unknown(transcript: String)
}

/// Deterministic, zero-latency local intent parser for hands-free Voice Steering (Phase 2).
public enum VoiceIntentParser {
    public static func parse(_ rawTranscript: String) -> VoiceIntent {
        let trimmed = rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        guard !lower.isEmpty else { return .unknown(transcript: "") }

        if lower == "status" || lower.contains("what's running") || lower.contains("agent status") || lower.contains("what is pending") {
            return .status
        }
        if lower.contains("approve all safe") || lower.contains("approve safe") {
            return .approveAllSafe
        }
        if lower == "approve" || lower == "allow" || lower == "yes" || lower == "go ahead" {
            return .approve
        }
        if lower == "deny" || lower == "reject" || lower == "no" || lower == "cancel" || lower == "stop" {
            return .deny
        }
        if lower.hasPrefix("tell ") {
            let remainder = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if let toRange = remainder.range(of: " to ", options: .caseInsensitive) {
                let agent = String(remainder[..<toRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                let instruction = String(remainder[toRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                return .steer(agentHint: agent.isEmpty ? nil : agent, instruction: instruction)
            }
            return .steer(agentHint: nil, instruction: remainder)
        }
        return .unknown(transcript: trimmed)
    }
}
