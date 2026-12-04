import Foundation

/// Formats task durations into natural spoken phrases for completion summaries.
public enum DurationFormatter {
    /// Returns `nil` when duration is under 60 seconds (sound cue only, no speech).
    public static func formatNatural(_ seconds: TimeInterval) -> String? {
        guard seconds >= 60 else { return nil }
        if seconds < 90 { return "about a minute" }
        let totalMinutes = Int((seconds / 60.0).rounded())
        if totalMinutes < 60 {
            return totalMinutes == 1 ? "about a minute" : "\(totalMinutes) minutes"
        }
        let hours = totalMinutes / 60
        let remMinutes = totalMinutes % 60
        let hourText = hours == 1 ? "1 hour" : "\(hours) hours"
        if remMinutes == 0 { return hourText }
        let minText = remMinutes == 1 ? "1 minute" : "\(remMinutes) minutes"
        return "\(hourText) \(minText)"
    }

    public static func formatCompletionSpeech(
        agentName: String,
        repoName: String,
        durationSeconds: TimeInterval
    ) -> String? {
        guard let dur = formatNatural(durationSeconds) else { return nil }
        let agent = agentName.isEmpty ? "Agent" : agentName
        if repoName.isEmpty {
            return "\(agent) finished after \(dur)."
        }
        return "\(agent) finished in \(repoName) after \(dur)."
    }

    public static func formatCompact(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        if s < 60 { return "\(s)s" }
        let m = s / 60
        if m < 60 { return "\(m)m" }
        let h = m / 60
        let rem = m % 60
        return rem == 0 ? "\(h)h" : "\(h)h \(rem)m"
    }
}
