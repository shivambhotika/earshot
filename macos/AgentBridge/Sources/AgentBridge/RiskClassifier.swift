import Foundation

public enum RiskTier: String, Codable, Equatable, Sendable, CaseIterable {
    case safe
    case standard
    case elevated
    case critical

    /// Hard non-bypassable guardrail: Elevated & Critical actions NEVER allow earbud pinch or voice approval.
    public var allowsPinchApproval: Bool {
        self == .safe
    }

    public var allowsVoiceApproval: Bool {
        self == .safe || self == .standard
    }

    public var displayBadge: String {
        switch self {
        case .safe: return "SAFE"
        case .standard: return "STANDARD"
        case .elevated: return "ELEVATED"
        case .critical: return "CRITICAL"
        }
    }
}

public struct RiskAssessment: Equatable, Sendable {
    public let tier: RiskTier
    public let reason: String

    public init(tier: RiskTier, reason: String) {
        self.tier = tier
        self.reason = reason
    }
}

/// Deterministic, <1ms local risk classifier for AI agent tool calls and shell commands.
public enum RiskClassifier {
    private static let criticalPatterns: [(regex: String, reason: String)] = [
        (#"\brm\s+-[a-zA-Z]*[rf][a-zA-Z]*\b"#, "Recursive or forced file deletion"),
        (#"\bsudo\b"#, "Elevated root privilege command"),
        (#"\bgit\s+push\b.*(--force|-f\b)"#, "Destructive force push"),
        (#"\bgit\s+reset\s+--hard\b"#, "Destructive hard git reset"),
        (#"\b(drop\s+table|drop\s+database|truncate\s+table|delete\s+from)\b"#, "Destructive database statement"),
        (#"(curl|wget)\s+.*\|\s*(sh|bash|zsh)"#, "Remote script pipe execution"),
        (#"~/\.ssh|/etc/|/System/|/usr/local/bin"#, "Sensitive system or SSH path access"),
        (#"\bchmod\s+777\b|\bchown\b"#, "System permission modification")
    ]

    private static let elevatedPatterns: [(regex: String, reason: String)] = [
        (#"\bgit\s+push\b"#, "Pushing commits to remote repository"),
        (#"\.env\b|secrets?\b|credentials?\b"#, "Environment or secret file access"),
        (#"\bdocker\b|\bkubectl\b|\bterraform\b"#, "Infrastructure or container operation"),
        (#"\b(npm|cargo|pip|brew)\s+publish\b"#, "Package registry publish"),
        (#"\bcurl\s+.*(-X\s*(POST|PUT|DELETE|PATCH)|--data|-d\b)"#, "Outbound mutating HTTP request")
    ]

    private static let safeCommandPrefixes: [String] = [
        "ls", "pwd", "cat", "head", "tail", "wc", "find", "rg", "grep",
        "git status", "git diff", "git log", "git branch", "git show",
        "swift test", "swift build", "npm test", "npm run lint", "npm run test",
        "pnpm test", "yarn test", "pytest", "cargo test", "go test", "jest", "vitest",
        "echo", "which", "env"
    ]

    private static let safeToolNames: Set<String> = [
        "read", "read_file", "glob", "grep", "ls", "list_dir", "search", "view_file"
    ]

    public static func classify(
        toolName: String,
        command: String,
        repoWhitelistedPrefixes: [String] = []
    ) -> RiskAssessment {
        let normalizedTool = toolName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmedCmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerCmd = trimmedCmd.lowercased()

        // 1. Critical always wins (never overridable by whitelists)
        for rule in criticalPatterns {
            if lowerCmd.range(of: rule.regex, options: .regularExpression) != nil {
                return RiskAssessment(tier: .critical, reason: rule.reason)
            }
        }

        // 2. Elevated always blocks hands-free approval
        for rule in elevatedPatterns {
            if lowerCmd.range(of: rule.regex, options: .regularExpression) != nil {
                return RiskAssessment(tier: .elevated, reason: rule.reason)
            }
        }

        // 3. Read-only tool calls
        if safeToolNames.contains(normalizedTool) {
            return RiskAssessment(tier: .safe, reason: "Read-only inspection tool")
        }

        // 4. Per-repo user-whitelisted safe commands
        for prefix in repoWhitelistedPrefixes where !prefix.isEmpty {
            if lowerCmd.hasPrefix(prefix.lowercased()) {
                return RiskAssessment(tier: .safe, reason: "Whitelisted repo command")
            }
        }

        // 5. Known safe shell commands (only if not chaining dangerous subcommands)
        if !lowerCmd.contains(";") && !lowerCmd.contains("&&") && !lowerCmd.contains("||") {
            for prefix in safeCommandPrefixes {
                if lowerCmd == prefix || lowerCmd.hasPrefix(prefix + " ") {
                    return RiskAssessment(tier: .safe, reason: "Routine read-only or test command")
                }
            }
        }

        // 6. Default to Standard (file edits, installs, local builds, git commits)
        return RiskAssessment(tier: .standard, reason: "Workspace modification or build command")
    }
}
