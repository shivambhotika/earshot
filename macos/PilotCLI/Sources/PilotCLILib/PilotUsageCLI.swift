import Foundation
import AgentBridge

// MARK: - Earshot 1.4 CLI: `earshot statusline [--wrap '<cmd>']` & `earshot usage [--json]`

public enum PilotUsageCLI {
    public struct StatuslineRunResult: Equatable, Sendable {
        public let exitCode: Int32
        public let stdout: Data
        public let stderr: Data
        public let parsedSnapshot: ClaudeStatuslineSnapshot?
    }

    /// Runs `earshot statusline` on raw stdin bytes (unit-testable, < 50 ms).
    /// - Parses ONLY the 6 allowlisted fields (never message text).
    /// - Writes atomically to `usage-claude.json` and optionally posts to local loopback bridge.
    /// - If `wrapCommand` is provided, pipes stdin unchanged to their command and returns their exact stdout/stderr/exitCode.
    public static func runStatusline(
        stdinData: Data,
        wrapCommand: String?,
        usageFileURL: URL = UsageDiskStore.claudeUsageURL,
        postToLocalBridge: Bool = true,
        now: Date = Date()
    ) -> StatuslineRunResult {
        let parsed = ClaudeStatuslineParser.parse(stdinData, now: now)
        if let parsed {
            UsageDiskStore.saveClaude(parsed, to: usageFileURL)
            if postToLocalBridge {
                postUsageToLoopbackBestEffort(parsed)
            }
        }

        if let wrap = wrapCommand, !wrap.isEmpty {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/sh")
            proc.arguments = ["-c", wrap]
            let inPipe = Pipe()
            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardInput = inPipe
            proc.standardOutput = outPipe
            proc.standardError = errPipe

            do {
                try proc.run()
                inPipe.fileHandleForWriting.write(stdinData)
                try? inPipe.fileHandleForWriting.close()
                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                return StatuslineRunResult(
                    exitCode: proc.terminationStatus,
                    stdout: outData,
                    stderr: errData,
                    parsedSnapshot: parsed
                )
            } catch {
                let errBytes = Data("earshot statusline wrap failed: \(error.localizedDescription)\n".utf8)
                return StatuslineRunResult(exitCode: 1, stdout: Data(), stderr: errBytes, parsedSnapshot: parsed)
            }
        }

        let line: String
        if let parsed {
            let formatted = ClaudeStatuslineParser.formatStatusLine(parsed, now: now)
            line = formatted.isEmpty ? "" : "\(formatted)\n"
        } else {
            line = ""
        }
        return StatuslineRunResult(
            exitCode: 0,
            stdout: Data(line.utf8),
            stderr: Data(),
            parsedSnapshot: parsed
        )
    }

    /// Runs `earshot usage [--json]` and returns `(exitCode, output)`.
    /// Returns exit code `2` if any 5-hour window is >= 95% (so scripts can gate on it).
    public static func runUsageCommand(
        asJSON: Bool,
        claudeURL: URL = UsageDiskStore.claudeUsageURL,
        codexSessionsRoot: URL? = nil,
        now: Date = Date()
    ) -> (exitCode: Int32, output: String) {
        let claude = UsageDiskStore.loadClaude(from: claudeURL)
        let watcher = CodexUsageWatcher(sessionsRoot: codexSessionsRoot)
        let codex = watcher.pollDisk(now: now)

        let agg = UsageAggregateSnapshot(
            claude: claude,
            codex: codex,
            codexFormatUnavailable: watcher.isFormatUnavailable
        )

        let exitCode: Int32 = agg.anyFiveHourAtOrAbove(95.0, at: now) ? 2 : 0

        if asJSON {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(agg), let json = String(data: data, encoding: .utf8) {
                return (exitCode, json + "\n")
            }
            return (exitCode, "{}\n")
        }

        let lines = agg.formattedLines(at: now)
        if lines.isEmpty {
            return (exitCode, "No Claude or Codex usage readings yet.\nCursor / Gemini usage: not available.\n")
        }
        return (exitCode, lines.joined(separator: "\n") + "\n")
    }

    /// Non-blocking ultra-short loopback POST (`127.0.0.1:47321/v1/usage`, 20ms timeout) so `statusline` stays < 50 ms.
    private static func postUsageToLoopbackBestEffort(_ snapshot: ClaudeStatuslineSnapshot) {
        guard let token = try? String(contentsOf: PilotSecretStore.agentTokenURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty,
              let body = try? JSONEncoder().encode(snapshot),
              let url = URL(string: "http://127.0.0.1:47321/v1/usage") else {
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 0.02)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let sem = DispatchSemaphore(value: 0)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 0.02
        cfg.timeoutIntervalForResource = 0.02
        let session = URLSession(configuration: cfg)
        let task = session.dataTask(with: req) { _, _, _ in sem.signal() }
        task.resume()
        _ = sem.wait(timeout: .now() + .milliseconds(20))
        session.invalidateAndCancel()
    }
}
