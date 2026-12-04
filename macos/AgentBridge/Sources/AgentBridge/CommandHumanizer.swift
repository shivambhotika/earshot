import Foundation

/// Converts raw terminal commands and tool invocations into concise, natural 3–5 second spoken briefs.
public enum CommandHumanizer {
    public static func humanize(
        agentName: String,
        repoName: String,
        toolName: String,
        command: String,
        risk: RiskTier,
        approveGesturePhrase: String = "Double-tap",
        approvalNumber: Int = 0
    ) -> String {
        let agent = agentName.isEmpty ? "Agent" : agentName
        let repo = repoName.isEmpty ? "workspace" : repoName
        let lower = command.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let lowerTool = toolName.lowercased()
        let prefix = approvalNumber > 0 ? "Approval \(approvalNumber). " : ""

        if risk == .critical {
            return "\(prefix)Critical command in \(repo). Review on screen."
        }
        if risk == .elevated {
            return "\(prefix)Elevated action in \(repo). Review on screen."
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
        } else if lowerTool.contains("edit") || lowerTool.contains("write") || lowerTool == "multiedit" || lowerTool == "notebookedit" {
            actionSummary = "edit a file"
        } else {
            let shortCmd = command
                .split(separator: " ")
                .prefix(3)
                .joined(separator: " ")
            actionSummary = shortCmd.isEmpty ? "run \(toolName)" : "run \(shortCmd)"
        }

        if risk == .safe {
            return "\(prefix)\(agent) in \(repo) wants to \(actionSummary). \(approveGesturePhrase) twice to approve."
        }
        return "\(prefix)\(agent) in \(repo) wants to \(actionSummary)."
    }

    /// Short, secret-free session activity label for Active Sessions (never echoes raw arguments, URLs, or tokens).
    public static func shortActivity(toolName: String, command: String) -> String {
        let lower = command.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let lowerTool = toolName.lowercased()
        if lower.hasPrefix("swift test") || lower.hasPrefix("npm test") || lower.hasPrefix("pytest") || lower.hasPrefix("cargo test") || lower.hasPrefix("go test") {
            return "Running tests"
        }
        if lower.hasPrefix("swift build") || lower.hasPrefix("npm run build") || lower.hasPrefix("cargo build") {
            return "Building the project"
        }
        if lower.hasPrefix("git commit") { return "Creating a git commit" }
        if lower.hasPrefix("git status") || lower.hasPrefix("git diff") { return "Checking git status" }
        if lower.hasPrefix("git push") { return "Pushing commits" }
        if lower.hasPrefix("npm install") || lower.hasPrefix("pnpm install") || lower.hasPrefix("yarn add") {
            return "Installing packages"
        }
        if lowerTool.contains("edit") || lowerTool.contains("write") || lowerTool == "multiedit" || lowerTool == "notebookedit" {
            return "Editing a file"
        }
        if lowerTool == "bash" || lowerTool == "shell" {
            return "Running a shell command"
        }
        return "Using \(toolName.isEmpty ? "a tool" : toolName)"
    }
}
