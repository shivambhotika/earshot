import Foundation
import AgentBridge

// MARK: - Layer 2: Universal MCP Approval Proxy (`earshot mcp-proxy`)
// Wraps ANY stdio MCP server so ANY MCP-compatible coding harness (T3 Code, OpenCode,
// Zed, Windsurf, Cline, Roo Code, Claude Desktop, Amp, etc.) gets full blocking approvals
// and per-tool policies without waiting for native vendor hook support.

public enum PilotMCPProxyAction: Equatable, Sendable {
    case forward(Data)
    case syntheticReply(Data)
}

public enum PilotMCPProxy {
    public typealias ApprovalHandler = (_ serverName: String, _ harnessName: String, _ toolName: String, _ argsSummary: String) -> (allowed: Bool, reason: String?)

    /// Pure, unit-testable JSON-RPC 2.0 line interceptor.
    /// Non-`tools/call` frames pass straight through; `tools/call` frames require Earshot approval first.
    public static func processClientLine(
        _ line: String,
        serverName: String,
        harnessName: String,
        approver: ApprovalHandler
    ) -> PilotMCPProxyAction {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (obj["method"] as? String) == "tools/call",
              let params = obj["params"] as? [String: Any],
              let rawToolName = params["name"] as? String else {
            return .forward(Data((line + "\n").utf8))
        }

        let argsObj = params["arguments"]
        let argsSummary: String = {
            guard let argsObj,
                  JSONSerialization.isValidJSONObject(argsObj),
                  let d = try? JSONSerialization.data(withJSONObject: argsObj, options: [.sortedKeys]),
                  let s = String(data: d, encoding: .utf8) else {
                return rawToolName
            }
            return s.count > 400 ? String(s.prefix(400)) + "…" : s
        }()

        let decision = approver(serverName, harnessName, rawToolName, argsSummary)
        if decision.allowed {
            return .forward(Data((line + "\n").utf8))
        }

        // Denied — NEVER forward to downstream MCP server; return a clean JSON-RPC tool error
        let reasonText = (decision.reason?.isEmpty == false)
            ? decision.reason!
            : "Denied via \(Brand.appName)"
        var reply: [String: Any] = [
            "jsonrpc": "2.0",
            "result": [
                "isError": true,
                "content": [
                    ["type": "text", "text": "Blocked by \(Brand.appName) (\(serverName)/\(rawToolName)): \(reasonText)"]
                ]
            ]
        ]
        if let id = obj["id"] {
            reply["id"] = id
        }
        let replyData = (try? JSONSerialization.data(withJSONObject: reply, options: [.withoutEscapingSlashes])) ?? Data("{}".utf8)
        var withNewline = replyData
        withNewline.append(0x0A)
        return .syntheticReply(withNewline)
    }

    /// Runs the live stdio MCP proxy wrapping `downstreamCommand`.
    public static func run(
        serverName: String,
        harnessName: String,
        downstreamCommand: [String],
        client: PilotBridgeHTTPClient
    ) -> Int32 {
        guard let exe = downstreamCommand.first, !exe.isEmpty else {
            fputs("\(Brand.cliName) mcp-proxy: missing downstream command after `--`\n", stderr)
            return 2
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = downstreamCommand

        let childIn = Pipe()
        let childOut = Pipe()
        proc.standardInput = childIn
        proc.standardOutput = childOut
        proc.standardError = FileHandle.standardError

        do {
            try proc.run()
        } catch {
            fputs("\(Brand.cliName) mcp-proxy: failed to start '\(exe)': \(error.localizedDescription)\n", stderr)
            return 1
        }

        let outLock = NSLock()
        let writeStdout: (Data) -> Void = { data in
            outLock.lock()
            FileHandle.standardOutput.write(data)
            outLock.unlock()
        }

        // Relay child stdout -> client stdout on background queue
        let relayGroup = DispatchGroup()
        relayGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { relayGroup.leave() }
            let fh = childOut.fileHandleForReading
            while true {
                let chunk = fh.availableData
                if chunk.isEmpty { break }
                writeStdout(chunk)
            }
        }

        let cwd = FileManager.default.currentDirectoryPath
        let repoName = URL(fileURLWithPath: cwd).lastPathComponent.isEmpty ? "workspace" : URL(fileURLWithPath: cwd).lastPathComponent
        let sessionID = "mcp-proxy-\(serverName)-\(ProcessInfo.processInfo.processIdentifier)"

        // Read client stdin line-by-line, gate `tools/call` via Earshot bridge
        while let line = readLine(strippingNewline: true) {
            let action = processClientLine(
                line,
                serverName: serverName,
                harnessName: harnessName
            ) { server, harness, tool, args in
                let payload = ApprovalRequestPayload(
                    sessionID: sessionID,
                    agentName: harness,
                    repoName: repoName,
                    repoPath: cwd,
                    toolName: "mcp:\(server):\(tool)",
                    command: "\(tool) \(args)",
                    entrypoint: "cli",
                    mcpServer: server
                )
                guard let body = try? JSONEncoder().encode(payload),
                      let resp = client.request(method: "POST", path: "/v1/approvals", body: body, timeout: 600),
                      resp.status == 200,
                      let dec = try? JSONDecoder().decode(ApprovalDecision.self, from: resp.data) else {
                    // Fail-open passthrough if Earshot isn't running so MCP doesn't wedge
                    return (true, nil)
                }
                switch dec.resolution {
                case .allow, .passthrough:
                    return (true, nil)
                case .deny:
                    return (false, dec.steerMessage)
                }
            }

            switch action {
            case .forward(let data):
                childIn.fileHandleForWriting.write(data)
            case .syntheticReply(let data):
                writeStdout(data)
            }
        }

        try? childIn.fileHandleForWriting.close()
        proc.waitUntilExit()
        relayGroup.wait()
        return proc.terminationStatus
    }
}
