import Foundation

/// Converts raw terminal commands and tool invocations into concise, natural 3–5 second spoken briefs.
public enum CommandHumanizer {
    public static func humanize(
        agentName: String,
        repoName: String,
        toolName: String,
        command: String,
        risk: RiskTier,
        approveGesturePhrase: String = "Double-tap"
    ) -> String {
        let agent = agentName.isEmpty ? "Agent" : agentName
        let repo = repoName.isEmpty ? "workspace" : repoName
        let lower = command.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if risk == .critical {
            return "Critical command blocked in \(repo). Review on screen."
        }
        if risk == .elevated {
            return "Elevated action in \(repo). Review on screen."
        }

        let actionSummary: String
        if lower.hasPrefix("swift test") || lower.hasPrefix("npm test") || lower.hasPrefix("pytest") || lower.hasPrefix("cargo test") || lower.hasPrefix("go test") {
            actionSummary = "run tests"
        } else if lower.hasPrefix("swift build") || lower.hasPrefix("npm run build") || lower.hasPrefix("cargo build") {
            actionSummary = "build the project"
        } else if lower.hasPrefix("git commit") {
            actionSummary = "create a git commit"
        } else if lower.hasPrefix("git status") || lower.hasPrefix("git diff") {
            actionSummary = "check git status"
        } else if lower.hasPrefix("npm install") || lower.hasPrefix("pnpm install") || lower.hasPrefix("yarn add") {
            actionSummary = "install packages"
        } else if toolName.lowercased().contains("edit") || toolName.lowercased().contains("write") {
            actionSummary = "edit a file"
        } else {
            let shortCmd = command
                .split(separator: " ")
                .prefix(3)
                .joined(separator: " ")
            actionSummary = shortCmd.isEmpty ? "run \(toolName)" : "run \(shortCmd)"
        }

        if risk == .safe {
            return "\(agent) in \(repo) wants to \(actionSummary). \(approveGesturePhrase) to approve."
        }
        return "\(agent) in \(repo) wants to \(actionSummary)."
    }
}
