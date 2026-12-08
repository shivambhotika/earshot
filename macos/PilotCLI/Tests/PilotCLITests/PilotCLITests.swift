import XCTest
@testable import PilotCLILib

final class PilotCLITests: XCTestCase {
    func testArgumentParsingAllCommands() {
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "status"]), .status)
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "mute"]), .mute(true))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "unmute"]), .mute(false))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "snooze"]), .snooze(minutes: 30))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "snooze", "15"]), .snooze(minutes: 15))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "approve-safe"]), .approveSafe)
        XCTAssertEqual(
            PilotCLIParser.parse(["pilot", "run", "--name", "tests", "--notify-after", "10", "--", "swift", "test"]),
            .run(name: "tests", notifyAfterSec: 10, command: ["swift", "test"])
        )
        XCTAssertEqual(
            PilotCLIParser.parse(["pilot", "ask", "Deploy now?", "Yes", "No", "--timeout", "12"]),
            .ask(question: "Deploy now?", options: ["Yes", "No"], timeoutSec: 12)
        )
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "buds", "anc", "transparency"]), .budsANC(mode: "transparency"))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "buds", "ring", "left"]), .budsRing(side: "left"))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "buds", "eq"]), .budsEQShow)
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "buds", "eq", "set", "2", "0", "-1"]), .budsEQSet(bass: 2, mid: 0, treble: -1))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "buds", "eq", "preset", "voice"]), .budsEQPreset(name: "VOICE"))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "buds", "eq", "export"]), .budsEQExport)
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "buds", "gestures"]), .budsGestures)
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "notes"]), .notes(open: false))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "notes", "open"]), .notes(open: true))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "--version"]), .version)
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "shell-init", "zsh"]), .shellInit(shell: "zsh"))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "mcp"]), .mcp)
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "inbox", "run", "tests", "--repo", "pilot"]), .inbox(text: "run tests", repo: "pilot"))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "hooks", "install", "--agent", "cursor", "--project"]), .hooks(action: "install", agent: "cursor", projectScope: true))
        XCTAssertEqual(PilotCLIParser.parse(["pilot", "hook", "gemini", "BeforeTool"]), .hookAgent(agent: "gemini", event: "BeforeTool", extraArgs: []))
    }

    func testRunPreservesExactSubprocessExitCode() {
        let deadClient = PilotBridgeHTTPClient(baseURL: "http://127.0.0.1:1", token: "test")
        XCTAssertEqual(PilotCLIRunner.run(args: ["pilot", "run", "--notify-after", "999", "--", "true"], client: deadClient), 0)
        XCTAssertEqual(PilotCLIRunner.run(args: ["pilot", "run", "--notify-after", "999", "--", "false"], client: deadClient), 1)
    }

    func testShellInitZshContainsHooksAndThreshold() {
        let script = ShellInitGenerator.zshScript()
        XCTAssertTrue(script.contains("add-zsh-hook preexec __pilot_preexec"))
        XCTAssertTrue(script.contains("add-zsh-hook precmd __pilot_precmd"))
        XCTAssertTrue(script.contains("PILOT_NOTIFY_MIN_SEC"))
    }

    func testTerminalQRRendererProducesHalfBlockOutput() {
        let qr = TerminalQRRenderer.render(text: "http://192.168.1.10:47321/mobile#key=test")
        XCTAssertNotNil(qr)
        XCTAssertTrue(qr!.contains("▀") || qr!.contains("▄") || qr!.contains("█"))
    }

    func testDiffPreviewBuilderAndTerminalOrigin() {
        let diff = DiffPreviewBuilder.build(
            toolName: "Edit",
            toolInput: [
                "file_path": "main.swift",
                "old_string": "let a = 1\nlet b = 2\nlet c = 3",
                "new_string": "let a = 1\nlet b = 42\nlet c = 3",
            ]
        )
        XCTAssertNotNil(diff)
        XCTAssertTrue(diff!.contains("- let b = 2"))
        XCTAssertTrue(diff!.contains("+ let b = 42"))

        let ghostty = TerminalOriginDetector.detect(env: ["TERM_PROGRAM": "ghostty"])
        XCTAssertEqual(ghostty.appName, "Ghostty")
        XCTAssertEqual(ghostty.bundleID, "com.mitchellh.ghostty")

        let cursor = TerminalOriginDetector.detect(env: ["CURSOR_TRACE_ID": "abc123"])
        XCTAssertEqual(cursor.appName, "Cursor")
        XCTAssertEqual(cursor.bundleID, "com.todesktop.230313mzl4w4u92")
    }

    func testNativeMCPServerInitializeListAndNotification() throws {
        let deadClient = PilotBridgeHTTPClient(baseURL: "http://127.0.0.1:1", token: "test")
        // Notifications produce nil response
        XCTAssertNil(PilotMCPServer.handleJSONRPCLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#, client: deadClient))

        // Initialize returns protocolVersion + serverInfo
        let initResp = PilotMCPServer.handleJSONRPCLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#, client: deadClient)
        XCTAssertNotNil(initResp)
        XCTAssertTrue(initResp!.contains("earshot"))

        // tools/list includes pilot_request_approval and pilot_check_inbox
        let listResp = PilotMCPServer.handleJSONRPCLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#, client: deadClient)
        XCTAssertNotNil(listResp)
        XCTAssertTrue(listResp!.contains("pilot_request_approval"))
        XCTAssertTrue(listResp!.contains("pilot_check_inbox"))
    }

    func testMultiAgentConfigInstallerInstallAndUninstallPreservesExistingKeys() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("np-installer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // Seed existing Codex TOML with a [model_providers] section to verify top-level notify placement
        let codexDir = tmp.appendingPathComponent(".codex", isDirectory: true)
        try FileManager.default.createDirectory(at: codexDir, withIntermediateDirectories: true)
        try "[model_providers.openai]\nname = \"OpenAI\"\n".write(to: codexDir.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)

        let installed = try MultiAgentConfigInstaller.apply(
            action: "install",
            agents: [.claude, .cursor, .codex, .gemini],
            projectScope: false,
            homeDir: tmp,
            cwd: tmp,
            pilotBinary: "/usr/local/bin/pilot"
        )
        XCTAssertEqual(installed.count, 4)

        let codexTOML = try String(contentsOf: codexDir.appendingPathComponent("config.toml"), encoding: .utf8)
        // Top-level notify MUST appear before [model_providers.openai]!
        let notifyRange = codexTOML.range(of: "notify =")
        let tableRange = codexTOML.range(of: "[model_providers.openai]")
        XCTAssertNotNil(notifyRange)
        XCTAssertNotNil(tableRange)
        XCTAssertTrue(notifyRange!.lowerBound < tableRange!.lowerBound)
        XCTAssertTrue(codexTOML.contains("[mcp_servers.earshot]"))

        // Uninstall removes Earshot entries while keeping [model_providers.openai] intact!
        _ = try MultiAgentConfigInstaller.apply(
            action: "uninstall",
            agents: [.claude, .cursor, .codex, .gemini],
            projectScope: false,
            homeDir: tmp,
            cwd: tmp,
            pilotBinary: "/usr/local/bin/earshot"
        )
        let codexAfter = try String(contentsOf: codexDir.appendingPathComponent("config.toml"), encoding: .utf8)
        XCTAssertFalse(codexAfter.contains("earshot"))
        XCTAssertTrue(codexAfter.contains("[model_providers.openai]"))
    }

    func testA3MigrationRunsOnceAndPreservesUserEntries() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("earshot-mig-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // Seed legacy Claude settings with an unrelated user hook + legacy pilot hook
        let claudeDir = tmp.appendingPathComponent(".claude", isDirectory: true)
        try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        let legacyClaude = """
        {
          "hooks": {
            "PreToolUse": [
              {"matcher": "Bash", "hooks": [{"type": "command", "command": "/usr/local/bin/my-custom-lint"}]},
              {"matcher": "Bash|Edit", "hooks": [{"type": "command", "command": "/tmp/tools/claude-hook.sh PreToolUse"}]}
            ]
          }
        }
        """
        try legacyClaude.write(to: claudeDir.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)

        // First migration updates Claude Code and preserves user's custom hook
        let first = try MultiAgentConfigInstaller.migrateLegacyConfigs(homeDir: tmp, pilotBinary: "/usr/local/bin/earshot")
        XCTAssertEqual(first, ["Claude Code"])
        let migratedText = try String(contentsOf: claudeDir.appendingPathComponent("settings.json"), encoding: .utf8)
        XCTAssertTrue(migratedText.contains("my-custom-lint"))
        XCTAssertTrue(migratedText.contains("/usr/local/bin/earshot"))
        XCTAssertFalse(migratedText.contains("claude-hook.sh"))

        // Second migration is a complete no-op (idempotent)
        let second = try MultiAgentConfigInstaller.migrateLegacyConfigs(homeDir: tmp, pilotBinary: "/usr/local/bin/earshot")
        XCTAssertTrue(second.isEmpty)
    }

    func testD5UninstallerRemovesEarshotEntriesAndPreservesUserConfig() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-uninstall-\(UUID().uuidString)")
        let fm = FileManager.default
        try fm.createDirectory(at: tmp.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try fm.createDirectory(at: tmp.appendingPathComponent(".local/bin"), withIntermediateDirectories: true)
        try fm.createDirectory(at: tmp.appendingPathComponent("Library/LaunchAgents"), withIntermediateDirectories: true)
        try fm.createDirectory(at: tmp.appendingPathComponent("Library/Application Support/NothingPilot"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        // Seed user's own hook + install Earshot hooks
        let claudeFile = tmp.appendingPathComponent(".claude/settings.json")
        try #"{"theme":"dark","hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"/usr/local/bin/user-own-hook"}]}]}}"#
            .write(to: claudeFile, atomically: true, encoding: .utf8)
        _ = try MultiAgentConfigInstaller.apply(action: "install", agents: [.claude], projectScope: false, homeDir: tmp, pilotBinary: "/usr/local/bin/earshot")

        // Create CLI symlinks, LaunchAgent, and data file
        try "stub".write(to: tmp.appendingPathComponent(".local/bin/earshot"), atomically: true, encoding: .utf8)
        try "stub".write(to: tmp.appendingPathComponent(".local/bin/pilot"), atomically: true, encoding: .utf8)
        try "<plist/>".write(to: tmp.appendingPathComponent("Library/LaunchAgents/com.nothingpilot.app.plist"), atomically: true, encoding: .utf8)
        try "{}".write(to: tmp.appendingPathComponent("Library/Application Support/NothingPilot/pairing.json"), atomically: true, encoding: .utf8)

        // Uninstall keeping data first
        let removedKeep = EarshotUninstaller.run(homeDirectory: tmp, deleteData: false)
        XCTAssertFalse(removedKeep.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: tmp.appendingPathComponent(".local/bin/earshot").path))
        XCTAssertFalse(fm.fileExists(atPath: tmp.appendingPathComponent(".local/bin/pilot").path))
        XCTAssertFalse(fm.fileExists(atPath: tmp.appendingPathComponent("Library/LaunchAgents/com.nothingpilot.app.plist").path))
        XCTAssertTrue(fm.fileExists(atPath: tmp.appendingPathComponent("Library/Application Support/NothingPilot/pairing.json").path))

        let afterClaude = try String(contentsOf: claudeFile, encoding: .utf8)
        XCTAssertTrue(afterClaude.contains("user-own-hook"), "User's own hook must remain untouched")
        XCTAssertTrue(afterClaude.contains("\"dark\""), "User's unrelated keys must remain untouched")
        XCTAssertFalse(afterClaude.contains("earshot"), "Earshot entries must be removed")

        // Uninstall with deleteData = true removes local data dir
        let removedDelete = EarshotUninstaller.run(homeDirectory: tmp, deleteData: true)
        XCTAssertTrue(removedDelete.contains { $0.contains("Local data") })
        XCTAssertFalse(fm.fileExists(atPath: tmp.appendingPathComponent("Library/Application Support/NothingPilot").path))
    }

    func testMCPProxyAllowDenyPassthroughAndAll9HarnessInstallers() throws {
        // 1. MCP Proxy: non-tools/call passes straight through without calling approver
        var approverCalls = 0
        let listLine = #"{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}"#
        let listAct = PilotMCPProxy.processClientLine(listLine, serverName: "postgres", harnessName: "T3 Code") { _, _, _, _ in
            approverCalls += 1
            return (true, nil)
        }
        XCTAssertEqual(approverCalls, 0)
        if case .forward = listAct {} else { XCTFail("Expected .forward for tools/list") }

        // 2. MCP Proxy: tools/call forwards when allowed
        let callLine = #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"execute","arguments":{"sql":"DROP TABLE users"}}}"#
        let allowAct = PilotMCPProxy.processClientLine(callLine, serverName: "postgres", harnessName: "T3 Code") { server, harness, tool, args in
            XCTAssertEqual(server, "postgres")
            XCTAssertEqual(harness, "T3 Code")
            XCTAssertEqual(tool, "execute")
            XCTAssertTrue(args.contains("DROP TABLE"))
            return (true, nil)
        }
        if case .forward = allowAct {} else { XCTFail("Expected .forward on allow") }

        // 3. MCP Proxy: tools/call returns synthetic JSON-RPC error when denied (NEVER forwards)
        let denyAct = PilotMCPProxy.processClientLine(callLine, serverName: "postgres", harnessName: "T3 Code") { _, _, _, _ in
            return (false, "Use staging DB instead")
        }
        if case .syntheticReply(let data) = denyAct {
            let text = String(data: data, encoding: .utf8) ?? ""
            XCTAssertTrue(text.contains("\"isError\":true"))
            XCTAssertTrue(text.contains("Use staging DB instead"))
            XCTAssertTrue(text.contains("\"id\":2"))
        } else {
            XCTFail("Expected .syntheticReply on deny")
        }

        // 4. All 5 newly added harnesses (OpenCode, Windsurf, Zed, T3 Code, Cline) install & uninstall cleanly
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-all9-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let newAgents: [MultiAgentConfigInstaller.TargetAgent] = [.opencode, .windsurf, .zed, .t3code, .cline]
        let installed = try MultiAgentConfigInstaller.apply(action: "install", agents: newAgents, projectScope: false, homeDir: tmp, pilotBinary: "/usr/local/bin/earshot")
        XCTAssertEqual(installed.count, 5)

        let ocText = try String(contentsOf: tmp.appendingPathComponent(".config/opencode/opencode.json"), encoding: .utf8)
        XCTAssertTrue(ocText.contains("\"earshot\""))
        let zedText = try String(contentsOf: tmp.appendingPathComponent(".config/zed/settings.json"), encoding: .utf8)
        XCTAssertTrue(zedText.contains("\"context_servers\"") && zedText.contains("\"earshot\""))
        let t3Text = try String(contentsOf: tmp.appendingPathComponent(".config/t3code/mcp.json"), encoding: .utf8)
        XCTAssertTrue(t3Text.contains("\"earshot\""))

        let removed = try MultiAgentConfigInstaller.apply(action: "uninstall", agents: newAgents, projectScope: false, homeDir: tmp, pilotBinary: "/usr/local/bin/earshot")
        XCTAssertEqual(removed.count, 5)
        let ocAfter = try String(contentsOf: tmp.appendingPathComponent(".config/opencode/opencode.json"), encoding: .utf8)
        XCTAssertFalse(ocAfter.contains("\"earshot\""))
    }

    func testLayer4ShellWrapperShimGenerationAndRealBinaryResolution() throws {
        // 1. CLI parser handles `earshot wrap --harness Aider -- aider --yes`
        let parsed = PilotCLIParser.parse(["earshot", "wrap", "--harness", "Aider", "--", "aider", "--yes"])
        XCTAssertEqual(parsed, .wrap(harnessName: "Aider", command: ["aider", "--yes"]))

        // 2. Shim directory creates executable shims calling `_shim`
        let shimDir = try PilotShellWrapper.createShimDirectory(earshotBinary: "/usr/local/bin/earshot", commands: ["git", "rm"])
        defer { try? FileManager.default.removeItem(at: shimDir) }
        let gitShim = shimDir.appendingPathComponent("git")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: gitShim.path))
        let content = try String(contentsOf: gitShim, encoding: .utf8)
        XCTAssertTrue(content.contains("/usr/local/bin/earshot"))
        XCTAssertTrue(content.contains("_shim 'git'"))

        // 3. Real binary resolver skips shim dir and finds /bin/rm
        let resolved = PilotShellWrapper.resolveRealBinary(named: "rm", realPath: "\(shimDir.path):/bin:/usr/bin")
        XCTAssertEqual(resolved, "/bin/rm")
    }

    func testU1StatuslineWrapModePassthroughSpeedAndU4UsageExitCode2() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("u1-cli-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let usageURL = tmpDir.appendingPathComponent("usage-claude.json")

        let now = Date()
        let reset5h = Int(now.addingTimeInterval(3600).timeIntervalSince1970)
        let stdinJSON = Data("""
        {"rate_limits":{"five_hour":{"used_percentage":96.0,"resets_at":\(reset5h)},"seven_day":{"used_percentage":20.0,"resets_at":\(reset5h + 86400)}},"context_window":{"used_percentage":61.0}}
        """.utf8)

        // 1. Speed benchmark: direct statusline runs in < 50 ms
        let t0 = CFAbsoluteTimeGetCurrent()
        let direct = PilotUsageCLI.runStatusline(stdinData: stdinJSON, wrapCommand: nil, usageFileURL: usageURL, postToLocalBridge: false, now: now)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        XCTAssertEqual(direct.exitCode, 0)
        XCTAssertEqual(String(data: direct.stdout, encoding: .utf8), "5h 96% · wk 20% · ctx 61%\n")
        XCTAssertLessThan(elapsedMs, 50.0, "statusline must finish in < 50 ms (took \(elapsedMs) ms)")

        // 2. Wrap mode passes stdout and non-zero exit code through unchanged
        let wrapped = PilotUsageCLI.runStatusline(
            stdinData: stdinJSON,
            wrapCommand: "printf 'USER_CUSTOM_LINE'; exit 7",
            usageFileURL: usageURL,
            postToLocalBridge: false,
            now: now
        )
        XCTAssertEqual(wrapped.exitCode, 7)
        XCTAssertEqual(String(data: wrapped.stdout, encoding: .utf8), "USER_CUSTOM_LINE")

        // 3. `earshot usage` returns exit code 2 when any 5h window >= 95%
        let (code, output) = PilotUsageCLI.runUsageCommand(asJSON: false, claudeURL: usageURL, codexSessionsRoot: tmpDir, now: now)
        XCTAssertEqual(code, 2)
        XCTAssertTrue(output.contains("CLAUDE"))
        XCTAssertTrue(output.contains("96%"))

        let (jsonCode, jsonOut) = PilotUsageCLI.runUsageCommand(asJSON: true, claudeURL: usageURL, codexSessionsRoot: tmpDir, now: now)
        XCTAssertEqual(jsonCode, 2)
        XCTAssertTrue(jsonOut.contains("\"usedPercentage\" : 96"))
    }
}
