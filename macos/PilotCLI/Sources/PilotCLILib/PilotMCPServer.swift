import Foundation
import AgentBridge

/// Native compiled Swift MCP Server (`pilot mcp`) speaking JSON-RPC 2.0 over stdio.
/// Eliminates Python startup overhead (<5 ms cold start) for Claude Code, Cursor, Codex, Gemini CLI, Windsurf, and Zed.
public enum PilotMCPServer {
    public static let serverVersion = Brand.version

    public static func runStdioLoop(client: PilotBridgeHTTPClient) -> Int32 {
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if let response = handleJSONRPCLine(trimmed, client: client) {
                print(response)
                fflush(stdout)
            }
        }
        return 0
    }

    public static func handleJSONRPCLine(_ line: String, client: PilotBridgeHTTPClient) -> String? {
        guard let rawData = line.data(using: .utf8),
              let msg = (try? JSONSerialization.jsonObject(with: rawData)) as? [String: Any] else {
            return nil
        }
        let method = (msg["method"] as? String) ?? ""
        let hasID = msg.keys.contains("id")
        let reqID: Any = msg["id"] ?? NSNull()
        let params = (msg["params"] as? [String: Any]) ?? [:]

        // Notifications have no `id` and expect no response
        if method == "notifications/initialized" || method.hasPrefix("notifications/") {
            return nil
        }

        if method == "initialize" {
            return encodeResult(id: reqID, result: [
                "protocolVersion": "2024-11-05",
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": Brand.mcpServerKey, "version": serverVersion],
            ])
        }

        if method == "ping" {
            return encodeResult(id: reqID, result: [String: Any]())
        }

        if method == "tools/list" {
            return encodeResult(id: reqID, result: ["tools": toolDefinitions()])
        }

        if method == "tools/call" {
            let toolName = (params["name"] as? String) ?? ""
            let args = (params["arguments"] as? [String: Any]) ?? [:]
            let text = executeTool(name: toolName, args: args, client: client)
            return encodeResult(id: reqID, result: [
                "content": [["type": "text", "text": text]]
            ])
        }

        if hasID {
            return encodeError(id: reqID, code: -32601, message: "Method not found: \(method)")
        }
        return nil
    }

    private static func executeTool(name: String, args: [String: Any], client: PilotBridgeHTTPClient) -> String {
        switch name {
        case "pilot_request_approval":
            let origin = TerminalOriginDetector.detect()
            let req = ApprovalRequestPayload(
                sessionID: (args["session_id"] as? String) ?? "mcp-session",
                agentName: (args["agent_name"] as? String) ?? "MCP Agent",
                repoName: (args["repo_name"] as? String) ?? defaultRepoName(),
                repoPath: FileManager.default.currentDirectoryPath,
                toolName: (args["tool_name"] as? String) ?? "Action",
                command: (args["command"] as? String) ?? "",
                entrypoint: "cli",
                permissionMode: "default",
                diffPreview: args["diff_preview"] as? String,
                terminalApp: origin.appName,
                terminalBundleID: origin.bundleID,
                sessionPID: origin.pid
            )
            guard let body = try? JSONEncoder().encode(req),
                  let (status, respData) = client.request(method: "POST", path: "/v1/approvals", body: body, timeout: 60),
                  status == 200,
                  let dec = try? JSONDecoder().decode(ApprovalDecision.self, from: respData) else {
                return "PASSTHROUGH: Nothing Pilot bridge unreachable — follow normal user confirmation."
            }
            switch dec.resolution {
            case .allow:
                return "APPROVED (by \(dec.decidedBy)). Proceed with action."
            case .passthrough:
                return "PASSTHROUGH (Nothing Pilot is in \(dec.decidedBy) mode — follow normal user confirmation)."
            case .deny:
                if let steer = dec.steerMessage, !steer.isEmpty {
                    return "DENIED WITH STEERING INSTRUCTION (by \(dec.decidedBy)): \(steer)"
                }
                return "DENIED (by \(dec.decidedBy)). Do NOT execute this action."
            }

        case "pilot_announce_done":
            let sessionID = (args["session_id"] as? String) ?? "mcp-session"
            let repoName = (args["repo_name"] as? String) ?? defaultRepoName()
            let payload: [String: Any] = [
                "type": "completed",
                "sessionID": sessionID,
                "agentName": (args["agent_name"] as? String) ?? "MCP Agent",
                "repoName": repoName,
                "summary": (args["summary"] as? String) ?? "Completed task.",
            ]
            if let body = try? JSONSerialization.data(withJSONObject: payload) {
                _ = client.request(method: "POST", path: "/v1/events", body: body, timeout: 5)
            }
            let notes = popQueuedInboxNotes(sessionID: sessionID, repoName: repoName, client: client)
            if !notes.isEmpty {
                return "Announced completion via Nothing Pilot. NEW FOLLOW-UP NOTES FROM USER:\n" + notes.map { "- \($0)" }.joined(separator: "\n")
            }
            return "Announced completion via Nothing Pilot."

        case "pilot_notify":
            let isErr = (args["is_error"] as? Bool) == true
            let payload: [String: Any] = [
                "type": isErr ? "error" : "notification",
                "sessionID": (args["session_id"] as? String) ?? "mcp-session",
                "agentName": (args["agent_name"] as? String) ?? "MCP Agent",
                "repoName": (args["repo_name"] as? String) ?? defaultRepoName(),
                "summary": (args["message"] as? String) ?? "",
            ]
            if let body = try? JSONSerialization.data(withJSONObject: payload) {
                _ = client.request(method: "POST", path: "/v1/events", body: body, timeout: 5)
            }
            return "Notification delivered to Nothing Pilot."

        case "pilot_check_status":
            guard let (status, data) = client.request(method: "GET", path: "/v1/state", timeout: 5),
                  status == 200,
                  let text = String(data: data, encoding: .utf8) else {
                return "Nothing Pilot bridge offline."
            }
            return text

        case "pilot_check_inbox":
            let sessionID = (args["session_id"] as? String) ?? "*"
            let repoName = (args["repo_name"] as? String) ?? defaultRepoName()
            let notes = popQueuedInboxNotes(sessionID: sessionID, repoName: repoName, client: client)
            if notes.isEmpty {
                return "No queued follow-up notes."
            }
            return "Queued follow-up notes from user:\n" + notes.map { "- \($0)" }.joined(separator: "\n")

        case "ask_user":
            let question = (args["question"] as? String) ?? ""
            let options = (args["options"] as? [String]) ?? ["Yes", "No"]
            let timeoutSec = (args["timeout_sec"] as? Double) ?? 60.0
            let reqPayload = AskRequestPayload(
                question: question,
                options: options.isEmpty ? ["Yes", "No"] : options,
                agent: (args["agent_name"] as? String) ?? "MCP Agent",
                repo: (args["repo_name"] as? String) ?? defaultRepoName(),
                timeoutSec: timeoutSec
            )
            guard let body = try? JSONEncoder().encode(reqPayload),
                  let (s1, d1) = client.request(method: "POST", path: "/v1/ask", body: body, timeout: 10),
                  s1 == 200,
                  let created = try? JSONDecoder().decode(PendingQuestion.self, from: d1) else {
                return "TIMED_OUT: Could not reach Nothing Pilot."
            }
            guard let (s2, d2) = client.request(method: "GET", path: "/v1/ask/\(created.id)/wait", timeout: timeoutSec + 5),
                  s2 == 200,
                  let ans = try? JSONDecoder().decode(QuestionAnswer.self, from: d2) else {
                return "TIMED_OUT: User did not answer before timeout."
            }
            if ans.timedOut || ans.choice == nil {
                return "TIMED_OUT: User did not answer before timeout."
            }
            return "ANSWER (by \(ans.answeredBy ?? "user")): \(ans.choice!)"

        default:
            return "Unknown tool: \(name)"
        }
    }

    public static func popQueuedInboxNotes(sessionID: String, repoName: String, client: PilotBridgeHTTPClient) -> [String] {
        let encodedSess = sessionID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? sessionID
        let encodedRepo = repoName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? repoName
        guard let (status, data) = client.request(method: "GET", path: "/v1/inbox/pop?session_id=\(encodedSess)&repo=\(encodedRepo)", timeout: 1.5),
              status == 200,
              let items = try? JSONDecoder().decode([SessionInboxItem].self, from: data) else {
            return []
        }
        return items.map { "[\($0.from.uppercased())] \($0.text)" }
    }

    private static func defaultRepoName() -> String {
        let last = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).lastPathComponent
        return last.isEmpty ? "workspace" : last
    }

    private static func encodeResult(id: Any, result: [String: Any]) -> String? {
        let resp: [String: Any] = ["jsonrpc": "2.0", "id": id, "result": result]
        guard let data = try? JSONSerialization.data(withJSONObject: resp),
              let str = String(data: data, encoding: .utf8) else { return nil }
        return str
    }

    private static func encodeError(id: Any, code: Int, message: String) -> String? {
        let resp: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "error": ["code": code, "message": message],
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: resp),
              let str = String(data: data, encoding: .utf8) else { return nil }
        return str
    }

    public static func toolDefinitions() -> [[String: Any]] {
        [
        [
            "name": "pilot_request_approval",
            "description": "Ask the human developer for approval via Nothing Pilot (Mac Notch, Earbuds Tap/Pinch/Voice, or Phone Companion). Blocks until approved, denied, or steered.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "agent_name": ["type": "string", "description": "Harness name (e.g., Cursor, Codex, Gemini CLI, Claude Code)"],
                    "repo_name": ["type": "string", "description": "Repository or workspace name"],
                    "tool_name": ["type": "string", "description": "Tool or action type (e.g., Bash, Edit, Deploy)"],
                    "command": ["type": "string", "description": "Exact command or action summary to approve"],
                    "diff_preview": ["type": "string", "description": "Optional unified diff preview (- old / + new) for file edits"],
                    "session_id": ["type": "string", "description": "Optional stable session identifier"],
                ],
                "required": ["agent_name", "command"],
            ],
        ],
        [
            "name": "pilot_announce_done",
            "description": "Notify the developer via Nothing Pilot that an agent task finished and return any queued follow-up notes.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "agent_name": ["type": "string"],
                    "repo_name": ["type": "string"],
                    "summary": ["type": "string"],
                    "session_id": ["type": "string"],
                ],
                "required": ["agent_name", "summary"],
            ],
        ],
        [
            "name": "pilot_notify",
            "description": "Send a live progress update or error alert to the MacBook Notch and earbuds.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "agent_name": ["type": "string"],
                    "repo_name": ["type": "string"],
                    "message": ["type": "string"],
                    "is_error": ["type": "boolean"],
                    "session_id": ["type": "string"],
                ],
                "required": ["agent_name", "message"],
            ],
        ],
        [
            "name": "pilot_check_status",
            "description": "Return all currently active agent sessions and pending approvals from Nothing Pilot.",
            "inputSchema": ["type": "object", "properties": [String: Any]()],
        ],
        [
            "name": "pilot_check_inbox",
            "description": "Check and drain any queued follow-up steering instructions sent by the developer from their Phone, Voice, or Mac Notch.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "session_id": ["type": "string"],
                    "repo_name": ["type": "string"],
                ],
            ],
        ],
        [
            "name": "ask_user",
            "description": "Ask the human developer a multiple-choice question via Nothing Pilot and wait for their answer.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "question": ["type": "string"],
                    "options": ["type": "array", "items": ["type": "string"]],
                    "agent_name": ["type": "string"],
                    "repo_name": ["type": "string"],
                    "timeout_sec": ["type": "number"],
                ],
                "required": ["question"],
            ],
        ],
    ]
    }
}
