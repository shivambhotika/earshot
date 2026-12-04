import Foundation

public enum RiskTier: String, Codable, Equatable, Sendable, CaseIterable {
    case safe
    case standard
    case elevated
    case critical

    /// Hard non-bypassable guardrail: Elevated & Critical actions NEVER allow earbud tap/pinch or voice approval.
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
        (#"\brm\s+.*(-[a-zA-Z]*[rf][a-zA-Z]*|--recursive|--force)\b"#, "Recursive or forced file deletion"),
        (#"\bsudo\b"#, "Elevated root privilege command"),
        (#"\bgit\s+push\b.*(--force|-f\b|\+[^\s]+)"#, "Destructive force push"),
        (#"\bgit\s+reset\s+--hard\b"#, "Destructive hard git reset"),
        (#"\bgit\s+clean\b.*-[a-zA-Z]*f"#, "Destructive git clean"),
        (#"\bfind\b.*(-delete\b|-exec\b|-execdir\b)"#, "Destructive find delete/exec"),
        (#"\bxargs\b.*\b(rm|chmod|chown|kill|dd)\b"#, "Piped xargs destructive command"),
        (#"\b(drop\s+table|drop\s+database|truncate\s+table|delete\s+from)\b"#, "Destructive database statement"),
        (#"(curl|wget)\s+.*\|\s*(sh|bash|zsh)"#, "Remote script pipe execution"),
        (#"~/\.ssh|~/\.zshrc|~/\.bashrc|/etc/|/System/|/usr/local/bin"#, "Sensitive system, shell rc, or SSH path access"),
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
        "ls", "pwd", "cat", "head", "tail", "wc", "rg", "grep",
        "git status", "git diff", "git log", "git branch", "git show",
        "swift test", "swift build", "npm test", "npm run lint", "npm run test",
        "pnpm test", "yarn test", "pytest", "cargo test", "go test", "jest", "vitest",
        "echo", "which"
    ]

    private static let safeToolNames: Set<String> = [
        "read", "read_file", "glob", "grep", "ls", "list_dir", "search", "view_file"
    ]

    /// Shell metacharacters that can turn any innocent-looking prefix (`ls`, `echo`, `find`) into arbitrary execution or file overwrites.
    private static func containsShellMetacharacters(_ cmd: String) -> Bool {
        let forbiddenSubstrings = ["|", ">", "<", "$(", "`", ";", "&&", "||", "\n", "\r"]
        return forbiddenSubstrings.contains { cmd.contains($0) }
    }

    public static func classify(
        toolName: String,
        command: String,
        repoWhitelistedPrefixes: [String] = []
    ) -> RiskAssessment {
        let normalizedTool = toolName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmedCmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerCmd = trimmedCmd.lowercased()

        // 1. Critical ALWAYS wins (never overridable by whitelists)
        for rule in criticalPatterns {
            if lowerCmd.range(of: rule.regex, options: .regularExpression) != nil {
                return RiskAssessment(tier: .critical, reason: rule.reason)
            }
        }

        // 2. Elevated ALWAYS blocks hands-free approval
        for rule in elevatedPatterns {
            if lowerCmd.range(of: rule.regex, options: .regularExpression) != nil {
                return RiskAssessment(tier: .elevated, reason: rule.reason)
            }
        }

        // 3. Read-only tool calls (not Bash)
        if safeToolNames.contains(normalizedTool) {
            return RiskAssessment(tier: .safe, reason: "Read-only inspection tool")
        }

        // 4. Shell metacharacters (pipes, redirects, command substitution, newlines) NEVER qualify as Safe!
        let hasMeta = containsShellMetacharacters(trimmedCmd)
        if !hasMeta {
            for prefix in repoWhitelistedPrefixes where !prefix.isEmpty {
                if lowerCmd.hasPrefix(prefix.lowercased()) {
                    return RiskAssessment(tier: .safe, reason: "Whitelisted repo command")
                }
            }

            for prefix in safeCommandPrefixes {
                if lowerCmd == prefix || lowerCmd.hasPrefix(prefix + " ") {
                    return RiskAssessment(tier: .safe, reason: "Routine read-only or test command")
                }
            }
        }

        // 5. Default to Standard (file edits, installs, local builds, piped/redirected shell commands)
        return RiskAssessment(
            tier: .standard,
            reason: hasMeta ? "Shell pipeline, redirect, or subshell command" : "Workspace modification or build command"
        )
    }
}
