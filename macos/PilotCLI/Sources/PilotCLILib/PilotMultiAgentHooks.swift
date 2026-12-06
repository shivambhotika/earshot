import Foundation
import AgentBridge

// MARK: - Unified Diff Preview Extractor (Claude / Cursor / Gemini File-Edit Tools)

public enum DiffPreviewBuilder {
    public static let maxLines = 24
    public static let maxChars = 3500

    public static func build(toolName: String, toolInput: [String: Any]) -> String? {
        let lower = toolName.lowercased()
        var lines: [String] = []

        if let oldStr = (toolInput["old_string"] as? String) ?? (toolInput["oldText"] as? String),
           let newStr = (toolInput["new_string"] as? String) ?? (toolInput["newText"] as? String) {
            appendDiffBlock(old: oldStr, new: newStr, into: &lines)
        } else if let edits = toolInput["edits"] as? [[String: Any]] {
            for (idx, edit) in edits.prefix(4).enumerated() {
                if idx > 0 { lines.append("···") }
                let oldStr = (edit["old_string"] as? String) ?? ""
                let newStr = (edit["new_string"] as? String) ?? ""
                appendDiffBlock(old: oldStr, new: newStr, into: &lines)
            }
        } else if (lower.contains("write") || lower.contains("create")),
                  let content = (toolInput["content"] as? String) ?? (toolInput["file_text"] as? String) {
            for line in content.split(separator: "\n", omittingEmptySubsequences: false).prefix(12) {
                lines.append("+ \(line)")
            }
        }

        guard !lines.isEmpty else { return nil }
        let cappedLines: [String]
        if lines.count > maxLines {
            cappedLines = Array(lines.prefix(maxLines)) + ["… (+\(lines.count - maxLines) more lines)"]
        } else {
            cappedLines = lines
        }
        let joined = cappedLines.joined(separator: "\n")
        return joined.isEmpty ? nil : String(joined.prefix(maxChars))
    }

    private static func appendDiffBlock(old: String, new: String, into out: inout [String]) {
        let oldLines = old.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let newLines = new.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        // Trim identical leading/trailing context lines when >2 lines so the compact Notch card shows the real change
        var prefix = 0
        while prefix < oldLines.count && prefix < newLines.count && oldLines[prefix] == newLines[prefix] {
            prefix += 1
        }
        var oldEnd = oldLines.count
        var newEnd = newLines.count
        while oldEnd > prefix && newEnd > prefix && oldLines[oldEnd - 1] == newLines[newEnd - 1] {
            oldEnd -= 1
            newEnd -= 1
        }
        if prefix > 0 {
            out.append("  \(oldLines[prefix - 1])")
        }
        for l in oldLines[prefix..<oldEnd].prefix(10) {
            out.append("- \(l)")
        }
        for l in newLines[prefix..<newEnd].prefix(10) {
            out.append("+ \(l)")
        }
        if oldEnd < oldLines.count {
            out.append("  \(oldLines[oldEnd])")
        }
    }
}

// MARK: - Terminal / IDE Origin Detector (Powers 1-Click `FOCUS SESSION` on Mac)

public enum TerminalOriginDetector {
    public struct Origin: Equatable, Sendable {
        public let appName: String
        public let bundleID: String
        public let pid: Int
    }

    public static func detect(env: [String: String] = ProcessInfo.processInfo.environment) -> Origin {
        let ppid = Int(getppid())
        if env["CURSOR_TRACE_ID"] != nil || (env["__CFBundleIdentifier"]?.contains("todesktop.230313mzl4w4u92") == true) {
            return Origin(appName: "Cursor", bundleID: "com.todesktop.230313mzl4w4u92", pid: ppid)
        }
        if env["WINDSURF_SESSION"] != nil || (env["__CFBundleIdentifier"]?.contains("codeium.windsurf") == true) {
            return Origin(appName: "Windsurf", bundleID: "com.exafunction.windsurf", pid: ppid)
        }
        if env["VSCODE_PID"] != nil || (env["TERM_PROGRAM"]?.lowercased() == "vscode") {
            return Origin(appName: "VS Code", bundleID: "com.microsoft.VSCode", pid: ppid)
        }
        if env["GHOSTTY_RESOURCES_DIR"] != nil || (env["TERM_PROGRAM"]?.lowercased() == "ghostty") {
            return Origin(appName: "Ghostty", bundleID: "com.mitchellh.ghostty", pid: ppid)
        }
        if env["WARP_IS_LOCAL_SHELL_SESSION"] != nil || (env["TERM_PROGRAM"]?.lowercased().contains("warp") == true) {
            return Origin(appName: "Warp", bundleID: "dev.warp.Warp-Stable", pid: ppid)
        }
        if env["ITERM_SESSION_ID"] != nil || (env["TERM_PROGRAM"] == "iTerm.app") {
            return Origin(appName: "iTerm2", bundleID: "com.googlecode.iterm2", pid: ppid)
        }
        if env["KITTY_PID"] != nil {
            return Origin(appName: "kitty", bundleID: "net.kovidgoyal.kitty", pid: ppid)
        }
        if env["WEZTERM_PANE"] != nil || (env["TERM_PROGRAM"] == "WezTerm") {
            return Origin(appName: "WezTerm", bundleID: "com.github.wez.wezterm", pid: ppid)
        }
        if let cfBundle = env["__CFBundleIdentifier"], !cfBundle.isEmpty {
            let short = cfBundle.split(separator: ".").last.map(String.init) ?? "Terminal"
            return Origin(appName: short, bundleID: cfBundle, pid: ppid)
        }
        return Origin(appName: "Terminal", bundleID: "com.apple.Terminal", pid: ppid)
    }
}

// MARK: - Native Cursor, OpenAI Codex CLI & Gemini CLI Hook Runners

public enum PilotMultiAgentHooks {
    /// Cursor Lifecycle Hooks (`beforeShellExecution`, `beforeMCPExecution`, `afterFileEdit`, `stop`)
    public static func runCursorHook(event: String, stdinData: Data, client: PilotBridgeHTTPClient) -> (exitCode: Int32, stdout: String?) {
        guard let obj = (try? JSONSerialization.jsonObject(with: stdinData)) as? [String: Any] else {
            return (0, nil)
        }
        let sessionID = (obj["conversation_id"] as? String) ?? (obj["generation_id"] as? String) ?? "cursor-session"
        let roots = (obj["workspace_roots"] as? [String]) ?? []
        let cwd = roots.first ?? (obj["cwd"] as? String) ?? FileManager.default.currentDirectoryPath
        let repoName = URL(fileURLWithPath: cwd).lastPathComponent.isEmpty ? "workspace" : URL(fileURLWithPath: cwd).lastPathComponent
        let origin = OriginForCursor()

        if event == "beforeShellExecution" || event == "beforeMCPExecution" {
            let guardModePath = PilotSecretStore.appSupportDir.appendingPathComponent("guard-mode").path
            let cachedGuard = (try? String(contentsOfFile: guardModePath, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "monitor"
            if cachedGuard == "monitor" {
                return (0, #"{"permission":"allow"}"#)
            }

            let toolName = event == "beforeShellExecution" ? "Bash" : ((obj["tool_name"] as? String) ?? "MCP")
            let rawCommand = (obj["command"] as? String)
                ?? (obj["tool_input"] as? String)
                ?? toolName

            if cachedGuard == "yolo" {
                let tier = RiskClassifier.classify(toolName: toolName, command: rawCommand).tier
                if tier == .safe || tier == .standard {
                    return (0, #"{"permission":"allow"}"#)
                }
            }

            let req = ApprovalRequestPayload(
                sessionID: sessionID,
                agentName: "Cursor",
                repoName: repoName,
                repoPath: cwd,
                toolName: toolName,
                command: rawCommand,
                entrypoint: "cli",
                permissionMode: "default",
                diffPreview: nil,
                terminalApp: origin.appName,
                terminalBundleID: origin.bundleID,
                sessionPID: origin.pid
            )
            guard let body = try? JSONEncoder().encode(req),
                  let (status, respData) = client.request(method: "POST", path: "/v1/approvals", body: body, timeout: 55),
                  status == 200,
                  let dec = try? JSONDecoder().decode(ApprovalDecision.self, from: respData) else {
                return (0, #"{"permission":"allow"}"#)
            }

            switch dec.resolution {
            case .allow, .passthrough:
                return (0, #"{"permission":"allow"}"#)
            case .deny:
                let msg = (dec.steerMessage?.isEmpty == false) ? dec.steerMessage! : "Denied via Nothing Pilot"
                let out: [String: Any] = [
                    "permission": "deny",
                    "userMessage": msg,
                    "agentMessage": msg,
                ]
                let str = (try? JSONSerialization.data(withJSONObject: out)).flatMap { String(data: $0, encoding: .utf8) }
                return (0, str)
            }
        }

        if event == "stop" {
            let payload: [String: Any] = [
                "type": "completed",
                "sessionID": sessionID,
                "agentName": "Cursor",
                "repoName": repoName,
                "summary": "Cursor turn finished",
            ]
            if let body = try? JSONSerialization.data(withJSONObject: payload) {
                _ = client.request(method: "POST", path: "/v1/events", body: body, timeout: 0.6)
            }
            let notes = PilotMCPServer.popQueuedInboxNotes(sessionID: sessionID, repoName: repoName, client: client)
            if !notes.isEmpty {
                let out: [String: Any] = ["followup_message": notes.joined(separator: "\n")]
                let str = (try? JSONSerialization.data(withJSONObject: out)).flatMap { String(data: $0, encoding: .utf8) }
                return (0, str)
            }
        }
        return (0, nil)
    }

    /// Gemini CLI Lifecycle Hooks (`BeforeTool`, `AfterAgent`, `Notification`)
    public static func runGeminiHook(event: String, stdinData: Data, client: PilotBridgeHTTPClient) -> (exitCode: Int32, stdout: String?) {
        guard let obj = (try? JSONSerialization.jsonObject(with: stdinData)) as? [String: Any] else {
            return (0, nil)
        }
        let sessionID = (obj["session_id"] as? String) ?? "gemini-session"
        let cwd = (obj["cwd"] as? String) ?? FileManager.default.currentDirectoryPath
        let repoName = URL(fileURLWithPath: cwd).lastPathComponent.isEmpty ? "workspace" : URL(fileURLWithPath: cwd).lastPathComponent
        let origin = TerminalOriginDetector.detect()

        if event == "BeforeTool" {
            let guardModePath = PilotSecretStore.appSupportDir.appendingPathComponent("guard-mode").path
            let cachedGuard = (try? String(contentsOfFile: guardModePath, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "monitor"
            if cachedGuard == "monitor" {
                return (0, #"{"decision":"allow"}"#)
            }

            let toolName = (obj["tool_name"] as? String) ?? "Tool"
            let toolInput = (obj["tool_input"] as? [String: Any]) ?? [:]
            let rawCommand: String = {
                if let c = toolInput["command"] as? String, !c.isEmpty { return c }
                if let p = (toolInput["file_path"] as? String) ?? (toolInput["path"] as? String), !p.isEmpty {
                    return "\(toolName) \(p)"
                }
                return toolName
            }()
            if cachedGuard == "yolo" {
                let tier = RiskClassifier.classify(toolName: toolName, command: rawCommand).tier
                if tier == .safe || tier == .standard {
                    return (0, #"{"decision":"allow"}"#)
                }
            }

            let diff = DiffPreviewBuilder.build(toolName: toolName, toolInput: toolInput)
            let req = ApprovalRequestPayload(
                sessionID: sessionID,
                agentName: "Gemini CLI",
                repoName: repoName,
                repoPath: cwd,
                toolName: toolName,
                command: rawCommand,
                entrypoint: "cli",
                permissionMode: "default",
                diffPreview: diff,
                terminalApp: origin.appName,
                terminalBundleID: origin.bundleID,
                sessionPID: origin.pid
            )
            guard let body = try? JSONEncoder().encode(req),
                  let (status, respData) = client.request(method: "POST", path: "/v1/approvals", body: body, timeout: 55),
                  status == 200,
                  let dec = try? JSONDecoder().decode(ApprovalDecision.self, from: respData) else {
                return (0, #"{"decision":"allow"}"#)
            }
            switch dec.resolution {
            case .allow, .passthrough:
                return (0, #"{"decision":"allow"}"#)
            case .deny:
                let reason = (dec.steerMessage?.isEmpty == false) ? dec.steerMessage! : "Denied via Nothing Pilot"
                let out: [String: Any] = ["decision": "deny", "reason": reason]
                let str = (try? JSONSerialization.data(withJSONObject: out)).flatMap { String(data: $0, encoding: .utf8) }
                return (0, str)
            }
        }

        if event == "AfterAgent" {
            let respText = (obj["prompt_response"] as? String) ?? "Finished turn"
            let words = respText.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).prefix(12).joined(separator: " ")
            let payload: [String: Any] = [
                "type": "completed",
                "sessionID": sessionID,
                "agentName": "Gemini CLI",
                "repoName": repoName,
                "summary": words.isEmpty ? "Finished turn" : words,
            ]
            if let body = try? JSONSerialization.data(withJSONObject: payload) {
                _ = client.request(method: "POST", path: "/v1/events", body: body, timeout: 0.6)
            }
            let notes = PilotMCPServer.popQueuedInboxNotes(sessionID: sessionID, repoName: repoName, client: client)
            if !notes.isEmpty {
                let out: [String: Any] = ["systemMessage": "Follow-up notes from Nothing Pilot:\n" + notes.joined(separator: "\n")]
                let str = (try? JSONSerialization.data(withJSONObject: out)).flatMap { String(data: $0, encoding: .utf8) }
                return (0, str)
            }
        }
        return (0, nil)
    }

    /// OpenAI Codex CLI `notify` hook (`notify = ["pilot", "hook", "codex", "notify"]` — passes JSON in trailing arg or stdin)
    public static func runCodexHook(extraArgs: [String], stdinData: Data, client: PilotBridgeHTTPClient) -> Int32 {
        let rawJSON: Data = {
            if let last = extraArgs.last, last.trimmingCharacters(in: .whitespaces).hasPrefix("{"), let d = last.data(using: .utf8) {
                return d
            }
            return stdinData
        }()
        guard let obj = (try? JSONSerialization.jsonObject(with: rawJSON)) as? [String: Any] else {
            return 0
        }
        let sessionID = (obj["thread-id"] as? String) ?? (obj["turn-id"] as? String) ?? "codex-session"
        let cwd = (obj["cwd"] as? String) ?? FileManager.default.currentDirectoryPath
        let repoName = URL(fileURLWithPath: cwd).lastPathComponent.isEmpty ? "workspace" : URL(fileURLWithPath: cwd).lastPathComponent
        let lastMsg = (obj["last-assistant-message"] as? String) ?? "Codex turn finished"
        let summary = lastMsg.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).prefix(12).joined(separator: " ")

        let payload: [String: Any] = [
            "type": "completed",
            "sessionID": sessionID,
            "agentName": "Codex",
            "repoName": repoName,
            "summary": summary.isEmpty ? "Codex turn finished" : summary,
        ]
        if let body = try? JSONSerialization.data(withJSONObject: payload) {
            _ = client.request(method: "POST", path: "/v1/events", body: body, timeout: 0.8)
        }
        return 0
    }

    private static func OriginForCursor() -> TerminalOriginDetector.Origin {
        TerminalOriginDetector.Origin(appName: "Cursor", bundleID: "com.todesktop.230313mzl4w4u92", pid: Int(getppid()))
    }
}

// MARK: - Safe Multi-Agent Hook & MCP Config Installer (Timestamped Backups, Never Wipes Invalid Files)

public enum MultiAgentConfigInstaller {
    public enum TargetAgent: String, CaseIterable, Sendable {
        case claude
        case cursor
        case codex
        case gemini
        case opencode
        case windsurf
        case zed
        case t3code
        case cline
    }

    public static func resolvePilotBinaryPath() -> String {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/\(Brand.cliName)",
            "/opt/homebrew/bin/\(Brand.cliName)",
            "/usr/local/bin/\(Brand.cliName)",
            "/Applications/\(Brand.appName).app/Contents/Resources/bin/\(Brand.cliName)",
            "\(home)/.local/bin/\(Brand.legacyCLIName)",
            CommandLine.arguments.first ?? Brand.cliName,
        ]
        return candidates.first(where: { fm.isExecutableFile(atPath: $0) }) ?? Brand.cliName
    }

    public static func apply(
        action: String, // "install" | "uninstall"
        agents: [TargetAgent],
        projectScope: Bool = false,
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser,
        cwd: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
        pilotBinary: String? = nil
    ) throws -> [String] {
        let bin = pilotBinary ?? resolvePilotBinaryPath()
        let install = (action == "install")
        var summary: [String] = []

        for agent in agents {
            switch agent {
            case .claude:
                let target = projectScope
                    ? cwd.appendingPathComponent(".claude/settings.local.json")
                    : homeDir.appendingPathComponent(".claude/settings.json")
                try configureClaude(at: target, pilotBin: bin, install: install)
                summary.append("\(install ? "Installed" : "Removed") Claude Code hooks (\(target.path))")

            case .cursor:
                let hooksURL = projectScope
                    ? cwd.appendingPathComponent(".cursor/hooks.json")
                    : homeDir.appendingPathComponent(".cursor/hooks.json")
                let mcpURL = projectScope
                    ? cwd.appendingPathComponent(".cursor/mcp.json")
                    : homeDir.appendingPathComponent(".cursor/mcp.json")
                try configureCursorHooks(at: hooksURL, pilotBin: bin, install: install)
                try configureMCPServersJSON(at: mcpURL, rootKey: "mcpServers", pilotBin: bin, install: install)
                summary.append("\(install ? "Installed" : "Removed") Cursor hooks & MCP (\(hooksURL.deletingLastPathComponent().path))")

            case .codex:
                let codexURL = homeDir.appendingPathComponent(".codex/config.toml")
                try configureCodexTOML(at: codexURL, pilotBin: bin, install: install)
                summary.append("\(install ? "Installed" : "Removed") Codex CLI notify hook & MCP (\(codexURL.path))")

            case .gemini:
                let geminiURL = projectScope
                    ? cwd.appendingPathComponent(".gemini/settings.json")
                    : homeDir.appendingPathComponent(".gemini/settings.json")
                try configureGemini(at: geminiURL, pilotBin: bin, install: install)
                summary.append("\(install ? "Installed" : "Removed") Gemini CLI hooks & MCP (\(geminiURL.path))")

            case .opencode:
                let openCodeURL = projectScope
                    ? cwd.appendingPathComponent("opencode.json")
                    : homeDir.appendingPathComponent(".config/opencode/opencode.json")
                try configureOpenCode(at: openCodeURL, pilotBin: bin, install: install)
                summary.append("\(install ? "Installed" : "Removed") OpenCode MCP & hook bridge (\(openCodeURL.path))")

            case .windsurf:
                let wsMCP = homeDir.appendingPathComponent(".codeium/windsurf/mcp_config.json")
                let wsHooks = homeDir.appendingPathComponent(".codeium/windsurf/hooks.json")
                try configureMCPServersJSON(at: wsMCP, rootKey: "mcpServers", pilotBin: bin, install: install)
                try configureCursorHooks(at: wsHooks, pilotBin: bin, install: install)
                summary.append("\(install ? "Installed" : "Removed") Windsurf Cascade hooks & MCP (\(wsMCP.deletingLastPathComponent().path))")

            case .zed:
                let zedURL = homeDir.appendingPathComponent(".config/zed/settings.json")
                try configureZed(at: zedURL, pilotBin: bin, install: install)
                summary.append("\(install ? "Installed" : "Removed") Zed context server (\(zedURL.path))")

            case .t3code:
                let t3URL = homeDir.appendingPathComponent(".config/t3code/mcp.json")
                try configureMCPServersJSON(at: t3URL, rootKey: "mcpServers", pilotBin: bin, install: install)
                summary.append("\(install ? "Installed" : "Removed") T3 Code MCP (\(t3URL.path))")

            case .cline:
                let clineURL = homeDir.appendingPathComponent("Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev/settings/cline_mcp_settings.json")
                try configureMCPServersJSON(at: clineURL, rootKey: "mcpServers", pilotBin: bin, install: install)
                summary.append("\(install ? "Installed" : "Removed") Cline / Roo MCP (\(clineURL.path))")
            }
        }
        return summary
    }

    private static func loadAndBackupJSON(at url: URL) throws -> [String: Any] {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard fm.fileExists(atPath: url.path) else { return [:] }
        let raw = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return [:] }
        guard let data = raw.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw NSError(domain: "MultiAgentConfigInstaller", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Refusing to modify \(url.path): invalid JSON. Fix the file first."
            ])
        }
        let backup = url.appendingPathExtension("bak.\(Int(Date().timeIntervalSince1970))")
        try? fm.copyItem(at: url, to: backup)
        return dict
    }

    private static func configureOpenCode(at url: URL, pilotBin: String, install: Bool) throws {
        var root = try loadAndBackupJSON(at: url)
        var mcp = (root["mcp"] as? [String: Any]) ?? [:]
        for legacy in Brand.legacyMCPServerKeys { mcp.removeValue(forKey: legacy) }
        if install {
            mcp[Brand.mcpServerKey] = [
                "type": "local",
                "command": [pilotBin, "mcp"],
                "enabled": true,
            ]
        } else {
            mcp.removeValue(forKey: Brand.mcpServerKey)
        }
        root["mcp"] = mcp
        try writeJSON(root, to: url)
    }

    private static func configureZed(at url: URL, pilotBin: String, install: Bool) throws {
        var root = try loadAndBackupJSON(at: url)
        var servers = (root["context_servers"] as? [String: Any]) ?? [:]
        for legacy in Brand.legacyMCPServerKeys { servers.removeValue(forKey: legacy) }
        if install {
            servers[Brand.mcpServerKey] = [
                "command": [
                    "path": pilotBin,
                    "args": ["mcp"],
                ]
            ]
        } else {
            servers.removeValue(forKey: Brand.mcpServerKey)
        }
        root["context_servers"] = servers
        try writeJSON(root, to: url)
    }

    private static func writeJSON(_ dict: [String: Any], to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        var out = String(data: data, encoding: .utf8) ?? "{}"
        out.append("\n")
        try out.write(to: url, atomically: true, encoding: .utf8)
    }

    private static func isPilotHookCommand(_ cmd: String) -> Bool {
        cmd.contains("claude-hook.sh")
            || cmd.contains("np-notify")
            || cmd.contains(" hook claude ")
            || cmd.contains(" hook cursor ")
            || cmd.contains(" hook gemini ")
            || cmd.contains(" hook codex ")
    }

    private static func configureClaude(at url: URL, pilotBin: String, install: Bool) throws {
        var root = try loadAndBackupJSON(at: url)
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        let events: [(String, String)] = [
            ("PreToolUse", "Bash|Edit|MultiEdit|Write|NotebookEdit"),
            ("Notification", ""),
            ("Stop", ""),
        ]
        for (event, matcher) in events {
            var list = (hooks[event] as? [[String: Any]]) ?? []
            list.removeAll { entry in
                let inner = (entry["hooks"] as? [[String: Any]]) ?? []
                return inner.contains { isPilotHookCommand(($0["command"] as? String) ?? "") }
            }
            if install {
                list.append([
                    "matcher": matcher,
                    "hooks": [[
                        "type": "command",
                        "command": "\"\(pilotBin)\" hook claude \(event)",
                        "timeout": 60,
                    ]],
                ])
            }
            hooks[event] = list
        }
        root["hooks"] = hooks
        try writeJSON(root, to: url)
    }

    private static func configureCursorHooks(at url: URL, pilotBin: String, install: Bool) throws {
        var root = try loadAndBackupJSON(at: url)
        if root["version"] == nil { root["version"] = 1 }
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        for event in ["beforeShellExecution", "beforeMCPExecution", "stop"] {
            var list = (hooks[event] as? [[String: Any]]) ?? []
            list.removeAll { isPilotHookCommand(($0["command"] as? String) ?? "") }
            if install {
                list.append(["command": "\"\(pilotBin)\" hook cursor \(event)"])
            }
            hooks[event] = list
        }
        root["hooks"] = hooks
        try writeJSON(root, to: url)
    }

    private static func configureMCPServersJSON(at url: URL, rootKey: String, pilotBin: String, install: Bool) throws {
        var root = try loadAndBackupJSON(at: url)
        var servers = (root[rootKey] as? [String: Any]) ?? [:]
        // Always clean legacy keys during install/migration/uninstall
        for legacyKey in Brand.legacyMCPServerKeys {
            servers.removeValue(forKey: legacyKey)
        }
        if install {
            servers[Brand.mcpServerKey] = [
                "command": pilotBin,
                "args": ["mcp"],
            ]
        } else {
            servers.removeValue(forKey: Brand.mcpServerKey)
        }
        root[rootKey] = servers
        try writeJSON(root, to: url)
    }

    private static func configureGemini(at url: URL, pilotBin: String, install: Bool) throws {
        var root = try loadAndBackupJSON(at: url)
        var servers = (root["mcpServers"] as? [String: Any]) ?? [:]
        for legacyKey in Brand.legacyMCPServerKeys {
            servers.removeValue(forKey: legacyKey)
        }
        if install {
            servers[Brand.mcpServerKey] = ["command": pilotBin, "args": ["mcp"]]
        } else {
            servers.removeValue(forKey: Brand.mcpServerKey)
        }
        root["mcpServers"] = servers

        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        for (event, matcher) in [("BeforeTool", ".*"), ("AfterAgent", ".*")] {
            var list = (hooks[event] as? [[String: Any]]) ?? []
            list.removeAll { entry in
                let inner = (entry["hooks"] as? [[String: Any]]) ?? []
                return inner.contains { isPilotHookCommand(($0["command"] as? String) ?? "") }
            }
            if install {
                list.append([
                    "matcher": matcher,
                    "hooks": [[
                        "name": "\(Brand.cliName)-\(event.lowercased())",
                        "type": "command",
                        "command": "\"\(pilotBin)\" hook gemini \(event)",
                        "timeout": 60000,
                    ]],
                ])
            }
            hooks[event] = list
        }
        root["hooks"] = hooks
        try writeJSON(root, to: url)
    }

    private static func configureCodexTOML(at url: URL, pilotBin: String, install: Bool) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var existing = ""
        if fm.fileExists(atPath: url.path) {
            existing = try String(contentsOf: url, encoding: .utf8)
            let backup = url.appendingPathExtension("bak.\(Int(Date().timeIntervalSince1970))")
            try? fm.copyItem(at: url, to: backup)
        }
        for (sMark, eMark) in [
            ("# >>> nothing-pilot >>>", "# <<< nothing-pilot <<<"),
            ("# >>> nothing-pilot-mcp >>>", "# <<< nothing-pilot-mcp <<<"),
            ("# >>> earshot >>>", "# <<< earshot <<<"),
            ("# >>> earshot-mcp >>>", "# <<< earshot-mcp <<<"),
        ] {
            if let r1 = existing.range(of: sMark), let r2 = existing.range(of: eMark), r1.lowerBound < r2.upperBound {
                existing.removeSubrange(r1.lowerBound..<r2.upperBound)
            }
        }
        existing = existing.trimmingCharacters(in: .whitespacesAndNewlines)

        if install {
            let startMarker = "# >>> earshot >>>"
            let endMarker = "# <<< earshot <<<"
            let hasTopLevelNotify = existing.split(separator: "\n").contains {
                let t = $0.trimmingCharacters(in: .whitespaces)
                return t.hasPrefix("notify ") || t.hasPrefix("notify=")
            }
            var blockLines = [startMarker]
            if !hasTopLevelNotify {
                let notifyLine = "notify = [\"\(pilotBin)\", \"hook\", \"codex\", \"notify\"]"
                if existing.contains("[") {
                    existing = "\(startMarker)\n\(notifyLine)\n\(endMarker)\n\n" + existing
                    blockLines = [
                        "# >>> earshot-mcp >>>",
                        "[mcp_servers.\(Brand.mcpServerKey)]",
                        "command = \"\(pilotBin)\"",
                        "args = [\"mcp\"]",
                        "# <<< earshot-mcp <<<",
                    ]
                } else {
                    blockLines.append(notifyLine)
                    blockLines.append("")
                    blockLines.append("[mcp_servers.\(Brand.mcpServerKey)]")
                    blockLines.append("command = \"\(pilotBin)\"")
                    blockLines.append("args = [\"mcp\"]")
                    blockLines.append(endMarker)
                }
            } else {
                blockLines.append("[mcp_servers.\(Brand.mcpServerKey)]")
                blockLines.append("command = \"\(pilotBin)\"")
                blockLines.append("args = [\"mcp\"]")
                blockLines.append(endMarker)
            }
            let suffix = blockLines.joined(separator: "\n")
            existing = existing.isEmpty ? (suffix + "\n") : (existing + "\n\n" + suffix + "\n")
        } else {
            existing = existing.trimmingCharacters(in: .whitespacesAndNewlines) + (existing.isEmpty ? "" : "\n")
        }
        try existing.write(to: url, atomically: true, encoding: .utf8)
    }

    /// A3.4: Idempotent one-time migration of legacy `pilot` / `np-notify` / `claude-hook.sh` / `nothing_pilot`
    /// entries to `earshot` across Claude Code, Cursor, Codex, and Gemini CLI.
    /// Returns the human-readable names of agents that were actually updated (empty on second run).
    public static func migrateLegacyConfigs(
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser,
        pilotBinary: String? = nil
    ) throws -> [String] {
        let bin = pilotBinary ?? resolvePilotBinaryPath()
        var migrated: [String] = []

        func hasLegacyMarkers(_ url: URL) -> Bool {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return false }
            let legacyIndicators = [
                "claude-hook.sh",
                "np-notify",
                "nothing_pilot",
                "nothing-pilot",
                "/pilot\" hook",
                "\"pilot\", \"hook\"",
            ]
            return legacyIndicators.contains { text.contains($0) }
        }

        let claudeURL = homeDir.appendingPathComponent(".claude/settings.json")
        if hasLegacyMarkers(claudeURL) {
            try configureClaude(at: claudeURL, pilotBin: bin, install: true)
            migrated.append("Claude Code")
        }
        let cursorHooks = homeDir.appendingPathComponent(".cursor/hooks.json")
        let cursorMCP = homeDir.appendingPathComponent(".cursor/mcp.json")
        if hasLegacyMarkers(cursorHooks) || hasLegacyMarkers(cursorMCP) {
            if hasLegacyMarkers(cursorHooks) { try configureCursorHooks(at: cursorHooks, pilotBin: bin, install: true) }
            if hasLegacyMarkers(cursorMCP) { try configureMCPServersJSON(at: cursorMCP, rootKey: "mcpServers", pilotBin: bin, install: true) }
            migrated.append("Cursor")
        }
        let codexURL = homeDir.appendingPathComponent(".codex/config.toml")
        if hasLegacyMarkers(codexURL) {
            try configureCodexTOML(at: codexURL, pilotBin: bin, install: true)
            migrated.append("Codex")
        }
        let geminiURL = homeDir.appendingPathComponent(".gemini/settings.json")
        if hasLegacyMarkers(geminiURL) {
            try configureGemini(at: geminiURL, pilotBin: bin, install: true)
            migrated.append("Gemini CLI")
        }
        return migrated
    }
}

/// Part D5.2: Clean, non-destructive uninstaller for Earshot (never touches unrelated user config entries).
public enum EarshotUninstaller {
    @discardableResult
    public static func run(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        deleteData: Bool = false
    ) -> [String] {
        let fm = FileManager.default
        var removed: [String] = []

        // 1. Remove our hook & MCP entries (with backups) across all agents
        if let lines = try? MultiAgentConfigInstaller.apply(
            action: "uninstall",
            agents: MultiAgentConfigInstaller.TargetAgent.allCases,
            projectScope: false,
            homeDir: homeDirectory
        ) {
            removed.append(contentsOf: lines)
        }

        // 2. Remove CLI symlinks (~/.local/bin/earshot & ~/.local/bin/pilot)
        for binName in [Brand.cliName, Brand.legacyCLIName] {
            let link = homeDirectory.appendingPathComponent(".local/bin/\(binName)")
            if fm.fileExists(atPath: link.path) || ((try? fm.attributesOfItem(atPath: link.path)) != nil) {
                try? fm.removeItem(at: link)
                removed.append("CLI symlink: \(link.path)")
            }
        }

        // 3. Remove LaunchAgent plist if present
        let launchAgent = homeDirectory.appendingPathComponent("Library/LaunchAgents/\(Brand.bundleIdentifier).plist")
        if fm.fileExists(atPath: launchAgent.path) {
            try? fm.removeItem(at: launchAgent)
            removed.append("LaunchAgent: \(launchAgent.path)")
        }

        // 4. Optionally delete pairing keys & local data
        if deleteData {
            let appSupport = homeDirectory.appendingPathComponent("Library/Application Support/NothingPilot")
            if fm.fileExists(atPath: appSupport.path) {
                try? fm.removeItem(at: appSupport)
                removed.append("Local data & pairing files: \(appSupport.path)")
            }
            if homeDirectory.standardizedFileURL == fm.homeDirectoryForCurrentUser.standardizedFileURL {
                try? SecurityKeychainBackend().deleteSecret(service: PairingKeychainStore.service, account: PairingKeychainStore.baseKeyAccount)
                removed.append("Keychain pairing item (\(PairingKeychainStore.service))")
            }
        }

        return removed
    }
}
