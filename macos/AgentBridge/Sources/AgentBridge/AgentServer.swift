import Foundation
import Network

public struct ApprovalRequestPayload: Codable, Sendable {
    public let sessionID: String
    public let agentName: String
    public let repoName: String
    public let toolName: String
    public let command: String
}

public struct EventRequestPayload: Codable, Sendable {
    public let type: String // "started" | "completed" | "error" | "notification"
    public let sessionID: String
    public let agentName: String
    public let repoName: String
    public let summary: String
}

public struct RemoteDecisionPayload: Codable, Sendable {
    public let resolution: ApprovalResolution
    public let steerMessage: String?
    public let decidedBy: String?
}

public enum GuardMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Normal mode: holds Safe/Standard/Elevated/Critical approvals according to risk rules.
    case guardAll = "GUARD ALL"
    /// YOLO / Autonomous Guard: auto-passes Safe & Standard so --dangerously-skip-permissions flows fast,
    /// but acts as a circuit-breaker on Critical/Elevated commands!
    case criticalOnly = "YOLO GUARD"
    /// Pure Monitor: never blocks any command; only announces completions, errors & live activity.
    case monitorOnly = "MONITOR"

    public var id: String { rawValue }
}

/// Zero-dependency local HTTP + JSON bridge for AI coding agents (Claude Code, Codex, MCP, CLI)
/// and local Wi-Fi Mobile Companion sync.
public final class AgentBridgeServer: @unchecked Sendable {
    public let port: UInt16
    public var onEvent: (@Sendable (AgentBridgeEvent) -> Void)?
    public var mobileAssetsDirectory: URL?
    private var approveGesturePhrase: String = "Double-tap"
    private var guardMode: GuardMode = .guardAll

    public func setApproveGesturePhrase(_ phrase: String) {
        queue.async {
            self.approveGesturePhrase = phrase
        }
    }

    public func setGuardMode(_ mode: GuardMode) {
        queue.async {
            self.guardMode = mode
        }
    }

    private let queue = DispatchQueue(label: "com.nothingpilot.agentbridge.server")
    private var listener: NWListener?
    private var sessions: [String: AgentSession] = [:]
    private var pendingApprovals: [PendingApproval] = []
    private var waitingConnections: [String: NWConnection] = [:]
    /// Per-repo "Always Allow" safe command prefixes (Aria-style 1-click whitelist).
    private var alwaysAllowedByRepo: [String: Set<String>] = [:]
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder = JSONDecoder()

    public init(port: UInt16 = 47321, mobileAssetsDirectory: URL? = nil) {
        self.port = port
        self.mobileAssetsDirectory = mobileAssetsDirectory
    }

    public func start() throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw NSError(domain: "AgentBridgeServer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid port"])
        }
        let listener = try NWListener(using: params, on: nwPort)
        listener.newConnectionHandler = { [weak self] connection in
            self?.handleConnection(connection)
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    public func stop() {
        queue.async {
            self.listener?.cancel()
            self.listener = nil
            for (_, conn) in self.waitingConnections {
                conn.cancel()
            }
            self.waitingConnections.removeAll()
        }
    }

    public func currentSnapshot() -> AgentBridgeSnapshot {
        queue.sync {
            AgentBridgeSnapshot(
                sessions: Array(sessions.values).sorted { $0.updatedAt > $1.updatedAt },
                pendingApprovals: pendingApprovals
            )
        }
    }

    /// Programmatically enqueue a simulated or local approval (great for UI/earbud testing).
    @discardableResult
    public func enqueueApproval(
        sessionID: String = "sim-claude-1",
        agentName: String = "Claude Code",
        repoName: String = "nothing-pilot",
        toolName: String = "Bash",
        command: String = "swift test"
    ) -> PendingApproval {
        queue.sync {
            let assessment = RiskClassifier.classify(toolName: toolName, command: command)
            let summary = CommandHumanizer.humanize(
                agentName: agentName,
                repoName: repoName,
                toolName: toolName,
                command: command,
                risk: assessment.tier,
                approveGesturePhrase: self.approveGesturePhrase
            )
            let approval = PendingApproval(
                sessionID: sessionID,
                agentName: agentName,
                repoName: repoName,
                toolName: toolName,
                rawCommand: command,
                humanizedSummary: summary,
                riskTier: assessment.tier,
                riskReason: assessment.reason
            )
            upsertSession(id: sessionID, agentName: agentName, repoName: repoName, status: .waitingApproval, summary: summary)
            pendingApprovals.append(approval)
            emitSnapshot()
            onEvent?(.approvalRequested(approval))
            return approval
        }
    }

    /// Resolves a pending approval from Mac Notch, Earbud Pinch, Voice, or Phone Companion.
    public func resolveApproval(
        id: String,
        resolution: ApprovalResolution,
        steerMessage: String? = nil,
        decidedBy: String = "mac"
    ) {
        queue.async {
            guard let idx = self.pendingApprovals.firstIndex(where: { $0.id == id }) else { return }
            let item = self.pendingApprovals.remove(at: idx)
            let decision = ApprovalDecision(
                approvalID: id,
                resolution: resolution,
                steerMessage: steerMessage,
                decidedBy: decidedBy
            )

            if var session = self.sessions[item.sessionID] {
                session.status = .running
                session.approvalCount += 1
                session.updatedAt = Date()
                session.lastSummary = resolution == .allow ? "Approved: \(item.rawCommand)" : "Denied: \(item.rawCommand)"
                self.sessions[item.sessionID] = session
            }

            if let conn = self.waitingConnections.removeValue(forKey: id) {
                self.sendJSON(decision, status: "200 OK", on: conn)
            }

            self.emitSnapshot()
            self.onEvent?(.approvalResolved(decision))
        }
    }

    /// Approves a Safe/Standard request AND adds its command prefix to the per-repo Always-Allow list.
    public func alwaysAllow(id: String, decidedBy: String = "mac") {
        queue.async {
            guard let item = self.pendingApprovals.first(where: { $0.id == id }) else { return }
            guard item.riskTier == .safe || item.riskTier == .standard else { return }
            let prefix = item.rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty {
                var set = self.alwaysAllowedByRepo[item.repoName] ?? []
                set.insert(prefix)
                self.alwaysAllowedByRepo[item.repoName] = set
            }
        }
        resolveApproval(id: id, resolution: .allow, decidedBy: "\(decidedBy)-always")
    }

    /// Approves all currently queued Tier-1 SAFE requests (used by Voice Steering "Approve all safe").
    public func approveAllSafe(decidedBy: String = "voice") -> Int {
        let safeIDs: [String] = queue.sync {
            pendingApprovals.filter { $0.riskTier == .safe }.map(\.id)
        }
        for id in safeIDs {
            resolveApproval(id: id, resolution: .allow, decidedBy: decidedBy)
        }
        return safeIDs.count
    }

    // MARK: - HTTP Connection Handling

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveHTTPRequest(on: connection, accumulated: Data())
    }

    private func receiveHTTPRequest(on connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if error != nil {
                connection.cancel()
                return
            }
            var buffer = accumulated
            if let data { buffer.append(data) }

            if let headerRange = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = buffer[..<headerRange.lowerBound]
                let headerText = String(decoding: headerData, as: UTF8.self)
                let contentLength = self.parseContentLength(headerText)
                let bodyStart = headerRange.upperBound
                if buffer.count - bodyStart >= contentLength {
                    let bodyData = Data(buffer[bodyStart..<(bodyStart + contentLength)])
                    self.routeRequest(headerText: headerText, body: bodyData, connection: connection)
                    return
                }
            }

            if isComplete {
                connection.cancel()
            } else {
                self.receiveHTTPRequest(on: connection, accumulated: buffer)
            }
        }
    }

    private func parseContentLength(_ headerText: String) -> Int {
        for line in headerText.split(separator: "\r\n") {
            let lower = line.lowercased()
            if lower.hasPrefix("content-length:") {
                let value = lower.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                return Int(value) ?? 0
            }
        }
        return 0
    }

    private func routeRequest(headerText: String, body: Data, connection: NWConnection) {
        guard let requestLine = headerText.split(separator: "\r\n").first else {
            sendText("Bad Request", status: "400 Bad Request", on: connection)
            return
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            sendText("Bad Request", status: "400 Bad Request", on: connection)
            return
        }
        let method = String(parts[0])
        let rawPath = String(parts[1]).split(separator: "?").first.map(String.init) ?? "/"

        if method == "OPTIONS" {
            sendEmptyCORS(on: connection)
            return
        }

        if method == "GET" && rawPath == "/v1/state" {
            let snapshot = AgentBridgeSnapshot(
                sessions: Array(sessions.values).sorted { $0.updatedAt > $1.updatedAt },
                pendingApprovals: pendingApprovals
            )
            sendJSON(snapshot, status: "200 OK", on: connection)
            return
        }

        if method == "POST" && rawPath == "/v1/approvals" {
            guard let req = try? decoder.decode(ApprovalRequestPayload.self, from: body) else {
                sendText("Invalid approval payload", status: "400 Bad Request", on: connection)
                return
            }
            let assessment = RiskClassifier.classify(toolName: req.toolName, command: req.command)
            // YOLO / Autonomous Guard or Pure Monitor mode: auto-pass non-blocking tiers without stalling the agent!
            let autoPassByMode: Bool = {
                switch self.guardMode {
                case .guardAll: return false
                case .criticalOnly: return assessment.tier == .safe || assessment.tier == .standard
                case .monitorOnly: return true
                }
            }()

            // Auto-approve if previously whitelisted via Always Allow OR auto-passed by YOLO/Monitor mode
            if autoPassByMode || ((assessment.tier == .safe || assessment.tier == .standard)
                && (alwaysAllowedByRepo[req.repoName]?.contains(req.command.trimmingCharacters(in: .whitespacesAndNewlines)) == true)) {
                let reasonTag = autoPassByMode ? self.guardMode.rawValue.lowercased() : "always-allow"
                let autoDecision = ApprovalDecision(
                    approvalID: UUID().uuidString,
                    resolution: .allow,
                    steerMessage: nil,
                    decidedBy: reasonTag
                )
                upsertSession(id: req.sessionID, agentName: req.agentName, repoName: req.repoName, status: .running, summary: "Auto: \(req.command)")
                emitSnapshot()
                sendJSON(autoDecision, status: "200 OK", on: connection)
                return
            }
            let summary = CommandHumanizer.humanize(
                agentName: req.agentName,
                repoName: req.repoName,
                toolName: req.toolName,
                command: req.command,
                risk: assessment.tier,
                approveGesturePhrase: self.approveGesturePhrase
            )
            let approval = PendingApproval(
                sessionID: req.sessionID,
                agentName: req.agentName,
                repoName: req.repoName,
                toolName: req.toolName,
                rawCommand: req.command,
                humanizedSummary: summary,
                riskTier: assessment.tier,
                riskReason: assessment.reason
            )
            upsertSession(id: req.sessionID, agentName: req.agentName, repoName: req.repoName, status: .waitingApproval, summary: summary)
            pendingApprovals.append(approval)
            waitingConnections[approval.id] = connection
            emitSnapshot()
            onEvent?(.approvalRequested(approval))
            return
        }

        if method == "POST" && rawPath.hasPrefix("/v1/approvals/") && rawPath.hasSuffix("/decide") {
            let trimmed = rawPath
                .replacingOccurrences(of: "/v1/approvals/", with: "")
                .replacingOccurrences(of: "/decide", with: "")
            guard let payload = try? decoder.decode(RemoteDecisionPayload.self, from: body) else {
                sendText("Invalid decision payload", status: "400 Bad Request", on: connection)
                return
            }
            resolveApproval(
                id: trimmed,
                resolution: payload.resolution,
                steerMessage: payload.steerMessage,
                decidedBy: payload.decidedBy ?? "remote"
            )
            sendJSON(["ok": true], status: "200 OK", on: connection)
            return
        }

        if method == "POST" && rawPath == "/v1/events" {
            guard let req = try? decoder.decode(EventRequestPayload.self, from: body) else {
                sendText("Invalid event payload", status: "400 Bad Request", on: connection)
                return
            }
            switch req.type.lowercased() {
            case "completed", "done", "stop":
                upsertSession(id: req.sessionID, agentName: req.agentName, repoName: req.repoName, status: .completed, summary: req.summary, incrementCompleted: true)
                onEvent?(.agentCompleted(agentName: req.agentName, repoName: req.repoName, summary: req.summary))
            case "error", "failed":
                upsertSession(id: req.sessionID, agentName: req.agentName, repoName: req.repoName, status: .errored, summary: req.summary)
                onEvent?(.agentErrored(agentName: req.agentName, repoName: req.repoName, summary: req.summary))
            default:
                upsertSession(id: req.sessionID, agentName: req.agentName, repoName: req.repoName, status: .running, summary: req.summary)
            }
            emitSnapshot()
            sendJSON(["ok": true], status: "200 OK", on: connection)
            return
        }

        // Serve Mobile PWA Companion assets directly over LAN (/mobile)
        if method == "GET" && (rawPath == "/mobile" || rawPath.hasPrefix("/mobile/")) {
            serveMobileAsset(path: rawPath, connection: connection)
            return
        }

        sendText("Not Found", status: "404 Not Found", on: connection)
    }

    private func serveMobileAsset(path: String, connection: NWConnection) {
        guard let base = mobileAssetsDirectory else {
            sendText("Mobile companion assets not configured", status: "404 Not Found", on: connection)
            return
        }
        let relative = path == "/mobile" || path == "/mobile/"
            ? "index.html"
            : String(path.dropFirst("/mobile/".count))
        let safeRelative = relative.replacingOccurrences(of: "..", with: "")
        let fileURL = base.appendingPathComponent(safeRelative)
        guard let data = try? Data(contentsOf: fileURL) else {
            sendText("Not Found", status: "404 Not Found", on: connection)
            return
        }
        let mime: String
        if safeRelative.hasSuffix(".html") { mime = "text/html; charset=utf-8" }
        else if safeRelative.hasSuffix(".css") { mime = "text/css; charset=utf-8" }
        else if safeRelative.hasSuffix(".js") { mime = "application/javascript; charset=utf-8" }
        else if safeRelative.hasSuffix(".json") { mime = "application/json; charset=utf-8" }
        else { mime = "application/octet-stream" }

        let header = "HTTP/1.1 200 OK\r\nContent-Type: \(mime)\r\nContent-Length: \(data.count)\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(data)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func upsertSession(
        id: String,
        agentName: String,
        repoName: String,
        status: AgentSessionStatus,
        summary: String,
        incrementCompleted: Bool = false
    ) {
        var session = sessions[id] ?? AgentSession(id: id, agentName: agentName, repoName: repoName)
        session.agentName = agentName
        session.repoName = repoName
        session.status = status
        session.lastSummary = summary
        session.updatedAt = Date()
        if incrementCompleted { session.completedCount += 1 }
        sessions[id] = session
    }

    private func emitSnapshot() {
        let snapshot = AgentBridgeSnapshot(
            sessions: Array(sessions.values).sorted { $0.updatedAt > $1.updatedAt },
            pendingApprovals: pendingApprovals
        )
        onEvent?(.snapshotUpdated(snapshot))
    }

    private func sendJSON<T: Encodable>(_ value: T, status: String, on connection: NWConnection) {
        let body = (try? encoder.encode(value)) ?? Data("{}".utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func sendText(_ text: String, status: String, on connection: NWConnection) {
        let body = Data(text.utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: text/plain\r\nContent-Length: \(body.count)\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func sendEmptyCORS(on connection: NWConnection) {
        let header = "HTTP/1.1 204 No Content\r\nAccess-Control-Allow-Origin: *\r\nAccess-Control-Allow-Methods: GET, POST, OPTIONS\r\nAccess-Control-Allow-Headers: Content-Type\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(header.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }
}
