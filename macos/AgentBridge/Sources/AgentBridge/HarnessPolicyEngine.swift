import Foundation

// MARK: - Universal Per-Harness Granular Approval Policy Engine

public enum HarnessMode: String, Codable, CaseIterable, Sendable {
    case gate = "gate"
    case watchOnly = "watch_only"
    case off = "off"

    public var label: String {
        switch self {
        case .gate: return "GATE"
        case .watchOnly: return "WATCH"
        case .off: return "OFF"
        }
    }
}

public enum HarnessPreset: String, Codable, CaseIterable, Sendable {
    case strict = "strict"
    case balanced = "balanced"
    case handsFreeSafe = "hands_free_safe"
    case custom = "custom"

    public var label: String {
        switch self {
        case .strict: return "STRICT"
        case .balanced: return "BALANCED"
        case .handsFreeSafe: return "HANDS-FREE SAFE"
        case .custom: return "CUSTOM"
        }
    }

    public var summary: String {
        switch self {
        case .strict: return "Ask before every tool call, including reads and tests."
        case .balanced: return "Auto-allow read-only tools silently; gate edits, builds, shell, and MCP."
        case .handsFreeSafe: return "Auto-allow Safe steps silently; earbuds for Moderate; screen for Elevated/Critical."
        case .custom: return "Evaluates your custom rules first, then falls back to Balanced."
        }
    }
}

public enum PolicyRuleAction: String, Codable, CaseIterable, Sendable {
    case autoAllow = "auto_allow"
    case gate = "gate"
    case deny = "deny"

    public var label: String {
        switch self {
        case .autoAllow: return "AUTO-ALLOW"
        case .gate: return "GATE"
        case .deny: return "DENY"
        }
    }
}

public struct HarnessPolicyRule: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var label: String
    /// Pipe-separated tool names or `*` (e.g. `Read|Grep|Glob`, `Bash`, `mcp:postgres:*`, `*`).
    public var toolPattern: String
    /// Optional substring or regex matched against command/arguments.
    public var commandPattern: String?
    /// Optional glob matched against file path or command text (e.g. `docs/**`, `*.sql`, `infra/**`).
    public var pathGlob: String?
    /// Optional MCP server filter (e.g. `postgres`, `github`).
    public var mcpServer: String?
    public var action: PolicyRuleAction
    /// Optional risk tier override. Can ONLY raise risk tier above RiskClassifier's floor, NEVER lower it.
    public var overrideTier: RiskTier?
    public var silent: Bool

    public init(
        id: String = UUID().uuidString,
        label: String,
        toolPattern: String = "*",
        commandPattern: String? = nil,
        pathGlob: String? = nil,
        mcpServer: String? = nil,
        action: PolicyRuleAction = .gate,
        overrideTier: RiskTier? = nil,
        silent: Bool = true
    ) {
        self.id = id
        self.label = label
        self.toolPattern = toolPattern
        self.commandPattern = commandPattern
        self.pathGlob = pathGlob
        self.mcpServer = mcpServer
        self.action = action
        self.overrideTier = overrideTier
        self.silent = silent
    }
}

public struct HarnessPolicy: Identifiable, Codable, Equatable, Sendable {
    public var id: String { harnessID }
    public let harnessID: String
    public var displayName: String
    public var mode: HarnessMode
    public var preset: HarnessPreset
    public var rules: [HarnessPolicyRule]

    public init(
        harnessID: String,
        displayName: String,
        mode: HarnessMode = .gate,
        preset: HarnessPreset = .balanced,
        rules: [HarnessPolicyRule] = []
    ) {
        self.harnessID = harnessID
        self.displayName = displayName
        self.mode = mode
        self.preset = preset
        self.rules = rules
    }
}

public struct HarnessPolicyConfig: Codable, Equatable, Sendable {
    public var schema: Int
    public var defaultMode: HarnessMode
    public var defaultPreset: HarnessPreset
    public var harnesses: [String: HarnessPolicy]

    public init(
        schema: Int = 1,
        defaultMode: HarnessMode = .gate,
        defaultPreset: HarnessPreset = .balanced,
        harnesses: [String: HarnessPolicy] = HarnessPolicyConfig.builtInDefaults()
    ) {
        self.schema = schema
        self.defaultMode = defaultMode
        self.defaultPreset = defaultPreset
        self.harnesses = harnesses
    }

    public static let knownHarnesses: [(id: String, name: String, defaultMode: HarnessMode)] = [
        ("claude-code", "Claude Code", .gate),
        ("cursor", "Cursor", .gate),
        ("codex", "Codex CLI", .gate),
        ("gemini-cli", "Gemini CLI", .gate),
        ("opencode", "OpenCode", .gate),
        ("windsurf", "Windsurf", .gate),
        ("zed", "Zed", .gate),
        ("t3code", "T3 Code", .gate),
        ("cline", "Cline / Roo", .gate),
        ("mcp-proxy", "MCP Proxy", .gate),
    ]

    public static func builtInDefaults() -> [String: HarnessPolicy] {
        var map: [String: HarnessPolicy] = [:]
        for item in knownHarnesses {
            map[item.id] = HarnessPolicy(
                harnessID: item.id,
                displayName: item.name,
                mode: item.defaultMode,
                preset: .balanced,
                rules: []
            )
        }
        return map
    }

    public static func normalizeHarnessID(_ raw: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("claude") { return "claude-code" }
        if lower.contains("cursor") { return "cursor" }
        if lower.contains("codex") { return "codex" }
        if lower.contains("gemini") { return "gemini-cli" }
        if lower.contains("opencode") || lower.contains("open code") { return "opencode" }
        if lower.contains("windsurf") || lower.contains("cascade") { return "windsurf" }
        if lower == "zed" || lower.contains("zed ") { return "zed" }
        if lower.contains("t3") { return "t3code" }
        if lower.contains("cline") || lower.contains("roo") { return "cline" }
        if lower.contains("mcp") { return "mcp-proxy" }
        return lower.isEmpty ? "custom" : lower
    }
}

public enum PolicyDecisionAction: String, Equatable, Sendable {
    case autoAllow
    case passthrough
    case gate
    case deny
}

public struct PolicyEvaluationResult: Equatable, Sendable {
    public let action: PolicyDecisionAction
    public let effectiveTier: RiskTier
    public let matchedRuleLabel: String
    public let silent: Bool
    public let safetyFloorEnforced: Bool

    public init(
        action: PolicyDecisionAction,
        effectiveTier: RiskTier,
        matchedRuleLabel: String,
        silent: Bool = false,
        safetyFloorEnforced: Bool = false
    ) {
        self.action = action
        self.effectiveTier = effectiveTier
        self.matchedRuleLabel = matchedRuleLabel
        self.silent = silent
        self.safetyFloorEnforced = safetyFloorEnforced
    }
}

public final class HarnessPolicyEngine: @unchecked Sendable {
    private let lock = NSLock()
    private var config: HarnessPolicyConfig
    private let storageURL: URL?

    public static var defaultStorageURL: URL {
        PilotSecretStore.appSupportDir.appendingPathComponent("policies.json")
    }

    public init(config: HarnessPolicyConfig? = nil, storageURL: URL? = defaultStorageURL) {
        self.storageURL = storageURL
        if let config {
            self.config = config
        } else if let url = storageURL,
                  let data = try? Data(contentsOf: url),
                  let loaded = try? JSONDecoder().decode(HarnessPolicyConfig.self, from: data) {
            var merged = loaded
            for (k, v) in HarnessPolicyConfig.builtInDefaults() where merged.harnesses[k] == nil {
                merged.harnesses[k] = v
            }
            self.config = merged
        } else {
            self.config = HarnessPolicyConfig()
        }
    }

    public func currentConfig() -> HarnessPolicyConfig {
        lock.lock()
        defer { lock.unlock() }
        return config
    }

    public func replaceConfig(_ newConfig: HarnessPolicyConfig) {
        lock.lock()
        config = newConfig
        let copy = config
        lock.unlock()
        persist(copy)
    }

    public func policy(for rawHarness: String) -> HarnessPolicy {
        let key = HarnessPolicyConfig.normalizeHarnessID(rawHarness)
        lock.lock()
        defer { lock.unlock() }
        if let existing = config.harnesses[key] {
            return existing
        }
        return HarnessPolicy(
            harnessID: key,
            displayName: rawHarness.isEmpty ? "Custom Agent" : rawHarness,
            mode: config.defaultMode,
            preset: config.defaultPreset,
            rules: []
        )
    }

    public func updateHarnessPolicy(_ policy: HarnessPolicy) {
        lock.lock()
        config.harnesses[policy.harnessID] = policy
        let copy = config
        lock.unlock()
        persist(copy)
    }

    public func addRule(_ rule: HarnessPolicyRule, to rawHarness: String) {
        let key = HarnessPolicyConfig.normalizeHarnessID(rawHarness)
        lock.lock()
        var pol = config.harnesses[key] ?? HarnessPolicy(harnessID: key, displayName: rawHarness)
        pol.rules.insert(rule, at: 0)
        pol.preset = .custom
        config.harnesses[key] = pol
        let copy = config
        lock.unlock()
        persist(copy)
    }

    public func removeRule(id: String, from rawHarness: String) {
        let key = HarnessPolicyConfig.normalizeHarnessID(rawHarness)
        lock.lock()
        if var pol = config.harnesses[key] {
            pol.rules.removeAll { $0.id == id }
            config.harnesses[key] = pol
        }
        let copy = config
        lock.unlock()
        persist(copy)
    }

    /// 1-click "Always allow (Safe)" learning action from an approval card.
    /// Hard safety rule: ONLY allowed when RiskClassifier classifies the command as `.safe`.
    @discardableResult
    public func addSafeAlwaysAllowRule(
        harnessName: String,
        toolName: String,
        command: String
    ) -> HarnessPolicyRule? {
        let base = RiskClassifier.classify(toolName: toolName, command: command)
        guard base.tier == .safe else { return nil }
        let trimmedCmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = trimmedCmd.split(separator: " ").prefix(2).joined(separator: " ")
        let label = prefix.isEmpty
            ? "Always allow \(toolName) (Safe)"
            : "Always allow \(toolName): \(prefix)"
        let rule = HarnessPolicyRule(
            label: label,
            toolPattern: toolName,
            commandPattern: prefix.isEmpty ? nil : prefix,
            action: .autoAllow,
            overrideTier: nil,
            silent: true
        )
        addRule(rule, to: harnessName)
        return rule
    }

    /// Evaluates an incoming tool call against the harness policy (and optional per-repo `.earshot.json`)
    /// while strictly enforcing the immutable safety floor.
    public func evaluate(
        harnessName: String,
        toolName: String,
        command: String,
        filePath: String? = nil,
        mcpServer: String? = nil,
        repoPath: String? = nil
    ) -> PolicyEvaluationResult {
        let base = RiskClassifier.classify(toolName: toolName, command: command)
        var pol = policy(for: harnessName)
        if let repoCfg = RepoPolicyLoader.load(fromRepoPath: repoPath) {
            if let repoRules = repoCfg.rules, !repoRules.isEmpty {
                pol.rules = repoRules + pol.rules
            }
            if let repoPreset = repoCfg.preset, pol.rules.isEmpty {
                pol.preset = repoPreset
            }
        }

        // 1. Harness mode: off or watch_only never blocks
        if pol.mode == .off {
            return PolicyEvaluationResult(
                action: .passthrough,
                effectiveTier: base.tier,
                matchedRuleLabel: "\(pol.displayName): Off",
                silent: true
            )
        }
        if pol.mode == .watchOnly {
            return PolicyEvaluationResult(
                action: .passthrough,
                effectiveTier: base.tier,
                matchedRuleLabel: "\(pol.displayName): Watch only",
                silent: true
            )
        }

        // 2. Evaluate custom rules in priority order
        for rule in pol.rules {
            if Self.ruleMatches(rule, toolName: toolName, command: command, filePath: filePath, mcpServer: mcpServer) {
                let raisedTier = Self.maxTier(base.tier, rule.overrideTier)
                switch rule.action {
                case .deny:
                    return PolicyEvaluationResult(
                        action: .deny,
                        effectiveTier: raisedTier,
                        matchedRuleLabel: rule.label,
                        silent: false
                    )
                case .autoAllow:
                    // HARD SAFETY FLOOR: Elevated and Critical can NEVER be auto-allowed
                    if raisedTier == .elevated || raisedTier == .critical {
                        return PolicyEvaluationResult(
                            action: .gate,
                            effectiveTier: raisedTier,
                            matchedRuleLabel: "\(rule.label) (safety floor: screen required)",
                            silent: false,
                            safetyFloorEnforced: true
                        )
                    }
                    // Also refuse auto-allowing Moderate shell/edit actions if base tier is >= elevated; allow Safe only
                    if base.tier != .safe {
                        return PolicyEvaluationResult(
                            action: .gate,
                            effectiveTier: raisedTier,
                            matchedRuleLabel: "\(rule.label) (auto-allow is Safe-only)",
                            silent: false,
                            safetyFloorEnforced: true
                        )
                    }
                    return PolicyEvaluationResult(
                        action: .autoAllow,
                        effectiveTier: .safe,
                        matchedRuleLabel: rule.label,
                        silent: rule.silent
                    )
                case .gate:
                    return PolicyEvaluationResult(
                        action: .gate,
                        effectiveTier: raisedTier,
                        matchedRuleLabel: rule.label,
                        silent: false,
                        safetyFloorEnforced: rule.overrideTier != nil && Self.tierRank(rule.overrideTier!) < Self.tierRank(base.tier)
                    )
                }
            }
        }

        // 3. Apply harness preset
        switch pol.preset {
        case .strict:
            return PolicyEvaluationResult(
                action: .gate,
                effectiveTier: base.tier,
                matchedRuleLabel: "\(pol.displayName) · Strict"
            )
        case .balanced, .custom:
            if base.tier == .safe && Self.isReadOnlyTool(toolName) {
                return PolicyEvaluationResult(
                    action: .autoAllow,
                    effectiveTier: .safe,
                    matchedRuleLabel: "\(pol.displayName) · Balanced (read-only)",
                    silent: true
                )
            }
            return PolicyEvaluationResult(
                action: .gate,
                effectiveTier: base.tier,
                matchedRuleLabel: "\(pol.displayName) · \(pol.preset.label)"
            )
        case .handsFreeSafe:
            if base.tier == .safe {
                return PolicyEvaluationResult(
                    action: .autoAllow,
                    effectiveTier: .safe,
                    matchedRuleLabel: "\(pol.displayName) · Hands-free Safe",
                    silent: true
                )
            }
            return PolicyEvaluationResult(
                action: .gate,
                effectiveTier: base.tier,
                matchedRuleLabel: "\(pol.displayName) · Hands-free Safe"
            )
        }
    }

    // MARK: - Matching & Helpers

    private static func isReadOnlyTool(_ toolName: String) -> Bool {
        let lower = toolName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let readTools: Set<String> = [
            "read", "read_file", "readfile", "view", "view_file",
            "grep", "grep_search", "ripgrep", "search", "find_by_name",
            "glob", "ls", "list_dir", "list_files", "cat"
        ]
        return readTools.contains(lower)
    }

    private static func tierRank(_ tier: RiskTier) -> Int {
        switch tier {
        case .safe: return 0
        case .standard: return 1
        case .elevated: return 2
        case .critical: return 3
        }
    }

    private static func maxTier(_ a: RiskTier, _ b: RiskTier?) -> RiskTier {
        guard let b else { return a }
        return tierRank(b) > tierRank(a) ? b : a
    }

    private static func ruleMatches(
        _ rule: HarnessPolicyRule,
        toolName: String,
        command: String,
        filePath: String?,
        mcpServer: String?
    ) -> Bool {
        // 1. MCP server filter
        if let reqServer = rule.mcpServer?.trimmingCharacters(in: .whitespacesAndNewlines), !reqServer.isEmpty {
            let actualServer = (mcpServer ?? "").lowercased()
            if actualServer != reqServer.lowercased() && !toolName.lowercased().hasPrefix("mcp:\(reqServer.lowercased()):") {
                return false
            }
        }

        // 2. Tool pattern (pipe-separated or glob with `*`)
        let toolPat = rule.toolPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if !toolPat.isEmpty && toolPat != "*" {
            let parts = toolPat.split(separator: "|").map { String($0).trimmingCharacters(in: .whitespaces) }
            let matchedTool = parts.contains { globMatches(pattern: $0, text: toolName) }
            if !matchedTool { return false }
        }

        // 3. Command pattern (regex or case-insensitive prefix/substring)
        if let cmdPat = rule.commandPattern?.trimmingCharacters(in: .whitespacesAndNewlines), !cmdPat.isEmpty {
            let matchedCmd: Bool = {
                if let regex = try? NSRegularExpression(pattern: cmdPat, options: [.caseInsensitive]) {
                    let range = NSRange(command.startIndex..<command.endIndex, in: command)
                    if regex.firstMatch(in: command, options: [], range: range) != nil { return true }
                }
                return command.localizedCaseInsensitiveContains(cmdPat)
            }()
            if !matchedCmd { return false }
        }

        // 4. Path glob (pipe-separated globs matched against filePath or command)
        if let pathPat = rule.pathGlob?.trimmingCharacters(in: .whitespacesAndNewlines), !pathPat.isEmpty {
            let target = (filePath?.isEmpty == false) ? filePath! : command
            let globs = pathPat.split(separator: "|").map { String($0).trimmingCharacters(in: .whitespaces) }
            let matchedPath = globs.contains { globMatches(pattern: $0, text: target) }
            if !matchedPath { return false }
        }

        return true
    }

    /// Lightweight case-insensitive glob matcher supporting `**`, `*`, and `?`.
    public static func globMatches(pattern: String, text: String) -> Bool {
        let p = pattern.lowercased()
        let t = text.lowercased()
        if p == "*" || p == "**" { return true }
        var regexStr = "^"
        var idx = p.startIndex
        while idx < p.endIndex {
            let ch = p[idx]
            if ch == "*" {
                let next = p.index(after: idx)
                if next < p.endIndex && p[next] == "*" {
                    regexStr += ".*"
                    idx = p.index(after: next)
                    if idx < p.endIndex && p[idx] == "/" {
                        regexStr += "/?"
                        idx = p.index(after: idx)
                    }
                    continue
                } else {
                    regexStr += "[^/]*"
                }
            } else if ch == "?" {
                regexStr += "."
            } else if "\\.+^$|()[]{}".contains(ch) {
                regexStr += "\\\(ch)"
            } else {
                regexStr.append(ch)
            }
            idx = p.index(after: idx)
        }
        regexStr += "$"
        if let regex = try? NSRegularExpression(pattern: regexStr, options: [.caseInsensitive]) {
            let range = NSRange(t.startIndex..<t.endIndex, in: t)
            if regex.firstMatch(in: t, options: [], range: range) != nil { return true }
            // Also allow path globs like `infra/**` or `*.sql` to match a path token inside a command string
            for token in t.split(whereSeparator: { $0.isWhitespace }) {
                let tokStr = String(token)
                let tokRange = NSRange(tokStr.startIndex..<tokStr.endIndex, in: tokStr)
                if regex.firstMatch(in: tokStr, options: [], range: tokRange) != nil { return true }
            }
        }
        return false
    }

    private func persist(_ cfg: HarnessPolicyConfig) {
        guard let url = storageURL else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(cfg) {
            try? data.write(to: url, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }
}
