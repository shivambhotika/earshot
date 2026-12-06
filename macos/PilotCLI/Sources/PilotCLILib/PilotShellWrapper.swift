import Foundation
import AgentBridge

// MARK: - Layer 4: Universal Shell Command Wrapper (`earshot wrap -- <any-cli-agent>`)
// Works with Aider, Goose, Mentat, or any custom bash/Python agent that has zero hooks and zero MCP support.

public enum PilotShellWrapper {
    public static let defaultInterceptedCommands: [String] = [
        "rm", "git", "ssh", "scp", "kubectl", "terraform", "docker",
        "npm", "pnpm", "yarn", "pip", "pip3", "curl", "wget", "chmod", "chown"
    ]

    /// Creates a temporary PATH shim directory where each intercepted command invokes `earshot _shim <cmd> "$@"`.
    public static func createShimDirectory(
        earshotBinary: String,
        commands: [String] = defaultInterceptedCommands
    ) throws -> URL {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("earshot-wrap-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let escapedBin = earshotBinary.replacingOccurrences(of: "'", with: "'\\''")
        for cmd in commands {
            let script = """
            #!/bin/sh
            exec '\(escapedBin)' _shim '\(cmd)' "$@"
            """
            let fileURL = dir.appendingPathComponent(cmd)
            try script.write(to: fileURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fileURL.path)
        }
        return dir
    }

    /// Resolves the real binary on `realPath`, skipping any Earshot shim directory.
    public static func resolveRealBinary(named cmd: String, realPath: String) -> String? {
        let fm = FileManager.default
        for entry in realPath.split(separator: ":").map(String.init) {
            if entry.contains("earshot-wrap-") { continue }
            let candidate = URL(fileURLWithPath: entry).appendingPathComponent(cmd).path
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    public static func runWrapped(
        harnessName: String,
        command: [String],
        earshotBinary: String
    ) -> Int32 {
        guard let exe = command.first, !exe.isEmpty else {
            fputs("\(Brand.cliName) wrap: missing command after `--`\n", stderr)
            return 2
        }
        let shimDir: URL
        do {
            shimDir = try createShimDirectory(earshotBinary: earshotBinary)
        } catch {
            fputs("\(Brand.cliName) wrap: failed to create shim dir: \(error.localizedDescription)\n", stderr)
            return 1
        }
        defer { try? FileManager.default.removeItem(at: shimDir) }

        var env = ProcessInfo.processInfo.environment
        let originalPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["EARSHOT_REAL_PATH"] = originalPath
        env["EARSHOT_WRAP_HARNESS"] = harnessName
        env["PATH"] = "\(shimDir.path):\(originalPath)"

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = command
        proc.environment = env
        proc.standardInput = FileHandle.standardInput
        proc.standardOutput = FileHandle.standardOutput
        proc.standardError = FileHandle.standardError

        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus
        } catch {
            fputs("\(Brand.cliName) wrap: failed to launch '\(exe)': \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    public static func runShim(
        commandName: String,
        commandArgs: [String],
        client: PilotBridgeHTTPClient
    ) -> Int32 {
        let env = ProcessInfo.processInfo.environment
        let realPath = env["EARSHOT_REAL_PATH"] ?? env["PATH"] ?? "/usr/bin:/bin"
        let harness = env["EARSHOT_WRAP_HARNESS"] ?? "Wrapped CLI"
        let fullCommand = ([commandName] + commandArgs).joined(separator: " ")
        let cwd = FileManager.default.currentDirectoryPath
        let repoName = URL(fileURLWithPath: cwd).lastPathComponent.isEmpty ? "workspace" : URL(fileURLWithPath: cwd).lastPathComponent

        let payload = ApprovalRequestPayload(
            sessionID: "wrap-\(ProcessInfo.processInfo.processIdentifier)",
            agentName: harness,
            repoName: repoName,
            repoPath: cwd,
            toolName: "Bash",
            command: fullCommand,
            entrypoint: "cli"
        )
        if let body = try? JSONEncoder().encode(payload),
           let resp = client.request(method: "POST", path: "/v1/approvals", body: body, timeout: 600),
           resp.status == 200,
           let dec = try? JSONDecoder().decode(ApprovalDecision.self, from: resp.data),
           dec.resolution == .deny {
            let reason = (dec.steerMessage?.isEmpty == false) ? dec.steerMessage! : "Denied via \(Brand.appName)"
            fputs("Blocked by \(Brand.appName): \(reason)\n", stderr)
            return 126
        }

        guard let realBin = resolveRealBinary(named: commandName, realPath: realPath) else {
            fputs("\(Brand.cliName) wrap: '\(commandName)' not found on PATH\n", stderr)
            return 127
        }
        var cleanEnv = env
        cleanEnv["PATH"] = realPath
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: realBin)
        proc.arguments = commandArgs
        proc.environment = cleanEnv
        proc.standardInput = FileHandle.standardInput
        proc.standardOutput = FileHandle.standardOutput
        proc.standardError = FileHandle.standardError
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus
        } catch {
            return 126
        }
    }
}
