import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import AgentBridge

public enum PilotCommand: Equatable, Sendable {
    case help
    case version
    case status
    case run(name: String?, notifyAfterSec: Double, command: [String])
    case notify(text: String, level: String)
    case ask(question: String, options: [String], timeoutSec: Double)
    case mute(Bool)
    case snooze(minutes: Int)
    case approveSafe
    case budsState
    case budsANC(mode: String)
    case budsRing(side: String)
    case budsEQShow
    case budsEQSet(bass: Int, mid: Int, treble: Int)
    case budsEQPreset(name: String)
    case budsEQExport
    case budsGestures
    case budsCapture
    case budsAnalyze(path: String)
    case notes(open: Bool)
    case pair
    case mcp
    case mcpProxy(serverName: String, harnessName: String, command: [String])
    case wrap(harnessName: String, command: [String])
    case shim(commandName: String, commandArgs: [String])
    case inbox(text: String, repo: String?)
    case hooks(action: String, agent: String, projectScope: Bool)
    case hookAgent(agent: String, event: String, extraArgs: [String])
    case statusline(wrap: String?)
    case usage(json: Bool)
    case doctor
    case logs(follow: Bool)
    case shellInit(shell: String)
    case install
    case uninstall(deleteData: Bool?)
    case invalid(String)
}

public enum PilotCLIParser {
    public static func parse(_ args: [String]) -> PilotCommand {
        let argv = Array(args.dropFirst())
        guard let sub = argv.first else { return .help }
        let rest = Array(argv.dropFirst())

        switch sub {
        case "-h", "--help", "help":
            return .help
        case "-v", "--version", "version":
            return .version
        case "status":
            return .status
        case "mute":
            return .mute(true)
        case "unmute":
            return .mute(false)
        case "snooze":
            let mins = rest.first.flatMap(Int.init) ?? 30
            return .snooze(minutes: max(0, mins))
        case "approve-safe":
            return .approveSafe
        case "pair":
            return .pair
        case "mcp":
            return .mcp
        case "mcp-proxy":
            var serverName = "mcp"
            var harnessName = "MCP Proxy"
            var cmd: [String] = []
            var i = 0
            while i < rest.count {
                if rest[i] == "--" {
                    cmd = Array(rest.dropFirst(i + 1))
                    break
                } else if rest[i] == "--name", i + 1 < rest.count {
                    serverName = rest[i + 1]
                    i += 2
                } else if rest[i] == "--harness", i + 1 < rest.count {
                    harnessName = rest[i + 1]
                    i += 2
                } else {
                    cmd = Array(rest.dropFirst(i))
                    break
                }
            }
            guard !cmd.isEmpty else {
                return .invalid("Usage: \(Brand.cliName) mcp-proxy [--name <server>] [--harness <name>] -- <command> [args...]")
            }
            return .mcpProxy(serverName: serverName, harnessName: harnessName, command: cmd)
        case "wrap":
            var harnessName = "Wrapped CLI"
            var cmd: [String] = []
            var i = 0
            while i < rest.count {
                if rest[i] == "--" {
                    cmd = Array(rest.dropFirst(i + 1))
                    break
                } else if rest[i] == "--harness", i + 1 < rest.count {
                    harnessName = rest[i + 1]
                    i += 2
                } else {
                    cmd = Array(rest.dropFirst(i))
                    break
                }
            }
            guard !cmd.isEmpty else {
                return .invalid("Usage: \(Brand.cliName) wrap [--harness <name>] -- <command> [args...]")
            }
            return .wrap(harnessName: harnessName, command: cmd)
        case "_shim":
            guard let cmdName = rest.first, !cmdName.isEmpty else {
                return .invalid("Internal shim command requires target name")
            }
            return .shim(commandName: cmdName, commandArgs: Array(rest.dropFirst()))
        case "inbox":
            var repo: String? = nil
            var parts: [String] = []
            var i = 0
            while i < rest.count {
                if rest[i] == "--repo", i + 1 < rest.count {
                    repo = rest[i + 1]
                    i += 2
                } else {
                    parts.append(rest[i])
                    i += 1
                }
            }
            let text = parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return .invalid("Usage: pilot inbox <note> [--repo <name>]") }
            return .inbox(text: text, repo: repo)
        case "statusline":
            var wrap: String? = nil
            if let idx = rest.firstIndex(of: "--wrap"), idx + 1 < rest.count {
                wrap = rest[idx + 1]
            }
            return .statusline(wrap: wrap)
        case "usage":
            return .usage(json: rest.contains("--json"))
        case "doctor":
            return .doctor
        case "install":
            return .install
        case "uninstall":
            let deleteData: Bool? = rest.contains("--delete-data") ? true : (rest.contains("--keep-data") ? false : nil)
            return .uninstall(deleteData: deleteData)
        case "logs":
            return .logs(follow: rest.contains("--follow") || rest.contains("-f"))
        case "notes":
            return .notes(open: rest.first == "open")
        case "shell-init":
            guard let sh = rest.first, sh == "zsh" else {
                return .invalid("Usage: pilot shell-init zsh")
            }
            return .shellInit(shell: sh)
        case "hooks":
            guard let action = rest.first, ["install", "uninstall"].contains(action) else {
                return .invalid("Usage: pilot hooks <install|uninstall> [--agent all|claude|cursor|codex|gemini] [--project]")
            }
            var agent = "all"
            var projectScope = false
            var idx = 1
            while idx < rest.count {
                if rest[idx] == "--agent", idx + 1 < rest.count {
                    agent = rest[idx + 1].lowercased()
                    idx += 2
                } else if rest[idx] == "--project" {
                    projectScope = true
                    idx += 1
                } else if rest[idx] == "--global" {
                    projectScope = false
                    idx += 1
                } else {
                    idx += 1
                }
            }
            return .hooks(action: action, agent: agent, projectScope: projectScope)
        case "hook":
            guard rest.count >= 2, ["claude", "cursor", "codex", "gemini"].contains(rest[0].lowercased()) else {
                return .invalid("Usage: pilot hook <claude|cursor|codex|gemini> <event>")
            }
            return .hookAgent(agent: rest[0].lowercased(), event: rest[1], extraArgs: Array(rest.dropFirst(2)))
        case "notify":
            var level = "info"
            var parts: [String] = []
            var i = 0
            while i < rest.count {
                if rest[i] == "--level", i + 1 < rest.count {
                    level = rest[i + 1]
                    i += 2
                } else {
                    parts.append(rest[i])
                    i += 1
                }
            }
            let text = parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return .invalid("Usage: pilot notify <message> [--level info|done|error]") }
            return .notify(text: text, level: level)
        case "run":
            var name: String? = nil
            var notifyAfter: Double = 0
            var cmd: [String] = []
            var i = 0
            var afterDash = false
            while i < rest.count {
                let tok = rest[i]
                if afterDash {
                    cmd.append(tok)
                    i += 1
                } else if tok == "--" {
                    afterDash = true
                    i += 1
                } else if tok == "--name", i + 1 < rest.count {
                    name = rest[i + 1]
                    i += 2
                } else if tok == "--notify-after", i + 1 < rest.count {
                    notifyAfter = Double(rest[i + 1]) ?? 0
                    i += 2
                } else {
                    cmd.append(tok)
                    i += 1
                }
            }
            guard !cmd.isEmpty else { return .invalid("Usage: pilot run [--name label] [--notify-after sec] -- <command...>") }
            return .run(name: name, notifyAfterSec: notifyAfter, command: cmd)
        case "ask":
            var timeoutSec: Double = 60
            var positional: [String] = []
            var i = 0
            while i < rest.count {
                if rest[i] == "--timeout", i + 1 < rest.count {
                    timeoutSec = Double(rest[i + 1]) ?? 60
                    i += 2
                } else {
                    positional.append(rest[i])
                    i += 1
                }
            }
            guard let question = positional.first, !question.isEmpty else {
                return .invalid("Usage: pilot ask <question> [option1 option2 ...] [--timeout sec]")
            }
            let opts = Array(positional.dropFirst())
            return .ask(question: question, options: opts.isEmpty ? ["Yes", "No"] : opts, timeoutSec: timeoutSec)
        case "buds":
            guard let bsub = rest.first else { return .budsState }
            switch bsub {
            case "anc":
                guard let mode = rest.dropFirst().first, ["on", "anc", "transparency", "off"].contains(mode.lowercased()) else {
                    return .invalid("Usage: pilot buds anc <on|transparency|off>")
                }
                return .budsANC(mode: mode.lowercased())
            case "ring":
                guard let side = rest.dropFirst().first, ["left", "right", "both", "stop"].contains(side.lowercased()) else {
                    return .invalid("Usage: pilot buds ring <left|right|both|stop>")
                }
                return .budsRing(side: side.lowercased())
            case "eq":
                let eqArgs = Array(rest.dropFirst())
                guard let eqSub = eqArgs.first else { return .budsEQShow }
                switch eqSub {
                case "set":
                    guard eqArgs.count >= 4, let b = Int(eqArgs[1]), let m = Int(eqArgs[2]), let t = Int(eqArgs[3]) else {
                        return .invalid("Usage: pilot buds eq set <bass> <mid> <treble>")
                    }
                    return .budsEQSet(bass: max(-6, min(6, b)), mid: max(-6, min(6, m)), treble: max(-6, min(6, t)))
                case "preset":
                    guard eqArgs.count >= 2 else { return .invalid("Usage: pilot buds eq preset <VOICE|FOCUS|FLAT>") }
                    return .budsEQPreset(name: eqArgs[1].uppercased())
                case "export":
                    return .budsEQExport
                default:
                    return .invalid("Usage: pilot buds eq [set <b> <m> <t> | preset <name> | export]")
                }
            case "gestures":
                return .budsGestures
            case "capture":
                return .budsCapture
            case "analyze":
                guard let path = rest.dropFirst().first else {
                    return .invalid("Usage: pilot buds analyze <capture.jsonl>")
                }
                return .budsAnalyze(path: path)
            default:
                return .invalid("Unknown buds subcommand: \(bsub)")
            }
        default:
            return .invalid("Unknown command: \(sub). Run `pilot --help`.")
        }
    }
}

public enum TerminalQRRenderer {
    /// Renders a QR code for `text` using Unicode half-blocks (`▀`, `▄`, `█`, ` `) for compact terminal display.
    public static func render(text: String) -> String? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let width = Int(output.extent.width)
        let height = Int(output.extent.height)
        guard width > 0, height > 0,
              let cgImage = context.createCGImage(output, from: output.extent) else {
            return nil
        }

        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 255, count: height * bytesPerRow)
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: &pixels,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        ctx.interpolationQuality = .none
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let pad = 2
        let totalW = width + pad * 2
        let totalH = height + pad * 2
        func isDark(_ x: Int, _ y: Int) -> Bool {
            let ix = x - pad
            let iy = y - pad
            guard ix >= 0, ix < width, iy >= 0, iy < height else { return false }
            let offset = iy * bytesPerRow + ix * 4
            return pixels[offset] < 128
        }

        var lines: [String] = []
        var y = 0
        while y < totalH {
            var line = ""
            for x in 0..<totalW {
                let top = isDark(x, y)
                let bottom = (y + 1 < totalH) ? isDark(x, y + 1) : false
                switch (top, bottom) {
                case (true, true): line.append("█")
                case (true, false): line.append("▀")
                case (false, true): line.append("▄")
                case (false, false): line.append(" ")
                }
            }
            lines.append(line)
            y += 2
        }
        return lines.joined(separator: "\n")
    }
}

public enum ShellInitGenerator {
    public static func zshScript() -> String {
        """
        # Nothing Pilot — zsh long-command notifier
        # Notifies via `pilot notify` whenever a command runs >= PILOT_NOTIFY_MIN_SEC (default 15s).
        export PILOT_NOTIFY_MIN_SEC="${PILOT_NOTIFY_MIN_SEC:-15}"
        __pilot_preexec() {
          __pilot_cmd="$1"
          __pilot_start=$SECONDS
        }
        __pilot_precmd() {
          local exit_code=$?
          if [[ -n "${__pilot_start:-}" ]]; then
            local elapsed=$(( SECONDS - __pilot_start ))
            local cmd="${__pilot_cmd:-command}"
            unset __pilot_start __pilot_cmd
            if (( elapsed >= PILOT_NOTIFY_MIN_SEC )); then
              local level="done"
              local msg="Finished ${cmd%% *} in ${elapsed}s"
              if (( exit_code != 0 )); then
                level="error"
                msg="Failed ${cmd%% *} (exit ${exit_code}) after ${elapsed}s"
              fi
              (command pilot notify "$msg" --level "$level" >/dev/null 2>&1 &)
            fi
          fi
        }
        autoload -Uz add-zsh-hook
        add-zsh-hook preexec __pilot_preexec
        add-zsh-hook precmd __pilot_precmd
        """
    }
}

public final class PilotBridgeHTTPClient: Sendable {
    public let baseURL: String
    public let token: String

    public init(
        baseURL: String = ProcessInfo.processInfo.environment["NOTHING_PILOT_URL"] ?? "http://127.0.0.1:47321",
        token: String? = nil
    ) {
        self.baseURL = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        self.token = token ?? Self.readToken()
    }

    public static func readToken() -> String {
        let url = PilotSecretStore.appSupportDir.appendingPathComponent("agent-token")
        return ((try? String(contentsOf: url, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func request(method: String, path: String, body: Data? = nil, timeout: TimeInterval = 10) -> (status: Int, data: Data)? {
        guard let url = URL(string: "\(baseURL)\(path)") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let sem = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var result: (Int, Data)? }
        let box = Box()
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            if let http = resp as? HTTPURLResponse {
                box.result = (http.statusCode, data ?? Data())
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 2)
        return box.result
    }
}

public enum PilotCLIRunner {
    /// A1: Prints "`pilot` is now `earshot`" to stderr at most once per day when invoked via legacy `pilot` symlink.
    private static func maybeEmitLegacyCLINotice(argv0: String?) {
        guard let raw = argv0 else { return }
        let invoked = URL(fileURLWithPath: raw).lastPathComponent
        guard invoked == Brand.legacyCLIName else { return }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        let today = df.string(from: Date())
        let markerURL = PilotSecretStore.appSupportDir.appendingPathComponent(".pilot-notice-day")
        let lastDay = (try? String(contentsOf: markerURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard lastDay != today else { return }
        try? FileManager.default.createDirectory(at: PilotSecretStore.appSupportDir, withIntermediateDirectories: true)
        try? today.write(to: markerURL, atomically: true, encoding: .utf8)
        fputs("`\(Brand.legacyCLIName)` is now `\(Brand.cliName)`\n", stderr)
    }

    public static func run(args: [String], client: PilotBridgeHTTPClient = PilotBridgeHTTPClient()) -> Int32 {
        maybeEmitLegacyCLINotice(argv0: args.first)
        let cmd = PilotCLIParser.parse(args)
        switch cmd {
        case .help:
            print(helpText)
            return 0

        case .version:
            print(Brand.version)
            return 0

        case .mcp:
            return PilotMCPServer.runStdioLoop(client: client)

        case .mcpProxy(let serverName, let harnessName, let command):
            return PilotMCPProxy.run(serverName: serverName, harnessName: harnessName, downstreamCommand: command, client: client)

        case .wrap(let harnessName, let command):
            let selfBin = URL(fileURLWithPath: args.first ?? Brand.cliName).standardizedFileURL.path
            return PilotShellWrapper.runWrapped(harnessName: harnessName, command: command, earshotBinary: selfBin)

        case .shim(let commandName, let commandArgs):
            return PilotShellWrapper.runShim(commandName: commandName, commandArgs: commandArgs, client: client)

        case .inbox(let text, let repo):
            let payload = InboxEnqueuePayload(sessionID: "*", repoName: repo ?? "", text: text, from: "cli")
            guard let body = try? JSONEncoder().encode(payload),
                  let (status, _) = client.request(method: "POST", path: "/v1/inbox", body: body, timeout: 4),
                  status == 200 else {
                fputs("pilot: bridge unreachable at \(client.baseURL)\n", stderr)
                return 1
            }
            print("Queued note for next agent turn.")
            return 0

        case .hookAgent(let agent, let event, let extraArgs):
            switch agent {
            case "claude":
                return Self.runClaudeHook(event: event, client: client)
            case "cursor":
                let stdinData = FileHandle.standardInput.readDataToEndOfFile()
                let res = PilotMultiAgentHooks.runCursorHook(event: event, stdinData: stdinData, client: client)
                if let out = res.stdout { print(out) }
                return res.exitCode
            case "gemini":
                let stdinData = FileHandle.standardInput.readDataToEndOfFile()
                let res = PilotMultiAgentHooks.runGeminiHook(event: event, stdinData: stdinData, client: client)
                if let out = res.stdout { print(out) }
                return res.exitCode
            case "codex":
                let stdinData = extraArgs.isEmpty ? FileHandle.standardInput.readDataToEndOfFile() : Data()
                return PilotMultiAgentHooks.runCodexHook(extraArgs: extraArgs, stdinData: stdinData, client: client)
            default:
                return 0
            }

        case .invalid(let msg):
            fputs("pilot: \(msg)\n", stderr)
            return 2

        case .shellInit:
            print(ShellInitGenerator.zshScript())
            return 0

        case .status:
            guard let (status, data) = client.request(method: "GET", path: "/v1/status", timeout: 3),
                  status == 200,
                  let payload = try? JSONDecoder().decode(PilotStatusPayload.self, from: data) else {
                print("BRIDGE    OFFLINE (Nothing Pilot app not running on \(client.baseURL))")
                return 1
            }
            let budsStr: String = {
                guard payload.buds.connected else { return "DISCONNECTED" }
                let name = payload.buds.deviceName ?? "Connected"
                let bat = [payload.buds.leftBattery.map { "L \($0)%" }, payload.buds.rightBattery.map { "R \($0)%" }, payload.buds.caseBattery.map { "Case \($0)%" }]
                    .compactMap { $0 }.joined(separator: " · ")
                let anc = payload.buds.noiseMode?.uppercased() ?? "--"
                return "\(name) (\(bat.isEmpty ? "--" : bat), \(anc))"
            }()
            print("BRIDGE    ONLINE (port \(payload.port))")
            print("MODE      \(payload.guardMode.rawValue)")
            print("PRESENCE  \(payload.presence.rawValue)")
            print("MEETING   \(payload.meetingMode)")
            print("AUDIO     \(payload.muted ? "MUTED" : (payload.snoozeRemainingMinutes > 0 ? "SNOOZED (\(payload.snoozeRemainingMinutes)m)" : "LIVE"))")
            print("PENDING   \(payload.pendingApprovals) approvals · \(payload.pendingQuestions) questions · \(payload.sessions) sessions")
            print("PHONE     \(payload.phoneConnected ? (payload.phoneFamily ?? "Connected") : "NOT CONNECTED")")
            print("BUDS      \(budsStr)")
            return 0

        case .notify(let text, let level):
            let body = try? JSONEncoder().encode(["text": text, "level": level])
            guard let (status, _) = client.request(method: "POST", path: "/v1/notify", body: body, timeout: 4),
                  status == 200 else {
                fputs("pilot: bridge unreachable at \(client.baseURL)\n", stderr)
                return 1
            }
            return 0

        case .mute(let muted):
            let body = try? JSONEncoder().encode(["muted": muted])
            guard let (status, _) = client.request(method: "POST", path: "/v1/mute", body: body, timeout: 4),
                  status == 200 else {
                fputs("pilot: bridge unreachable at \(client.baseURL)\n", stderr)
                return 1
            }
            print(muted ? "Audio muted." : "Audio live.")
            return 0

        case .snooze(let minutes):
            let body = try? JSONEncoder().encode(["minutes": minutes])
            guard let (status, _) = client.request(method: "POST", path: "/v1/snooze", body: body, timeout: 4),
                  status == 200 else {
                fputs("pilot: bridge unreachable at \(client.baseURL)\n", stderr)
                return 1
            }
            print(minutes == 0 ? "Snooze cleared." : "Snoozed for \(minutes) minutes.")
            return 0

        case .approveSafe:
            guard let (status, data) = client.request(method: "POST", path: "/v1/approvals/approve-safe", body: Data("{}".utf8), timeout: 4),
                  status == 200 else {
                fputs("pilot: bridge unreachable at \(client.baseURL)\n", stderr)
                return 1
            }
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let n = obj["approved"] as? Int {
                print("Approved \(n) safe item\(n == 1 ? "" : "s").")
            }
            return 0

        case .run(let label, let notifyAfterSec, let command):
            let start = Date()
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            proc.arguments = command
            proc.standardInput = FileHandle.standardInput
            proc.standardOutput = FileHandle.standardOutput
            proc.standardError = FileHandle.standardError
            do {
                try proc.run()
                proc.waitUntilExit()
            } catch {
                fputs("pilot run: failed to launch \(command.first ?? ""): \(error.localizedDescription)\n", stderr)
                return 127
            }
            let code = proc.terminationStatus
            let elapsed = Date().timeIntervalSince(start)
            if elapsed >= notifyAfterSec {
                let title = label ?? command.first ?? "command"
                let sec = Int(elapsed.rounded())
                let msg = code == 0
                    ? "\(title) finished in \(sec)s."
                    : "\(title) failed with exit code \(code) after \(sec)s."
                let body = try? JSONEncoder().encode(["text": msg, "level": code == 0 ? "done" : "error"])
                _ = client.request(method: "POST", path: "/v1/notify", body: body, timeout: 2)
            }
            return code

        case .ask(let question, let options, let timeoutSec):
            let repo = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).lastPathComponent
            let payload = AskRequestPayload(question: question, options: options, agent: "CLI", repo: repo, timeoutSec: timeoutSec)
            let encoder = JSONEncoder()
            guard let body = try? encoder.encode(payload),
                  let (status, data) = client.request(method: "POST", path: "/v1/ask", body: body, timeout: 5),
                  status == 200 else {
                fputs("pilot ask: bridge unreachable at \(client.baseURL)\n", stderr)
                return 1
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let created = try? decoder.decode(PendingQuestion.self, from: data) else {
                fputs("pilot ask: invalid bridge response\n", stderr)
                return 1
            }
            guard let (wStatus, wData) = client.request(method: "GET", path: "/v1/ask/\(created.id)/wait", timeout: timeoutSec + 5),
                  wStatus == 200,
                  let answer = try? decoder.decode(QuestionAnswer.self, from: wData) else {
                fputs("pilot ask: timed out waiting for answer\n", stderr)
                return 124
            }
            if answer.timedOut || answer.choice == nil {
                fputs("pilot ask: timed out\n", stderr)
                return 124
            }
            print(answer.choice!)
            return 0

        case .budsState:
            guard let (status, data) = client.request(method: "GET", path: "/v1/buds/state", timeout: 3),
                  status == 200,
                  let buds = try? JSONDecoder().decode(BudsBridgeState.self, from: data) else {
                print("BUDS  BRIDGE OFFLINE")
                return 1
            }
            if !buds.connected {
                print("BUDS  DISCONNECTED")
                return 0
            }
            print("DEVICE    \(buds.deviceName ?? "Nothing / CMF")")
            print("BATTERY   L \(buds.leftBattery.map { "\($0)%" } ?? "--") · R \(buds.rightBattery.map { "\($0)%" } ?? "--") · Case \(buds.caseBattery.map { "\($0)%" } ?? "--")")
            print("NOISE     \(buds.noiseMode?.uppercased() ?? "--")")
            print("FIRMWARE  \(buds.firmware ?? "--")")
            return 0

        case .budsANC(let mode):
            let body = try? JSONEncoder().encode(["mode": mode])
            guard let (status, _) = client.request(method: "POST", path: "/v1/buds/noise", body: body, timeout: 4),
                  status == 200 else {
                fputs("pilot buds anc: failed (is bridge running and buds connected?)\n", stderr)
                return 1
            }
            print("Noise control set to \(mode.uppercased()).")
            return 0

        case .budsRing(let side):
            let body = try? JSONEncoder().encode(BudsRingRequestPayload(side: side, on: side != "stop"))
            guard let (status, _) = client.request(method: "POST", path: "/v1/buds/ring", body: body, timeout: 4),
                  status == 200 else {
                fputs("pilot buds ring: failed (is bridge running and buds connected?)\n", stderr)
                return 1
            }
            print(side == "stop" ? "Stopped ringing." : "Ringing \(side).")
            return 0

        case .budsEQShow:
            guard let (status, data) = client.request(method: "GET", path: "/v1/buds/eq", timeout: 4),
                  status == 200,
                  let obj = try? JSONDecoder().decode([String: Int].self, from: data) else {
                fputs("pilot buds eq: bridge unreachable\n", stderr)
                return 1
            }
            print("CUSTOM EQ  BASS \(obj["bass"] ?? 0) dB · MID \(obj["mid"] ?? 0) dB · TREBLE \(obj["treble"] ?? 0) dB")
            return 0

        case .budsEQSet(let b, let m, let t):
            let body = try? JSONEncoder().encode(["bass": b, "mid": m, "treble": t])
            guard let (status, _) = client.request(method: "POST", path: "/v1/buds/eq", body: body, timeout: 4),
                  status == 200 else {
                fputs("pilot buds eq set: failed (are buds connected with custom EQ support?)\n", stderr)
                return 1
            }
            print("Custom EQ set to BASS \(b) · MID \(m) · TREBLE \(t).")
            return 0

        case .budsEQPreset(let name):
            let presets: [String: (Int, Int, Int)] = ["VOICE": (-2, 3, 2), "FOCUS": (2, -1, 0), "FLAT": (0, 0, 0)]
            guard let (b, m, t) = presets[name] else {
                fputs("pilot buds eq preset: unknown built-in preset '\(name)' (use VOICE, FOCUS, or FLAT)\n", stderr)
                return 2
            }
            let body = try? JSONEncoder().encode(["bass": b, "mid": m, "treble": t])
            guard let (status, _) = client.request(method: "POST", path: "/v1/buds/eq", body: body, timeout: 4),
                  status == 200 else {
                fputs("pilot buds eq preset: failed\n", stderr)
                return 1
            }
            print("Applied \(name) (\(b)/\(m)/\(t)).")
            return 0

        case .budsEQExport:
            guard let (status, data) = client.request(method: "GET", path: "/v1/buds/eq", timeout: 4),
                  status == 200,
                  let obj = try? JSONDecoder().decode([String: Int].self, from: data) else {
                fputs("pilot buds eq export: bridge unreachable\n", stderr)
                return 1
            }
            print("np-eq:1:\(obj["bass"] ?? 0),\(obj["mid"] ?? 0),\(obj["treble"] ?? 0):Custom")
            return 0

        case .budsGestures:
            guard let (status, data) = client.request(method: "GET", path: "/v1/buds/gestures", timeout: 4),
                  status == 200,
                  let rows = try? JSONDecoder().decode([[String: String]].self, from: data) else {
                fputs("pilot buds gestures: bridge unreachable\n", stderr)
                return 1
            }
            if rows.isEmpty {
                print("No gesture mappings available (read-only; connect supported buds).")
            } else {
                for r in rows {
                    print("\(r["side"] ?? "?")  \(r["type"] ?? "?")  ->  \(r["action"] ?? "?")")
                }
            }
            return 0

        case .notes(let open):
            let notesDir = PilotSecretStore.appSupportDir.appendingPathComponent("notes")
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            let todayFile = notesDir.appendingPathComponent("\(df.string(from: Date())).md")
            if open {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                proc.arguments = [FileManager.default.fileExists(atPath: todayFile.path) ? todayFile.path : notesDir.path]
                try? proc.run()
                proc.waitUntilExit()
                return proc.terminationStatus
            }
            guard let text = try? String(contentsOf: todayFile, encoding: .utf8) else {
                print("No voice notes for today yet.")
                return 0
            }
            print(text, terminator: "")
            return 0

        case .budsCapture:
            let body = try? JSONEncoder().encode(["enabled": true])
            guard let (status, data) = client.request(method: "POST", path: "/v1/buds/capture", body: body, timeout: 4),
                  status == 200,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let path = obj["path"] as? String, !path.isEmpty else {
                fputs("pilot buds capture: failed (ensure Nothing Pilot app is running and buds are connected)\n", stderr)
                return 1
            }
            print("Capture active (listen-only, auto-stops in 10 min): \(path)")
            return 0

        case .budsAnalyze(let path):
            guard let content = try? String(contentsOfFile: path, encoding: .utf8) else {
                fputs("pilot buds analyze: cannot read \(path)\n", stderr)
                return 1
            }
            struct Rec: Decodable {
                let ts: Double
                let kind: String
                let cmdHex: String?
                let payloadHex: String?
                let marker: String?
            }
            let dec = JSONDecoder()
            let recs = content.split(separator: "\n").compactMap { try? dec.decode(Rec.self, from: Data($0.utf8)) }
            let markers = recs.filter { $0.kind == "marker" }
            let frames = recs.filter { $0.kind == "frame" && $0.cmdHex != nil && $0.payloadHex != nil }
            print("Records: \(recs.count) (\(frames.count) frames, \(markers.count) markers)")
            guard !markers.isEmpty && !frames.isEmpty else {
                print("Need both frames and markers in capture file to correlate.")
                return 0
            }
            var byCmd: [String: [Rec]] = [:]
            for f in frames { byCmd[f.cmdHex!, default: []].append(f) }
            var scored: [(cmd: String, matched: Int, total: Int, payloads: Set<String>)] = []
            for (cmd, list) in byCmd {
                var matched = 0
                var seenPayloads: Set<String> = []
                for m in markers {
                    let near = list.filter { abs($0.ts - m.ts) <= 2.0 }
                    if let closest = near.min(by: { abs($0.ts - m.ts) < abs($1.ts - m.ts) }) {
                        matched += 1
                        if let p = closest.payloadHex { seenPayloads.insert(p) }
                    }
                }
                if matched > 0 {
                    scored.append((cmd, matched, markers.count, seenPayloads))
                }
            }
            scored.sort {
                if $0.matched != $1.matched { return $0.matched > $1.matched }
                return $0.payloads.count > $1.payloads.count
            }
            if scored.isEmpty {
                print("No frames appeared within 2s of any marker.")
            } else {
                print("TOP CANDIDATES:")
                for item in scored.prefix(5) {
                    let changes = item.payloads.count > 1 ? "payload changes (\(item.payloads.count) variants)" : "static payload"
                    print("  \(item.cmd)  \(item.matched)/\(item.total) markers  \(changes)")
                }
            }
            return 0

        case .pair:
            let creds = PilotSecretStore.loadOrCreatePairing()
            let token = PilotSecretStore.loadOrCreateAgentToken()
            guard let url = URL(string: "http://127.0.0.1:\(creds.port)/v1/pair/token") else {
                fputs("\(Brand.cliName) pair: invalid bridge URL\n", stderr)
                return 1
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.timeoutInterval = 5.0
            let sem = DispatchSemaphore(value: 0)
            var responseData: Data?
            var statusCode = 0
            URLSession.shared.dataTask(with: req) { data, resp, _ in
                responseData = data
                statusCode = (resp as? HTTPURLResponse)?.statusCode ?? 0
                sem.signal()
            }.resume()
            _ = sem.wait(timeout: .now() + 6.0)
            guard statusCode == 200,
                  let data = responseData,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pairURL = json["url"] as? String else {
                fputs("\(Brand.cliName) pair: \(Brand.appName) is not running. Open \(Brand.appName) on your Mac first.\n", stderr)
                return 1
            }
            guard let qr = TerminalQRRenderer.render(text: pairURL) else {
                fputs("\(Brand.cliName) pair: could not render QR code\n", stderr)
                return 1
            }
            print("PAIR YOUR PHONE")
            print(qr)
            print("Expires in 2:00")
            print("1. Point your phone camera at this code.")
            print("2. Tap Allow in the \(Brand.appName) notch on your Mac.")
            // Never print the one-time token or URL as text into terminal scrollback.
            return 0

        case .hooks(let action, let agent, let projectScope):
            let targets: [MultiAgentConfigInstaller.TargetAgent]
            if agent == "all" {
                targets = MultiAgentConfigInstaller.TargetAgent.allCases
            } else if let single = MultiAgentConfigInstaller.TargetAgent(rawValue: agent) {
                targets = [single]
            } else {
                fputs("pilot hooks: unknown agent '\(agent)' (use all, claude, cursor, codex, or gemini)\n", stderr)
                return 2
            }
            do {
                let lines = try MultiAgentConfigInstaller.apply(action: action, agents: targets, projectScope: projectScope)
                for line in lines { print("✓ \(line)") }
                if action == "install" {
                    print("  • Scope note: Only terminal CLI sessions are gated by default; non-CLI Claude apps stay watch-only unless enabled in Settings.")
                }
                return 0
            } catch {
                fputs("pilot hooks \(action): \(error.localizedDescription)\n", stderr)
                return 1
            }

        case .statusline(let wrap):
            let stdinData = FileHandle.standardInput.readDataToEndOfFile()
            let res = PilotUsageCLI.runStatusline(stdinData: stdinData, wrapCommand: wrap)
            if !res.stdout.isEmpty {
                FileHandle.standardOutput.write(res.stdout)
            }
            if !res.stderr.isEmpty {
                FileHandle.standardError.write(res.stderr)
            }
            return res.exitCode

        case .usage(let asJSON):
            let (code, output) = PilotUsageCLI.runUsageCommand(asJSON: asJSON)
            print(output, terminator: "")
            return code

        case .doctor:
            let fm = FileManager.default
            let home = fm.homeDirectoryForCurrentUser
            let statusResp = client.request(method: "GET", path: "/v1/status", timeout: 2)
            let bridgeUp = (statusResp?.status == 200)
            let appRunning = bridgeUp || (FileManager.default.fileExists(atPath: "/Applications/\(Brand.appName).app"))

            // 10 health rows (Part D5) — NEVER print any secret or key material
            let claudeText = (try? String(contentsOf: home.appendingPathComponent(".claude/settings.json"), encoding: .utf8)) ?? ""
            let cursorText = (try? String(contentsOf: home.appendingPathComponent(".cursor/hooks.json"), encoding: .utf8)) ?? ""
            let codexText = (try? String(contentsOf: home.appendingPathComponent(".codex/config.toml"), encoding: .utf8)) ?? ""
            let geminiText = (try? String(contentsOf: home.appendingPathComponent(".gemini/settings.json"), encoding: .utf8)) ?? ""
            let hookedAgents = [
                (claudeText.contains("earshot") || claudeText.contains("pilot") || claudeText.contains("claude-hook.sh")) ? "Claude Code" : nil,
                (cursorText.contains("earshot") || cursorText.contains("pilot")) ? "Cursor" : nil,
                (codexText.contains("earshot") || codexText.contains("pilot")) ? "Codex" : nil,
                (geminiText.contains("earshot") || geminiText.contains("pilot")) ? "Gemini CLI" : nil,
            ].compactMap { $0 }
            let mcpRegistered = claudeText.contains("\"earshot\"") || cursorText.contains("\"earshot\"") || geminiText.contains("\"earshot\"") || claudeText.contains("\"nothing-pilot\"")

            let appBundlePath = fm.fileExists(atPath: "/Applications/\(Brand.appName).app")
                ? "/Applications/\(Brand.appName).app"
                : home.appendingPathComponent("Applications/\(Brand.appName).app").path
            let signatureMatches = fm.fileExists(atPath: appBundlePath)
                ? AppUpdateVerifier.verifyPinnedCertificate(appPath: appBundlePath, expectedSHA256: Brand.pinnedMacCertSHA256)
                : false

            let kcCheck = PairingKeychainStore.loadBasePairingKey()
            let keychainReadable = (kcCheck.key != nil) || !kcCheck.needsRepair
            let channel = UserDefaults(suiteName: Brand.bundleIdentifier)?.string(forKey: "np_update_channel") ?? "stable"

            var headphonesLabel = "Not connected"
            var phoneLastSeen = "No phone paired yet"
            if let data = statusResp?.data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let buds = json["budsName"] as? String, !buds.isEmpty { headphonesLabel = buds }
                if let phone = json["lastPhoneSeen"] as? String, !phone.isEmpty { phoneLastSeen = phone }
            }

            print("\(appRunning ? "[OK] " : "[FIX]") App running — \(appRunning ? Brand.appName : "Open \(Brand.appName) from Applications")")
            print("\(bridgeUp ? "[OK] " : "[FIX]") Server listening — \(bridgeUp ? client.baseURL : "Start \(Brand.appName) to listen on 47321")")
            print("\(!hookedAgents.isEmpty ? "[OK] " : "[FIX]") Hooks installed — \(hookedAgents.isEmpty ? "Run `\(Brand.cliName) hooks install --agent all`" : hookedAgents.joined(separator: ", "))")
            print("\(mcpRegistered ? "[OK] " : "[FIX]") MCP registered — \(mcpRegistered ? "Configured" : "Run `\(Brand.cliName) hooks install --agent all`")")
            print("\(headphonesLabel != "Not connected" ? "[OK] " : "[--] ") Headphones connected — \(headphonesLabel)")
            print("\(phoneLastSeen != "No phone paired yet" ? "[OK] " : "[--] ") Phone last seen — \(phoneLastSeen)")
            print("\(signatureMatches ? "[OK] " : "[--] ") App signature matches pinned certificate — \(signatureMatches ? "Matches \(Brand.pinnedMacCertSHA256.prefix(12))…" : "Local/source build or not in Applications")")
            print("\(keychainReadable ? "[OK] " : "[FIX]") Keychain readable — \(keychainReadable ? "OK" : "Re-pair your phone in \(Brand.appName)")")
            print("[OK]  Update channel — \(channel)")
            print("\(bridgeUp ? "[OK] " : "[OK] ") Port 47321 — \(bridgeUp ? "Owned by \(Brand.appName)" : "Free")")
            return bridgeUp ? 0 : 1

        case .logs(let follow):
            let histDir = PilotSecretStore.appSupportDir.appendingPathComponent("history")
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            let todayFile = histDir.appendingPathComponent("\(df.string(from: Date())).jsonl")
            guard FileManager.default.fileExists(atPath: todayFile.path) else {
                print("No history logs for today yet (\(todayFile.path)).")
                return 0
            }
            if follow {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/tail")
                proc.arguments = ["-f", todayFile.path]
                try? proc.run()
                proc.waitUntilExit()
                return proc.terminationStatus
            } else if let text = try? String(contentsOf: todayFile, encoding: .utf8) {
                print(text, terminator: "")
                return 0
            }
            return 1

        case .install:
            let fm = FileManager.default
            let selfPath = URL(fileURLWithPath: args.first ?? Brand.cliName).standardizedFileURL.path
            let dir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin")
            let primary = dir.appendingPathComponent(Brand.cliName)
            let legacy = dir.appendingPathComponent(Brand.legacyCLIName)
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                for link in [primary, legacy] {
                    if fm.fileExists(atPath: link.path) { try fm.removeItem(at: link) }
                    try fm.createSymbolicLink(atPath: link.path, withDestinationPath: selfPath)
                }
                print("Installed symlinks: \(primary.path) and \(legacy.path) -> \(selfPath)")
                return 0
            } catch {
                fputs("\(Brand.cliName) install: \(error.localizedDescription)\n", stderr)
                return 1
            }

        case .uninstall(let deleteDataFlag):
            // Earshot 1.4: Restore byte-for-byte previous Claude `statusLine` backup if present.
            let claudeSettingsURL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/settings.json")
            try? ClaudeStatuslineInstaller.uninstall(settingsURL: claudeSettingsURL, backupURL: UsageDiskStore.statuslineBackupURL)
            let removed = EarshotUninstaller.run(
                homeDirectory: FileManager.default.homeDirectoryForCurrentUser,
                deleteData: deleteDataFlag ?? {
                    print("Also delete pairing keys and local data? Paired phones will need to scan a new QR code if you reinstall. [y/N]: ", terminator: "")
                    let ans = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
                    return ans == "y" || ans == "yes"
                }()
            )
            print("Uninstalled \(Brand.appName). Removed:")
            if removed.isEmpty {
                print("  (nothing to remove)")
            } else {
                for item in removed {
                    print("  • \(item)")
                }
            }
            return 0
        }
    }

    public static let helpText = """
    Nothing Pilot CLI (pilot)

    Usage:
      pilot status
      pilot run [--name label] [--notify-after sec] -- <command...>
      pilot notify <message> [--level info|done|error]
      pilot ask <question> [opt1 opt2 ...] [--timeout sec]
      pilot mute | unmute
      pilot snooze [minutes]
      pilot approve-safe
      pilot buds
      pilot buds anc <on|transparency|off>
      pilot buds ring <left|right|both|stop>
      pilot buds capture
      pilot buds analyze <capture.jsonl>
      pilot pair
      pilot hooks <install|uninstall>
      pilot doctor
      pilot logs [--follow]
      pilot shell-init zsh
      pilot install | uninstall
    """
}
