import Foundation
import Network

public struct ApprovalRequestPayload: Codable, Sendable {
    public let sessionID: String
    public let agentName: String
    public let repoName: String
    public let repoPath: String?
    public let toolName: String
    public let command: String

    public init(sessionID: String, agentName: String, repoName: String, repoPath: String? = nil, toolName: String, command: String) {
        self.sessionID = sessionID
        self.agentName = agentName
        self.repoName = repoName
        self.repoPath = repoPath
        self.toolName = toolName
        self.command = command
    }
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

public struct AskRequestPayload: Codable, Sendable {
    public let question: String
    public let options: [String]
    public let agent: String?
    public let repo: String?
    public let timeoutSec: Double?

    public init(question: String, options: [String], agent: String? = nil, repo: String? = nil, timeoutSec: Double? = nil) {
        self.question = question
        self.options = options
        self.agent = agent
        self.repo = repo
        self.timeoutSec = timeoutSec
    }
}

public struct AskAnswerPayload: Codable, Sendable {
    public let choice: String
    public let by: String?
}

public struct NotifyRequestPayload: Codable, Sendable {
    public let text: String
    public let level: String?
}

public struct MuteRequestPayload: Codable, Sendable {
    public let muted: Bool
}

public struct SnoozeRequestPayload: Codable, Sendable {
    public let minutes: Int
}

public struct BudsNoiseRequestPayload: Codable, Sendable {
    public let mode: String
}

public struct BudsRingRequestPayload: Codable, Sendable {
    public let side: String
    public let on: Bool?

    public init(side: String, on: Bool? = nil) {
        self.side = side
        self.on = on
    }
}

public struct BudsCaptureRequestPayload: Codable, Sendable {
    public let enabled: Bool
}

public struct PhoneMediaPayload: Codable, Equatable, Sendable {
    public let isPlaying: Bool
    public let title: String
    public let artist: String
    public let app: String

    public init(isPlaying: Bool, title: String = "", artist: String = "", app: String = "Phone") {
        self.isPlaying = isPlaying
        self.title = title
        self.artist = artist
        self.app = app
    }
}

public struct HandoffPayload: Codable, Equatable, Sendable {
    public let id: String
    public let text: String
    public let from: String
    public let createdAt: TimeInterval

    public init(id: String = UUID().uuidString, text: String, from: String, createdAt: TimeInterval = Date().timeIntervalSince1970) {
        self.id = id
        self.text = String(text.prefix(8192))
        self.from = from
        self.createdAt = createdAt
    }
}

private struct BudsCaptureResponse: Encodable {
    let ok: Bool
    let path: String
}

private struct SnoozeResponse: Encodable {
    let ok: Bool
    let minutes: Int
}

private struct ApproveSafeResponse: Encodable {
    let ok: Bool
    let approved: Int
}

public enum GuardMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Holds approvals for explicit human decision.
    case guardAll = "GUARD ALL"
    /// Passes Safe & Standard through (`passthrough`, never synthetic `allow`), gates Elevated/Critical.
    case criticalOnly = "YOLO GUARD"
    /// Passes everything through (`passthrough`); never blocks or auto-approves on behalf of the user.
    case monitorOnly = "MONITOR"

    public var id: String { rawValue }
}

/// Authenticated local HTTP + JSON bridge for AI coding agents & Phone Companion.
/// Security guarantees:
/// - No wildcard `Access-Control-Allow-Origin: *` header (prevents browser CSRF/exfiltration).
/// - Agent endpoints (`/v1/approvals`, `/v1/events`) require loopback origin + per-install `agentToken` (`0600`).
/// - Phone endpoints (`/v1/state`, `/v1/approvals/:id/decide`) require the persistent `pairingKey` (or `agentToken` on loopback).
/// - Disconnected waiting hooks automatically expire their pending approval so the Notch never gets stuck.
public final class AgentBridgeServer: @unchecked Sendable {
    public let port: UInt16
    public let agentToken: String
    public private(set) var pairingKey: String
    public var onEvent: (@Sendable (AgentBridgeEvent) -> Void)?
    public var mobileAssetsDirectory: URL?
    public var statusProvider: (@Sendable () -> PilotStatusPayload)?
    public var budsStateProvider: (@Sendable () -> BudsBridgeState)?
    public var budsNoiseHandler: (@Sendable (String) -> Bool)?
    public var budsRingHandler: (@Sendable (String, Bool) -> Bool)?
    public var budsCaptureHandler: (@Sendable (Bool) -> String?)?
    public var budsEQProvider: (@Sendable () -> [String: Int])?
    public var budsEQHandler: (@Sendable (Int, Int, Int) -> Bool)?
    public var budsGesturesProvider: (@Sendable () -> [[String: String]])?
    public var muteHandler: (@Sendable (Bool) -> Void)?
    public var snoozeHandler: (@Sendable (Int) -> Void)?
    public var phoneMediaHandler: (@Sendable (PhoneMediaPayload) -> Void)?
    public var handoffReceivedHandler: (@Sendable (HandoffPayload) -> Void)?
    private var latestMacToPhoneHandoff: HandoffPayload? = nil
    public var snoozeMinutesProvider: (@Sendable () -> Int)?

    private let queue = DispatchQueue(label: "com.nothingpilot.agentbridge.server")
    private var listener: NWListener?
    private var sessions: [String: AgentSession] = [:]
    private var pendingApprovals: [PendingApproval] = []
    private var pendingQuestions: [PendingQuestion] = []
    private var resolvedQuestions: [String: QuestionAnswer] = [:]
    private var questionWaiters: [String: [NWConnection]] = [:]
    private var waitingConnections: [String: NWConnection] = [:]
    private var stateWaiters: [(id: UUID, ip: String, encrypted: Bool, connection: NWConnection, timer: DispatchWorkItem)] = []
    private var revision: UInt64 = 1
    public var waitTimeoutSeconds: TimeInterval = 25.0
    public let maxWaitersPerIP: Int = 2
    public let maxTotalWaiters: Int = 16
    private var alwaysAllowedByRepo: [String: Set<String>] = [:]
    private var approveGesturePhrase: String = "Double-tap"
    private var guardMode: GuardMode = .monitorOnly
    private var currentPresence: PresenceState = .atDesk
    private var nextApprovalNumber: Int = 1
    private var lastPairedDevice: PairedDeviceInfo? = nil
    private var seenPhoneKeys: Set<String> = []
    private let rateLimiter = AuthRateLimiter(maxFailures: 10, windowSeconds: 60)
    private var hmacValidator = HMACAuthValidator(maxSkewSeconds: 30)

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder = JSONDecoder()

    public init(
        port: UInt16 = 47321,
        agentToken: String = PilotSecretStore.loadOrCreateAgentToken(),
        pairingKey: String = PilotSecretStore.loadOrCreatePairing().symmetricKeyBase64,
        mobileAssetsDirectory: URL? = nil
    ) {
        self.port = port
        self.agentToken = agentToken
        self.pairingKey = pairingKey
        self.mobileAssetsDirectory = mobileAssetsDirectory
        self.alwaysAllowedByRepo = Self.loadPersistedWhitelist()
    }

    public func setApproveGesturePhrase(_ phrase: String) {
        queue.async { self.approveGesturePhrase = phrase }
    }

    public func updatePairingKey(_ newKey: String) {
        queue.async {
            self.pairingKey = newKey
            self.seenPhoneKeys.removeAll()
            self.lastPairedDevice = nil
            self.hmacValidator = HMACAuthValidator(maxSkewSeconds: 30)
            self.emitSnapshot()
        }
    }

    /// Synchronous snapshot accessor for tests and UI inspection.
    public var currentLastPairedDevice: PairedDeviceInfo? {
        queue.sync { lastPairedDevice }
    }

    /// Evaluates a phone request's auth + rate-limit status (`200`, `401`, or `429`).
    /// Valid HMAC signatures ALWAYS pass even if the IP was previously rate-limited, and reset that IP's failure count.
    public func evaluatePhoneAuthStatus(
        method: String,
        path: String,
        headers: [String: String],
        body: Data = Data(),
        remoteIP: String = "192.168.1.50"
    ) -> Int {
        queue.sync {
            if verifyAndRecordPhoneHMACLocked(
                method: method,
                path: path,
                headers: headers,
                body: body,
                remoteIP: remoteIP
            ) {
                return 200
            }
            return rateLimiter.recordFailure(ip: remoteIP) ? 429 : 401
        }
    }

    /// Verifies an HMAC-signed phone request and records `lastPairedDevice` + emits `.phoneConnected`
    /// on the first valid signed request from an unseen device. Exposed for direct unit testing.
    @discardableResult
    public func processAuthenticatedPhoneRequest(
        method: String,
        path: String,
        headers: [String: String],
        body: Data = Data(),
        remoteIP: String = "192.168.1.50"
    ) -> Bool {
        evaluatePhoneAuthStatus(
            method: method,
            path: path,
            headers: headers,
            body: body,
            remoteIP: remoteIP
        ) == 200
    }

    public func setGuardMode(_ mode: GuardMode) {
        queue.async { self.guardMode = mode }
    }

    public func setPresence(_ presence: PresenceState) {
        queue.async {
            self.currentPresence = presence
            self.emitSnapshot()
        }
    }

    public func publishMacHandoff(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        queue.async {
            self.latestMacToPhoneHandoff = HandoffPayload(text: trimmed, from: "mac")
            self.emitSnapshot()
        }
    }

    public func start() throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw NSError(domain: "AgentBridgeServer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid port"])
        }
        let listener = try NWListener(using: params, on: nwPort)
        // Advertise Bonjour (_nothingpilot._tcp.) so paired phones auto-rediscover this Mac
        // after switching Wi-Fi networks or connecting to a phone Personal Hotspot.
        let bonjourName = Host.current().localizedName ?? "NothingPilot"
        listener.service = NWListener.Service(name: bonjourName, type: "_nothingpilot._tcp")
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
                pendingApprovals: pendingApprovals,
                pendingQuestions: pendingQuestions,
                presence: currentPresence,
                lastPairedDevice: lastPairedDevice,
                revision: revision
            )
        }
    }

    public static func isRiskyQuestion(_ question: String) -> Bool {
        RiskClassifier.classify(toolName: "Bash", command: question).tier == .critical
    }

    @discardableResult
    public func createQuestion(
        question: String,
        options: [String],
        agentName: String = "CLI",
        repoName: String = "workspace",
        timeoutSec: Double = 60
    ) -> PendingQuestion {
        queue.sync {
            let clamped = max(2, min(timeoutSec, 300))
            let now = Date()
            let item = PendingQuestion(
                question: question,
                options: options.isEmpty ? ["Yes", "No"] : options,
                agentName: agentName,
                repoName: repoName,
                createdAt: now,
                expiresAt: now.addingTimeInterval(clamped),
                isRisky: Self.isRiskyQuestion(question)
            )
            pendingQuestions.append(item)
            emitSnapshot()
            onEvent?(.questionAsked(item))

            let qID = item.id
            queue.asyncAfter(deadline: .now() + clamped) { [weak self] in
                self?.expireQuestionLocked(id: qID)
            }
            return item
        }
    }

    @discardableResult
    public func answerQuestion(id: String, choice: String, by: String = "mac") -> QuestionAnswer? {
        queue.sync {
            guard let idx = pendingQuestions.firstIndex(where: { $0.id == id }) else {
                return resolvedQuestions[id]
            }
            let item = pendingQuestions.remove(at: idx)
            // Block earbud/voice answers on risky questions
            if item.isRisky && (by == "earbuds" || by == "voice") {
                pendingQuestions.insert(item, at: idx)
                return nil
            }
            let answer = QuestionAnswer(id: id, choice: choice, timedOut: false, answeredBy: by)
            resolvedQuestions[id] = answer
            if let waiters = questionWaiters.removeValue(forKey: id) {
                for conn in waiters {
                    sendJSON(answer, status: "200 OK", on: conn)
                }
            }
            emitSnapshot()
            onEvent?(.questionAnswered(answer))
            return answer
        }
    }

    private func expireQuestionLocked(id: String) {
        guard let idx = pendingQuestions.firstIndex(where: { $0.id == id }) else { return }
        pendingQuestions.remove(at: idx)
        let answer = QuestionAnswer(id: id, choice: nil, timedOut: true, answeredBy: nil)
        resolvedQuestions[id] = answer
        if let waiters = questionWaiters.removeValue(forKey: id) {
            for conn in waiters {
                sendJSON(answer, status: "200 OK", on: conn)
            }
        }
        emitSnapshot()
    }

    @discardableResult
    public func enqueueApproval(
        sessionID: String = "sim-claude-1",
        agentName: String = "Claude Code",
        repoName: String = "nothing-pilot",
        toolName: String = "Bash",
        command: String = "swift test"
    ) -> PendingApproval {
        queue.sync {
            let number = nextApprovalNumber
            nextApprovalNumber += 1
            let assessment = RiskClassifier.classify(toolName: toolName, command: command)
            let summary = CommandHumanizer.humanize(
                agentName: agentName,
                repoName: repoName,
                toolName: toolName,
                command: command,
                risk: assessment.tier,
                approveGesturePhrase: self.approveGesturePhrase,
                approvalNumber: number
            )
            let approval = PendingApproval(
                shortNumber: number,
                sessionID: sessionID,
                agentName: agentName,
                repoName: repoName,
                repoPath: repoName,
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

    public func resolveApproval(
        id: String,
        resolution: ApprovalResolution,
        steerMessage: String? = nil,
        decidedBy: String = "mac"
    ) {
        queue.async {
            guard let idx = self.pendingApprovals.firstIndex(where: { $0.id == id }) else { return }
            let item = self.pendingApprovals.remove(at: idx)
            // Steering notes MUST be sent as `deny` so Claude Code actually reads & acts on `permissionDecisionReason`!
            let effectiveResolution: ApprovalResolution = {
                if let steer = steerMessage, !steer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return .deny
                }
                return resolution
            }()

            let decision = ApprovalDecision(
                approvalID: id,
                resolution: effectiveResolution,
                steerMessage: steerMessage,
                decidedBy: decidedBy
            )

            if var session = self.sessions[item.sessionID] {
                session.status = .running
                session.approvalCount += 1
                session.updatedAt = Date()
                session.lastSummary = effectiveResolution == .allow ? "Approved: \(item.rawCommand)" : "Steered/Denied: \(item.rawCommand)"
                self.sessions[item.sessionID] = session
            }

            if let conn = self.waitingConnections.removeValue(forKey: id) {
                self.sendJSON(decision, status: "200 OK", on: conn)
            }

            self.emitSnapshot()
            self.onEvent?(.approvalResolved(decision))
        }
    }

    public func alwaysAllow(id: String, decidedBy: String = "mac") {
        queue.async {
            guard let item = self.pendingApprovals.first(where: { $0.id == id }) else { return }
            guard item.riskTier == .safe || item.riskTier == .standard else { return }
            let prefix = item.rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty {
                let repoKey = item.repoPath.isEmpty ? item.repoName : item.repoPath
                var set = self.alwaysAllowedByRepo[repoKey] ?? []
                set.insert(prefix)
                self.alwaysAllowedByRepo[repoKey] = set
                Self.savePersistedWhitelist(self.alwaysAllowedByRepo)
            }
        }
        resolveApproval(id: id, resolution: .allow, decidedBy: "\(decidedBy)-always")
    }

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
                let headerLength = headerRange.lowerBound
                if headerLength > BridgeSecurity.maxHeaderBytes {
                    self.sendText("Headers Too Large", status: "413 Payload Too Large", on: connection)
                    return
                }
                let headerData = buffer[..<headerRange.lowerBound]
                let headerText = String(decoding: headerData, as: UTF8.self)
                let contentLength = self.parseContentLength(headerText)
                if contentLength > BridgeSecurity.maxBodyBytes {
                    self.sendText("Payload Too Large", status: "413 Payload Too Large", on: connection)
                    return
                }
                let bodyStart = headerRange.upperBound
                if buffer.count - bodyStart > BridgeSecurity.maxBodyBytes {
                    self.sendText("Payload Too Large", status: "413 Payload Too Large", on: connection)
                    return
                }
                if buffer.count - bodyStart >= contentLength {
                    let bodyData = Data(buffer[bodyStart..<(bodyStart + contentLength)])
                    self.routeRequest(headerText: headerText, body: bodyData, connection: connection)
                    return
                }
            } else if buffer.count > BridgeSecurity.maxHeaderBytes {
                self.sendText("Headers Too Large", status: "413 Payload Too Large", on: connection)
                return
            }

            if isComplete {
                connection.cancel()
            } else {
                self.receiveHTTPRequest(on: connection, accumulated: buffer)
            }
        }
    }

    private func parseHeaders(_ headerText: String) -> [String: String] {
        var map: [String: String] = [:]
        for line in headerText.split(separator: "\r\n").dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                map[k] = v
            }
        }
        return map
    }

    private func parseContentLength(_ headerText: String) -> Int {
        Int(parseHeaders(headerText)["content-length"] ?? "") ?? 0
    }

    private func remoteIP(_ connection: NWConnection) -> String {
        guard case .hostPort(let host, _) = connection.endpoint else { return "unknown" }
        return "\(host)"
    }

    private func isLoopback(_ connection: NWConnection) -> Bool {
        BridgeSecurity.isLoopbackHost(remoteIP(connection))
    }

    private func extractBearerOrKey(_ headers: [String: String]) -> String? {
        if let auth = headers["authorization"], auth.lowercased().hasPrefix("bearer ") {
            return String(auth.dropFirst(7)).trimmingCharacters(in: .whitespaces)
        }
        if let key = headers["x-pilot-key"] {
            return key.trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    private func isAuthorizedAgent(_ headers: [String: String], connection: NWConnection) -> Bool {
        guard isLoopback(connection), let token = extractBearerOrKey(headers) else { return false }
        return BridgeSecurity.constantTimeEquals(token, agentToken)
    }

    private func verifyAndRecordPhoneHMACLocked(
        method: String,
        path: String,
        headers: [String: String],
        body: Data,
        remoteIP: String
    ) -> Bool {
        guard hmacValidator.verify(
            key: pairingKey,
            method: method,
            path: path,
            timestampHeader: headers["x-pilot-ts"],
            signatureHeader: headers["x-pilot-sig"],
            body: body,
            channelHeader: headers["x-pilot-channel"]
        ) else {
            return false
        }

        let clientHeader = headers["x-pilot-client"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let ua = (headers["user-agent"] ?? "").lowercased()
        let isAndroidApp = clientHeader?.lowercased().hasPrefix("android/") == true
        let family: String
        if isAndroidApp || ua.contains("android") {
            family = "Android"
        } else if ua.contains("iphone") {
            family = "iPhone"
        } else if ua.contains("ipad") {
            family = "iPad"
        } else {
            family = "Phone"
        }

        let info = PairedDeviceInfo(
            family: family,
            clientHeader: clientHeader,
            isAndroidApp: isAndroidApp,
            lastSeenAt: Date()
        )
        let deviceKey = "\(remoteIP)|\(family)|\(isAndroidApp ? "app" : "web")"
        let isNewDevice = !seenPhoneKeys.contains(deviceKey)
        seenPhoneKeys.insert(deviceKey)
        lastPairedDevice = info
        rateLimiter.reset(ip: remoteIP)
        if isNewDevice {
            emitSnapshot()
            onEvent?(.phoneConnected(info))
        }
        return true
    }

    private func isAuthorizedPhoneOrAgent(
        method: String,
        path: String,
        headers: [String: String],
        body: Data,
        connection: NWConnection
    ) -> Bool {
        // 1. Per-request HMAC-SHA256 (`X-Pilot-Sig` + `X-Pilot-Ts`) for Phone Companion over LAN (raw key never sent!)
        if verifyAndRecordPhoneHMACLocked(
            method: method,
            path: path,
            headers: headers,
            body: body,
            remoteIP: remoteIP(connection)
        ) {
            return true
        }
        // 2. Localhost agent token (`Authorization: Bearer <agentToken>`) strictly on loopback
        if isLoopback(connection),
           let token = extractBearerOrKey(headers),
           BridgeSecurity.constantTimeEquals(token, agentToken) {
            return true
        }
        return false
    }

    private func rejectAuth(connection: NWConnection, message: String = "Unauthorized") {
        let ip = remoteIP(connection)
        if rateLimiter.recordFailure(ip: ip) {
            sendText("Too Many Requests", status: "429 Too Many Requests", on: connection)
        } else {
            sendText(message, status: "401 Unauthorized", on: connection)
        }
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
        let fullTarget = String(parts[1])
        let targetParts = fullTarget.split(separator: "?", maxSplits: 1)
        let rawPath = String(targetParts[0])
        let queryString = targetParts.count > 1 ? String(targetParts[1]) : ""
        let headers = parseHeaders(headerText)

        // Note: Do NOT reject rate-limited IPs before checking credentials — a valid HMAC signature
        // from a freshly re-paired phone must always succeed and reset that IP's failure count!

        // Phone + Local State (authenticated with per-request HMAC or loopback agentToken)
        if method == "GET" && rawPath == "/v1/state" {
            guard isAuthorizedPhoneOrAgent(method: method, path: rawPath, headers: headers, body: body, connection: connection) else {
                rejectAuth(connection: connection)
                return
            }
            let snapshot = AgentBridgeSnapshot(
                sessions: Array(sessions.values).sorted { $0.updatedAt > $1.updatedAt },
                pendingApprovals: pendingApprovals,
                pendingQuestions: pendingQuestions,
                presence: currentPresence,
                lastPairedDevice: lastPairedDevice,
                revision: revision
            )
            sendEncryptedOrJSON(snapshot, headers: headers, status: "200 OK", on: connection)
            return
        }

        // Instant Local "Push" Long-Poll (`GET /v1/wait?since=<rev>`, HMAC or loopback agentToken)
        if method == "GET" && rawPath == "/v1/wait" {
            guard isAuthorizedPhoneOrAgent(method: method, path: rawPath, headers: headers, body: body, connection: connection) else {
                rejectAuth(connection: connection)
                return
            }
            let wantsEnc = headers["x-pilot-enc"] == "1"
            let sinceRev = parseQueryUInt64(queryString, key: "since")
            if sinceRev == nil || sinceRev! < revision {
                let snapshot = AgentBridgeSnapshot(
                    sessions: Array(sessions.values).sorted { $0.updatedAt > $1.updatedAt },
                    pendingApprovals: pendingApprovals,
                    pendingQuestions: pendingQuestions,
                    presence: currentPresence,
                    lastPairedDevice: lastPairedDevice,
                    revision: revision,
                    buds: budsStateProvider?(),
                    snoozeRemainingMinutes: snoozeMinutesProvider?() ?? 0
                )
                sendEncryptedOrJSON(snapshot, headers: headers, status: "200 OK", on: connection)
                return
            }
            let ip = remoteIP(connection)
            let ipCount = stateWaiters.filter { $0.ip == ip }.count
            if ipCount >= maxWaitersPerIP || stateWaiters.count >= maxTotalWaiters {
                sendText("Too Many Waiters", status: "429 Too Many Requests", on: connection)
                return
            }
            let waiterID = UUID()
            let timer = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if let idx = self.stateWaiters.firstIndex(where: { $0.id == waiterID }) {
                    let w = self.stateWaiters.remove(at: idx)
                    self.sendNoContent(on: w.connection)
                }
            }
            stateWaiters.append((id: waiterID, ip: ip, encrypted: wantsEnc, connection: connection, timer: timer))
            queue.asyncAfter(deadline: .now() + waitTimeoutSeconds, execute: timer)
            connection.stateUpdateHandler = { [weak self] st in
                if case .cancelled = st {
                    self?.queue.async { self?.removeStateWaiterLocked(id: waiterID) }
                } else if case .failed = st {
                    self?.queue.async { self?.removeStateWaiterLocked(id: waiterID) }
                }
            }
            return
        }

        // Dual-device phone media status (HMAC-signed + optional AES-256-GCM E2EE)
        if method == "POST" && rawPath == "/v1/phone/media" {
            let ip = remoteIP(connection)
            guard verifyAndRecordPhoneHMACLocked(method: method, path: rawPath, headers: headers, body: body, remoteIP: ip) else {
                let limited = rateLimiter.recordFailure(ip: ip)
                sendText(limited ? "Too Many Requests" : "Unauthorized", status: limited ? "429 Too Many Requests" : "401 Unauthorized", on: connection)
                return
            }
            let plainBody = decryptBodyIfNeeded(body: body, headers: headers)
            if let plainBody, let payload = try? decoder.decode(PhoneMediaPayload.self, from: plainBody) {
                phoneMediaHandler?(payload)
                sendEncryptedOrJSON(["ok": true], headers: headers, status: "200 OK", on: connection)
            } else {
                sendText("Invalid JSON or Ciphertext", status: "400 Bad Request", on: connection)
            }
            return
        }

        // Cross-platform encrypted Handoff (Mac <-> Android clipboard/link sharing, max 8 KB, never executes)
        if method == "POST" && rawPath == "/v1/handoff" {
            let ip = remoteIP(connection)
            guard verifyAndRecordPhoneHMACLocked(method: method, path: rawPath, headers: headers, body: body, remoteIP: ip) else {
                let limited = rateLimiter.recordFailure(ip: ip)
                sendText(limited ? "Too Many Requests" : "Unauthorized", status: limited ? "429 Too Many Requests" : "401 Unauthorized", on: connection)
                return
            }
            let plainBody = decryptBodyIfNeeded(body: body, headers: headers)
            if let plainBody, let payload = try? decoder.decode(HandoffPayload.self, from: plainBody) {
                handoffReceivedHandler?(payload)
                sendEncryptedOrJSON(["ok": true], headers: headers, status: "200 OK", on: connection)
            } else {
                sendText("Invalid Handoff Payload", status: "400 Bad Request", on: connection)
            }
            return
        }

        if method == "GET" && rawPath == "/v1/handoff" {
            let ip = remoteIP(connection)
            guard verifyAndRecordPhoneHMACLocked(method: method, path: rawPath, headers: headers, body: body, remoteIP: ip) else {
                let limited = rateLimiter.recordFailure(ip: ip)
                sendText(limited ? "Too Many Requests" : "Unauthorized", status: limited ? "429 Too Many Requests" : "401 Unauthorized", on: connection)
                return
            }
            if let item = latestMacToPhoneHandoff {
                sendEncryptedOrJSON(item, headers: headers, status: "200 OK", on: connection)
            } else {
                sendNoContent(on: connection)
            }
            return
        }

        // CLI / Local Status (strictly loopback + agentToken)
        if method == "GET" && rawPath == "/v1/status" {
            guard isAuthorizedAgent(headers, connection: connection) else {
                rejectAuth(connection: connection, message: "Unauthorized (local agent token required)")
                return
            }
            let payload = statusProvider?() ?? PilotStatusPayload(
                bridgeRunning: true,
                port: port,
                presence: currentPresence,
                guardMode: guardMode,
                muted: false,
                snoozeRemainingMinutes: 0,
                pendingApprovals: pendingApprovals.count,
                pendingQuestions: pendingQuestions.count,
                sessions: sessions.count,
                phoneConnected: lastPairedDevice != nil,
                phoneFamily: lastPairedDevice?.family,
                buds: budsStateProvider?() ?? BudsBridgeState(),
                meetingMode: "FREE"
            )
            sendJSON(payload, status: "200 OK", on: connection)
            return
        }

        // CLI Buds State & Safe Known Controls (strictly loopback + agentToken; NO new opcodes!)
        if method == "GET" && rawPath == "/v1/buds/state" {
            guard isAuthorizedAgent(headers, connection: connection) else {
                rejectAuth(connection: connection, message: "Unauthorized (local agent token required)")
                return
            }
            sendJSON(budsStateProvider?() ?? BudsBridgeState(), status: "200 OK", on: connection)
            return
        }

        if method == "POST" && rawPath == "/v1/buds/noise" {
            guard isAuthorizedAgent(headers, connection: connection) else {
                rejectAuth(connection: connection, message: "Unauthorized (local agent token required)")
                return
            }
            guard let req = try? decoder.decode(BudsNoiseRequestPayload.self, from: body) else {
                sendText("Invalid noise payload", status: "400 Bad Request", on: connection)
                return
            }
            let normalized = req.mode.lowercased()
            guard ["anc", "on", "transparency", "off"].contains(normalized) else {
                sendText("Unknown noise mode", status: "400 Bad Request", on: connection)
                return
            }
            let ok = budsNoiseHandler?(normalized == "on" ? "anc" : normalized) ?? false
            sendJSON(["ok": ok], status: ok ? "200 OK" : "503 Service Unavailable", on: connection)
            return
        }

        if method == "POST" && rawPath == "/v1/buds/ring" {
            guard isAuthorizedAgent(headers, connection: connection) else {
                rejectAuth(connection: connection, message: "Unauthorized (local agent token required)")
                return
            }
            guard let req = try? decoder.decode(BudsRingRequestPayload.self, from: body) else {
                sendText("Invalid ring payload", status: "400 Bad Request", on: connection)
                return
            }
            let side = req.side.lowercased()
            guard ["left", "right", "both", "stop"].contains(side) else {
                sendText("Unknown ring side", status: "400 Bad Request", on: connection)
                return
            }
            let on = side == "stop" ? false : (req.on ?? true)
            let ok = budsRingHandler?(side, on) ?? false
            sendJSON(["ok": ok], status: ok ? "200 OK" : "503 Service Unavailable", on: connection)
            return
        }

        if method == "POST" && rawPath == "/v1/buds/capture" {
            guard isAuthorizedAgent(headers, connection: connection) else {
                rejectAuth(connection: connection, message: "Unauthorized (local agent token required)")
                return
            }
            guard let req = try? decoder.decode(BudsCaptureRequestPayload.self, from: body) else {
                sendText("Invalid capture payload", status: "400 Bad Request", on: connection)
                return
            }
            let path = budsCaptureHandler?(req.enabled)
            sendJSON(BudsCaptureResponse(ok: path != nil || !req.enabled, path: path ?? ""), status: "200 OK", on: connection)
            return
        }

        // CLI / MCP Ask User (strictly loopback + agentToken)
        if method == "POST" && rawPath == "/v1/ask" {
            guard isAuthorizedAgent(headers, connection: connection) else {
                rejectAuth(connection: connection, message: "Unauthorized (local agent token required)")
                return
            }
            guard let req = try? decoder.decode(AskRequestPayload.self, from: body),
                  !req.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                sendText("Invalid ask payload", status: "400 Bad Request", on: connection)
                return
            }
            let clamped = max(2, min(req.timeoutSec ?? 60, 300))
            let now = Date()
            let item = PendingQuestion(
                question: req.question,
                options: req.options.isEmpty ? ["Yes", "No"] : req.options,
                agentName: req.agent ?? "CLI",
                repoName: req.repo ?? "workspace",
                createdAt: now,
                expiresAt: now.addingTimeInterval(clamped),
                isRisky: Self.isRiskyQuestion(req.question)
            )
            pendingQuestions.append(item)
            emitSnapshot()
            onEvent?(.questionAsked(item))
            let qID = item.id
            queue.asyncAfter(deadline: .now() + clamped) { [weak self] in
                self?.expireQuestionLocked(id: qID)
            }
            sendJSON(item, status: "200 OK", on: connection)
            return
        }

        if method == "GET" && rawPath.hasPrefix("/v1/ask/") && rawPath.hasSuffix("/wait") {
            guard isAuthorizedAgent(headers, connection: connection) else {
                rejectAuth(connection: connection, message: "Unauthorized (local agent token required)")
                return
            }
            let qID = rawPath
                .replacingOccurrences(of: "/v1/ask/", with: "")
                .replacingOccurrences(of: "/wait", with: "")
            if let existing = resolvedQuestions[qID] {
                sendJSON(existing, status: "200 OK", on: connection)
                return
            }
            guard pendingQuestions.contains(where: { $0.id == qID }) else {
                sendText("Question not found", status: "404 Not Found", on: connection)
                return
            }
            questionWaiters[qID, default: []].append(connection)
            return
        }

        if method == "POST" && rawPath.hasPrefix("/v1/ask/") && rawPath.hasSuffix("/answer") {
            guard isAuthorizedPhoneOrAgent(method: method, path: rawPath, headers: headers, body: body, connection: connection) else {
                rejectAuth(connection: connection)
                return
            }
            let qID = rawPath
                .replacingOccurrences(of: "/v1/ask/", with: "")
                .replacingOccurrences(of: "/answer", with: "")
            guard let req = try? decoder.decode(AskAnswerPayload.self, from: body) else {
                sendText("Invalid answer payload", status: "400 Bad Request", on: connection)
                return
            }
            let by = req.by ?? "mac"
            guard let idx = pendingQuestions.firstIndex(where: { $0.id == qID }) else {
                if let resolved = resolvedQuestions[qID] {
                    sendJSON(resolved, status: "200 OK", on: connection)
                } else {
                    sendText("Question not found", status: "404 Not Found", on: connection)
                }
                return
            }
            let item = pendingQuestions[idx]
            if item.isRisky && (by == "earbuds" || by == "voice") {
                sendText("Answer on screen — this sounds risky.", status: "403 Forbidden", on: connection)
                return
            }
            pendingQuestions.remove(at: idx)
            let answer = QuestionAnswer(id: qID, choice: req.choice, timedOut: false, answeredBy: by)
            resolvedQuestions[qID] = answer
            if let waiters = questionWaiters.removeValue(forKey: qID) {
                for conn in waiters {
                    sendJSON(answer, status: "200 OK", on: conn)
                }
            }
            emitSnapshot()
            onEvent?(.questionAnswered(answer))
            sendJSON(answer, status: "200 OK", on: connection)
            return
        }

        // CLI Notify / Mute / Snooze / Approve-Safe (strictly loopback + agentToken)
        if method == "POST" && rawPath == "/v1/notify" {
            guard isAuthorizedAgent(headers, connection: connection) else {
                rejectAuth(connection: connection, message: "Unauthorized (local agent token required)")
                return
            }
            guard let req = try? decoder.decode(NotifyRequestPayload.self, from: body) else {
                sendText("Invalid notify payload", status: "400 Bad Request", on: connection)
                return
            }
            onEvent?(.cliNotify(text: req.text, level: req.level ?? "info"))
            sendJSON(["ok": true], status: "200 OK", on: connection)
            return
        }

        if method == "POST" && rawPath == "/v1/mute" {
            guard isAuthorizedAgent(headers, connection: connection) else {
                rejectAuth(connection: connection, message: "Unauthorized (local agent token required)")
                return
            }
            guard let req = try? decoder.decode(MuteRequestPayload.self, from: body) else {
                sendText("Invalid mute payload", status: "400 Bad Request", on: connection)
                return
            }
            muteHandler?(req.muted)
            sendJSON(["ok": true, "muted": req.muted], status: "200 OK", on: connection)
            return
        }

        if method == "POST" && rawPath == "/v1/snooze" {
            guard isAuthorizedPhoneOrAgent(method: method, path: rawPath, headers: headers, body: body, connection: connection) else {
                rejectAuth(connection: connection)
                return
            }
            guard let plain = decryptBodyIfNeeded(body: body, headers: headers),
                  let req = try? decoder.decode(SnoozeRequestPayload.self, from: plain) else {
                sendText("Invalid snooze payload", status: "400 Bad Request", on: connection)
                return
            }
            snoozeHandler?(max(0, req.minutes))
            sendEncryptedOrJSON(SnoozeResponse(ok: true, minutes: max(0, req.minutes)), headers: headers, status: "200 OK", on: connection)
            return
        }

        // CLI EQ & Read-only Gestures (strictly loopback + agentToken)
        if method == "GET" && rawPath == "/v1/buds/eq" {
            guard isAuthorizedAgent(headers, connection: connection) else {
                rejectAuth(connection: connection, message: "Unauthorized (local agent token required)")
                return
            }
            sendJSON(budsEQProvider?() ?? ["bass": 0, "mid": 0, "treble": 0], status: "200 OK", on: connection)
            return
        }

        if method == "POST" && rawPath == "/v1/buds/eq" {
            guard isAuthorizedAgent(headers, connection: connection) else {
                rejectAuth(connection: connection, message: "Unauthorized (local agent token required)")
                return
            }
            guard let req = try? decoder.decode([String: Int].self, from: body),
                  let b = req["bass"], let m = req["mid"], let t = req["treble"] else {
                sendText("Invalid EQ payload", status: "400 Bad Request", on: connection)
                return
            }
            let ok = budsEQHandler?(max(-6, min(6, b)), max(-6, min(6, m)), max(-6, min(6, t))) ?? false
            sendJSON(["ok": ok], status: ok ? "200 OK" : "503 Service Unavailable", on: connection)
            return
        }

        if method == "GET" && rawPath == "/v1/buds/gestures" {
            guard isAuthorizedAgent(headers, connection: connection) else {
                rejectAuth(connection: connection, message: "Unauthorized (local agent token required)")
                return
            }
            sendJSON(budsGesturesProvider?() ?? [], status: "200 OK", on: connection)
            return
        }

        if method == "POST" && rawPath == "/v1/approvals/approve-safe" {
            guard isAuthorizedAgent(headers, connection: connection) else {
                rejectAuth(connection: connection, message: "Unauthorized (local agent token required)")
                return
            }
            let safeIDs = pendingApprovals.filter { $0.riskTier == .safe }.map(\.id)
            for id in safeIDs {
                resolveApproval(id: id, resolution: .allow, decidedBy: "cli")
            }
            sendJSON(ApproveSafeResponse(ok: true, approved: safeIDs.count), status: "200 OK", on: connection)
            return
        }

        // Agent Approval Endpoint (strictly loopback + local agentToken!)
        if method == "POST" && rawPath == "/v1/approvals" {
            guard isAuthorizedAgent(headers, connection: connection) else {
                rejectAuth(connection: connection, message: "Unauthorized (local agent token required)")
                return
            }
            guard let req = try? decoder.decode(ApprovalRequestPayload.self, from: body) else {
                sendText("Invalid approval payload", status: "400 Bad Request", on: connection)
                return
            }
            let assessment = RiskClassifier.classify(toolName: req.toolName, command: req.command)

            // CRITICAL SAFETY FIX: Monitor mode & YOLO non-gated tiers return `.passthrough` — NEVER synthetic `.allow`!
            let shouldPassthrough: Bool = {
                switch self.guardMode {
                case .guardAll: return false
                case .criticalOnly: return assessment.tier == .safe || assessment.tier == .standard
                case .monitorOnly: return true
                }
            }()

            if shouldPassthrough {
                let passDecision = ApprovalDecision(
                    approvalID: UUID().uuidString,
                    resolution: .passthrough,
                    steerMessage: nil,
                    decidedBy: self.guardMode.rawValue.lowercased()
                )
                let activity = CommandHumanizer.shortActivity(toolName: req.toolName, command: req.command)
                upsertSession(id: req.sessionID, agentName: req.agentName, repoName: req.repoName, status: .running, summary: activity)
                emitSnapshot()
                sendJSON(passDecision, status: "200 OK", on: connection)
                return
            }

            // Explicitly user-whitelisted via Always Allow (keyed by full repoPath, fallback repoName)
            let repoKey = (req.repoPath?.isEmpty == false) ? req.repoPath! : req.repoName
            if (assessment.tier == .safe || assessment.tier == .standard),
               alwaysAllowedByRepo[repoKey]?.contains(req.command.trimmingCharacters(in: .whitespacesAndNewlines)) == true {
                let autoDecision = ApprovalDecision(
                    approvalID: UUID().uuidString,
                    resolution: .allow,
                    steerMessage: nil,
                    decidedBy: "always-allow"
                )
                let activity = CommandHumanizer.shortActivity(toolName: req.toolName, command: req.command)
                upsertSession(id: req.sessionID, agentName: req.agentName, repoName: req.repoName, status: .running, summary: activity)
                emitSnapshot()
                sendJSON(autoDecision, status: "200 OK", on: connection)
                return
            }

            let number = nextApprovalNumber
            nextApprovalNumber += 1
            let summary = CommandHumanizer.humanize(
                agentName: req.agentName,
                repoName: req.repoName,
                toolName: req.toolName,
                command: req.command,
                risk: assessment.tier,
                approveGesturePhrase: self.approveGesturePhrase,
                approvalNumber: number
            )
            let approval = PendingApproval(
                shortNumber: number,
                sessionID: req.sessionID,
                agentName: req.agentName,
                repoName: req.repoName,
                repoPath: repoKey,
                toolName: req.toolName,
                rawCommand: req.command,
                humanizedSummary: summary,
                riskTier: assessment.tier,
                riskReason: assessment.reason
            )
            upsertSession(id: req.sessionID, agentName: req.agentName, repoName: req.repoName, status: .waitingApproval, summary: summary)
            pendingApprovals.append(approval)
            waitingConnections[approval.id] = connection

            // Auto-expire stuck approval if hook times out or client disconnects!
            let approvalID = approval.id
            connection.stateUpdateHandler = { [weak self] newState in
                switch newState {
                case .cancelled, .failed:
                    self?.expireStaleApproval(id: approvalID)
                default:
                    break
                }
            }
            // Watch for client EOF while waiting
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] _, _, isComplete, err in
                if isComplete || err != nil {
                    self?.expireStaleApproval(id: approvalID)
                }
            }

            emitSnapshot()
            onEvent?(.approvalRequested(approval))
            return
        }

        // Phone / Remote Approval Decision (authenticated with per-request HMAC or loopback agentToken)
        if method == "POST" && rawPath.hasPrefix("/v1/approvals/") && rawPath.hasSuffix("/decide") {
            guard isAuthorizedPhoneOrAgent(method: method, path: rawPath, headers: headers, body: body, connection: connection) else {
                rejectAuth(connection: connection)
                return
            }
            let trimmed = rawPath
                .replacingOccurrences(of: "/v1/approvals/", with: "")
                .replacingOccurrences(of: "/decide", with: "")
            guard let plain = decryptBodyIfNeeded(body: body, headers: headers),
                  let payload = try? decoder.decode(RemoteDecisionPayload.self, from: plain) else {
                sendText("Invalid decision payload", status: "400 Bad Request", on: connection)
                return
            }
            // Server-enforced approval channel guardrail (Phase 4):
            // Non-`app` channels (widget/notification/watch/tile/glyph) can ONLY approve Safe & current approval.
            let channel = ApprovalChannelPolicy.normalizedChannel(headers["x-pilot-channel"])
            if let target = pendingApprovals.first(where: { $0.id == trimmed }) {
                let isCurrent = (pendingApprovals.first?.id == target.id)
                let effectiveRes: ApprovalResolution = (payload.steerMessage?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? .deny
                    : payload.resolution
                if !ApprovalChannelPolicy.isAllowed(
                    channel: channel,
                    resolution: effectiveRes,
                    riskTier: target.riskTier,
                    isCurrentApproval: isCurrent
                ) {
                    sendJSON(["error": "needs_screen"], status: "403 Forbidden", on: connection)
                    return
                }
            }
            resolveApproval(
                id: trimmed,
                resolution: payload.resolution,
                steerMessage: payload.steerMessage,
                decidedBy: payload.decidedBy ?? channel
            )
            sendEncryptedOrJSON(["ok": true], headers: headers, status: "200 OK", on: connection)
            return
        }

        // Agent Events Endpoint (strictly loopback + local agentToken!)
        if method == "POST" && rawPath == "/v1/events" {
            guard isAuthorizedAgent(headers, connection: connection) else {
                rejectAuth(connection: connection, message: "Unauthorized (local agent token required)")
                return
            }
            guard let req = try? decoder.decode(EventRequestPayload.self, from: body) else {
                sendText("Invalid event payload", status: "400 Bad Request", on: connection)
                return
            }
            switch req.type.lowercased() {
            case "completed", "done", "stop":
                let existingStart = sessions[req.sessionID]?.startedAt ?? Date()
                let duration = max(0, Date().timeIntervalSince(existingStart))
                upsertSession(id: req.sessionID, agentName: req.agentName, repoName: req.repoName, status: .completed, summary: req.summary, incrementCompleted: true)
                onEvent?(.agentCompleted(agentName: req.agentName, repoName: req.repoName, summary: req.summary, durationSeconds: duration))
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

        // Serve Mobile PWA static shell (no secrets in HTML/CSS/JS; API calls require pairing key from `#key=`)
        if method == "GET" && (rawPath == "/mobile" || rawPath.hasPrefix("/mobile/")) {
            serveMobileAsset(path: rawPath, connection: connection)
            return
        }

        sendText("Not Found", status: "404 Not Found", on: connection)
    }

    private func expireStaleApproval(id: String) {
        queue.async {
            self.waitingConnections.removeValue(forKey: id)
            guard let idx = self.pendingApprovals.firstIndex(where: { $0.id == id }) else { return }
            let removed = self.pendingApprovals.remove(at: idx)
            if var session = self.sessions[removed.sessionID] {
                session.status = .idle
                session.lastSummary = "Approval timed out"
                session.updatedAt = Date()
                self.sessions[removed.sessionID] = session
            }
            self.emitSnapshot()
        }
    }

    static func isPublicMobileAsset(_ relative: String) -> Bool {
        let rootFiles: Set<String> = ["index.html", "app.js", "styles.css", "manifest.json"]
        if rootFiles.contains(relative) { return true }
        if relative == "android/dist/NothingPilot.apk" || relative == "android/dist/latest.json" {
            return true
        }
        if relative.hasPrefix("android/dist/NothingPilot-") && relative.hasSuffix(".apk") {
            let start = relative.index(relative.startIndex, offsetBy: "android/dist/NothingPilot-".count)
            let end = relative.index(relative.endIndex, offsetBy: -".apk".count)
            if start < end {
                let version = relative[start..<end]
                let allowed = CharacterSet(charactersIn: "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz._-")
                if version.unicodeScalars.allSatisfy({ allowed.contains($0) }) {
                    return true
                }
            }
        }
        if relative.hasPrefix("icons/"), !relative.dropFirst("icons/".count).contains("/") {
            return relative.hasSuffix(".png") || relative.hasSuffix(".svg")
        }
        if relative.hasPrefix("fonts/"), !relative.dropFirst("fonts/".count).contains("/") {
            return relative.hasSuffix(".woff2")
        }
        return false
    }

    static func mimeType(for relative: String) -> String {
        if relative.hasSuffix(".html") { return "text/html; charset=utf-8" }
        if relative.hasSuffix(".css") { return "text/css; charset=utf-8" }
        if relative.hasSuffix(".js") { return "application/javascript; charset=utf-8" }
        if relative == "manifest.json" { return "application/manifest+json; charset=utf-8" }
        if relative.hasSuffix(".json") { return "application/json; charset=utf-8" }
        if relative.hasSuffix(".png") { return "image/png" }
        if relative.hasSuffix(".svg") { return "image/svg+xml" }
        if relative.hasSuffix(".woff2") { return "font/woff2" }
        if relative.hasSuffix(".apk") { return "application/vnd.android.package-archive" }
        return "application/octet-stream"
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
        // Only serve what the phone needs. When running from the repo, `mobile/` also holds
        // the Android/iOS sources and build output, which must not be readable over Wi-Fi.
        guard Self.isPublicMobileAsset(safeRelative) else {
            sendText("Not Found", status: "404 Not Found", on: connection)
            return
        }
        let fileURL = base.appendingPathComponent(safeRelative)
        guard let data = try? Data(contentsOf: fileURL) else {
            sendText("Not Found", status: "404 Not Found", on: connection)
            return
        }
        let mime = Self.mimeType(for: safeRelative)
        var extraHeaders = ""
        if safeRelative.hasSuffix(".apk") {
            let filename = (safeRelative as NSString).lastPathComponent
            extraHeaders = "Content-Disposition: attachment; filename=\"\(filename)\"\r\nCache-Control: no-store\r\n"
        } else if safeRelative == "android/dist/latest.json" {
            extraHeaders = "Cache-Control: no-store\r\n"
        } else if safeRelative.hasPrefix("icons/") || safeRelative.hasPrefix("fonts/") {
            extraHeaders = "Cache-Control: public, max-age=604800\r\n"
        }

        let header = "HTTP/1.1 200 OK\r\nContent-Type: \(mime)\r\nContent-Length: \(data.count)\r\n\(extraHeaders)Connection: close\r\n\r\n"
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
        revision += 1
        let snapshot = AgentBridgeSnapshot(
            sessions: Array(sessions.values).sorted { $0.updatedAt > $1.updatedAt },
            pendingApprovals: pendingApprovals,
            pendingQuestions: pendingQuestions,
            presence: currentPresence,
            lastPairedDevice: lastPairedDevice,
            revision: revision,
            buds: budsStateProvider?(),
            snoozeRemainingMinutes: snoozeMinutesProvider?() ?? 0
        )
        if !stateWaiters.isEmpty {
            let waiters = stateWaiters
            stateWaiters.removeAll()
            for w in waiters {
                w.timer.cancel()
                if w.encrypted {
                    sendEncrypted(snapshot, status: "200 OK", on: w.connection)
                } else {
                    sendJSON(snapshot, status: "200 OK", on: w.connection)
                }
            }
        }
        onEvent?(.snapshotUpdated(snapshot))
    }

    private func removeStateWaiterLocked(id: UUID) {
        if let idx = stateWaiters.firstIndex(where: { $0.id == id }) {
            let w = stateWaiters.remove(at: idx)
            w.timer.cancel()
        }
    }

    private func parseQueryUInt64(_ query: String, key: String) -> UInt64? {
        for pair in query.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            if kv.count == 2 && kv[0] == key {
                return UInt64(kv[1])
            }
        }
        return nil
    }

    private func sendNoContent(on connection: NWConnection) {
        let header = "HTTP/1.1 204 No Content\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(header.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }

    private func decryptBodyIfNeeded(body: Data, headers: [String: String]) -> Data? {
        guard headers["x-pilot-enc"] == "1" else { return body }
        guard let b64 = String(data: body, encoding: .utf8) else { return nil }
        return try? BridgePayloadCipher.decryptBase64(b64, pairingKeyBase64: pairingKey)
    }

    private func sendEncryptedOrJSON<T: Encodable>(_ value: T, headers: [String: String], status: String, on connection: NWConnection) {
        if headers["x-pilot-enc"] == "1" {
            sendEncrypted(value, status: status, on: connection)
        } else {
            sendJSON(value, status: status, on: connection)
        }
    }

    private func sendEncrypted<T: Encodable>(_ value: T, status: String, on connection: NWConnection) {
        let plain = (try? encoder.encode(value)) ?? Data("{}".utf8)
        let b64 = (try? BridgePayloadCipher.encryptBase64(plain, pairingKeyBase64: pairingKey)) ?? ""
        let body = Data(b64.utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: text/plain\r\nX-Pilot-Enc: 1\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func sendJSON<T: Encodable>(_ value: T, status: String, on connection: NWConnection) {
        let body = (try? encoder.encode(value)) ?? Data("{}".utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func sendText(_ text: String, status: String, on connection: NWConnection) {
        let body = Data(text.utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: text/plain\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }

    private static var whitelistURL: URL {
        PilotSecretStore.appSupportDir.appendingPathComponent("always-allow.json")
    }

    private static func loadPersistedWhitelist() -> [String: Set<String>] {
        guard let data = try? Data(contentsOf: whitelistURL),
              let raw = try? JSONDecoder().decode([String: [String]].self, from: data) else {
            return [:]
        }
        return raw.mapValues { Set($0) }
    }

    private static func savePersistedWhitelist(_ map: [String: Set<String>]) {
        try? FileManager.default.createDirectory(at: PilotSecretStore.appSupportDir, withIntermediateDirectories: true)
        let raw = map.mapValues { Array($0).sorted() }
        if let data = try? JSONEncoder().encode(raw) {
            try? data.write(to: whitelistURL, options: .atomic)
        }
    }
}
