import Foundation
import Network

public struct ApprovalRequestPayload: Codable, Sendable {
    public let sessionID: String
    public let agentName: String
    public let repoName: String
    public let repoPath: String?
    public let toolName: String
    public let command: String
    public let entrypoint: String?
    public let permissionMode: String?
    public let diffPreview: String?
    public let terminalApp: String?
    public let terminalBundleID: String?
    public let sessionPID: Int?
    public let filePath: String?
    public let mcpServer: String?

    public init(
        sessionID: String,
        agentName: String,
        repoName: String,
        repoPath: String? = nil,
        toolName: String,
        command: String,
        entrypoint: String? = nil,
        permissionMode: String? = nil,
        diffPreview: String? = nil,
        terminalApp: String? = nil,
        terminalBundleID: String? = nil,
        sessionPID: Int? = nil,
        filePath: String? = nil,
        mcpServer: String? = nil
    ) {
        self.sessionID = sessionID
        self.agentName = agentName
        self.repoName = repoName
        self.repoPath = repoPath
        self.toolName = toolName
        self.command = command
        self.entrypoint = entrypoint
        self.permissionMode = permissionMode
        self.diffPreview = diffPreview
        self.terminalApp = terminalApp
        self.terminalBundleID = terminalBundleID
        self.sessionPID = sessionPID
        self.filePath = filePath
        self.mcpServer = mcpServer
    }
}

public struct InboxEnqueuePayload: Codable, Sendable {
    public let sessionID: String?
    public let repoName: String?
    public let text: String
    public let from: String?

    public init(sessionID: String? = nil, repoName: String? = nil, text: String, from: String? = nil) {
        self.sessionID = sessionID
        self.repoName = repoName
        self.text = text
        self.from = from
    }
}

public struct PushUnsubscribePayload: Codable, Sendable {
    public let endpoint: String
}

public struct EventRequestPayload: Codable, Sendable {
    public let type: String // "started" | "completed" | "error" | "notification"
    public let sessionID: String
    public let agentName: String
    public let repoName: String
    public let summary: String
    public let durationSeconds: TimeInterval?
}

public struct RemoteDecisionPayload: Codable, Sendable {
    public let resolution: ApprovalResolution
    public let steerMessage: String?
    public let decidedBy: String?
    /// S7: `sha256(riskTier + "|" + humanizedSummary + "|" + rawCommand)` verified on server.
    public let shown: String?

    public init(resolution: ApprovalResolution, steerMessage: String? = nil, decidedBy: String? = nil, shown: String? = nil) {
        self.resolution = resolution
        self.steerMessage = steerMessage
        self.decidedBy = decidedBy
        self.shown = shown
    }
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
    public var endpointsProvider: (@Sendable () -> [BridgeEndpoint])?
    private var latestMacToPhoneHandoff: IncomingHandoffItem? = nil
    public var snoozeMinutesProvider: (@Sendable () -> Int)?

    private struct PhoneAuthContext {
        let isV2: Bool
        let nonce: String
        let schedule: BridgeKeySchedule
        let deviceID: String?
        let migrationOffer: DeviceMigrationOffer?
        let effectiveChannel: String
    }

    private let queue = DispatchQueue(label: "com.nothingpilot.agentbridge.server")
    private var listener: NWListener?
    private var sessions: [String: AgentSession] = [:]
    private var pendingApprovals: [PendingApproval] = []
    private var pendingQuestions: [PendingQuestion] = []
    private var resolvedQuestions: [String: QuestionAnswer] = [:]
    private var questionWaiters: [String: [NWConnection]] = [:]
    private var waitingConnections: [String: NWConnection] = [:]
    private var stateWaiters: [(id: UUID, ip: String, auth: PhoneAuthContext?, connection: NWConnection, timer: DispatchWorkItem)] = []
    private var revision: UInt64 = 1
    public var waitTimeoutSeconds: TimeInterval = 25.0
    public let maxWaitersPerIP: Int = 2
    public let maxTotalWaiters: Int = 16
    private var alwaysAllowedByRepo: [String: Set<String>] = [:]
    private var approveGesturePhrase: String = "Double-tap"
    private var guardMode: GuardMode = .monitorOnly
    private var allowOtherClaudeApps: Bool = false
    private var networkTrust: NetworkTrustLevel = .home
    private var advertiseOnThisNetwork: Bool = true
    private var tailscaleHTTPSAllowed: Bool = false
    private var lastPhoneWasLocalLAN: Bool? = nil
    private var currentPresence: PresenceState = .atDesk
    private var nextApprovalNumber: Int = 1
    private var lastPairedDevice: PairedDeviceInfo? = nil
    private var seenPhoneKeys: Set<String> = []
    private var seenV2Signatures: [String: Date] = [:]
    private let rateLimiter = AuthRateLimiter(maxFailures: 10, windowSeconds: 60)
    private var hmacValidator = HMACAuthValidator(maxSkewSeconds: 30)
    private let handoffGuard = HandoffGuard(maxPerMinute: 10)
    public let inboxStore = SessionInboxStore()
    public let webPush: WebPushManager
    public let pairingManager = OneTimePairingManager(tokenTTLSeconds: 120.0)
    /// Per-harness granular policy engine (strictly enforces RiskClassifier safety floor).
    public let policyEngine = HarnessPolicyEngine()
    /// Build 1.2: RAM-only X25519 ephemeral session store for forward secrecy.
    public let forwardSecrecyStore = ForwardSecrecySessionStore()
    /// Layer 3: External/cloud agent webhook token (`0600` file, rotatable).
    private var externalWebhookToken: String = ExternalWebhookTokenStore.loadOrCreateToken()
    /// Build 1.1: Non-invasive local `git write-tree` checkpoint manager for 1-click undo.
    public let checkpointManager = GitCheckpointManager()
    private var pendingPairingClaimConnection: (claimID: String, connection: NWConnection, timer: DispatchWorkItem)? = nil
    /// S2: Active 1-for-1 handoff transfer (token -> source device ID, name, inherited ceiling, expiry).
    /// Concurrent second handoffs while one is unexpired are rejected (`409 handoff_in_progress`).
    private var pendingHandoffTransfer: (token: String, sourceDeviceID: String, sourceDeviceName: String, sourceCeiling: DeviceApprovalCeiling, expiresAt: Date)? = nil
    /// Part M: Callbacks for "After the meeting" endpoints (`/v1/meeting/ended`, `/start`, `/dismiss`).
    public var onMeetingEndedRequested: (() -> Void)?
    public var onMeetingStartRequested: ((String?) -> Void)?
    public var onMeetingDismissRequested: (() -> Void)?
    /// Earshot 1.4: Local usage provider & live Claude statusline receiver.
    public var usageProvider: (() -> UsageAggregateSnapshot?)?
    public var onClaudeUsageReceived: ((ClaudeStatuslineSnapshot) -> Void)?
    /// Earshot 1.5: Phone-safe Mac awareness events provider (`GET /v1/mac-events`).
    public var macEventsProvider: (() -> [PhoneSafeMacEvent])?
    public var pairingClaimTimeoutSeconds: TimeInterval = 60.0
    private var shortcutToken: String
    private var pendingPhoneMediaCommand: String? = nil
    public let macDisplayName: String = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
    public let deviceRegistry = PairedDeviceRegistry(
        storageURL: PilotSecretStore.appSupportDir.appendingPathComponent("paired-devices.json")
    )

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
        mobileAssetsDirectory: URL? = nil,
        webPushDirectory: URL = PilotSecretStore.appSupportDir,
        shortcutToken: String = ShortcutTokenStore.loadOrCreateToken()
    ) {
        self.port = port
        self.agentToken = agentToken
        self.pairingKey = pairingKey
        self.mobileAssetsDirectory = mobileAssetsDirectory
        self.webPush = WebPushManager(directory: webPushDirectory)
        self.shortcutToken = shortcutToken
        self.alwaysAllowedByRepo = Self.loadPersistedWhitelist()
    }

    public func setApproveGesturePhrase(_ phrase: String) {
        queue.async { self.approveGesturePhrase = phrase }
    }

    public func updatePairingKey(_ newKey: String) {
        queue.async {
            self.pairingKey = newKey
            self.seenPhoneKeys.removeAll()
            self.seenV2Signatures.removeAll()
            self.lastPairedDevice = nil
            self.deviceRegistry.removeAll()
            self.hmacValidator = HMACAuthValidator(maxSkewSeconds: 30)
            self.updateBonjourServiceLocked()
            self.emitSnapshot()
        }
    }

    public func removePairedDevice(id: String) {
        queue.async {
            self.deviceRegistry.remove(deviceID: id)
            self.forwardSecrecyStore.revokeDevice(id)
            self.updateBonjourServiceLocked()
            self.emitSnapshot()
        }
    }

    public func listPairedDevices() -> [PairedDeviceRecord] {
        queue.sync { deviceRegistry.allDevices() }
    }

    /// S1: One-shot migration notice listing existing devices and their assigned approval ceilings.
    public var deviceCeilingMigrationNotice: String? {
        queue.sync { deviceRegistry.lastMigrationNotice }
    }

    /// S1: Lowers a paired device's approval ceiling from `.full` to `.safe` (never raises).
    @discardableResult
    public func lowerDeviceCeiling(id: String) -> Bool {
        queue.sync {
            let changed = deviceRegistry.lowerCeiling(deviceID: id)
            if changed { emitSnapshot() }
            return changed
        }
    }

    public func setNetworkTrust(_ trust: NetworkTrustLevel) {
        queue.async {
            self.networkTrust = trust
            self.updateBonjourServiceLocked()
            self.emitSnapshot()
        }
    }

    public func setAdvertiseOnThisNetwork(_ enabled: Bool) {
        queue.async {
            self.advertiseOnThisNetwork = enabled
            self.updateBonjourServiceLocked()
        }
    }

    public func setTailscaleHTTPSAllowed(_ enabled: Bool) {
        queue.async { self.tailscaleHTTPSAllowed = enabled }
    }

    public func setAllowOtherClaudeApps(_ enabled: Bool) {
        queue.async { self.allowOtherClaudeApps = enabled }
    }

    public var currentShortcutToken: String {
        queue.sync { shortcutToken }
    }

    @discardableResult
    public func rotateShortcutToken() -> String {
        queue.sync {
            let fresh = ShortcutTokenStore.rotateToken()
            self.shortcutToken = fresh
            return fresh
        }
    }

    public func enqueueInboxNote(sessionID: String? = nil, repoName: String? = nil, text: String, from: String = "mac") {
        queue.async {
            if self.inboxStore.enqueue(sessionID: sessionID, repoName: repoName, text: text, from: from) != nil {
                self.emitSnapshot()
            }
        }
    }

    public func removeInboxItem(id: String) {
        queue.async {
            self.inboxStore.remove(id: id)
            self.emitSnapshot()
        }
    }

    public func sendPhoneMediaCommand(_ command: String) {
        queue.async {
            self.pendingPhoneMediaCommand = command
            self.emitSnapshot()
        }
    }

    // MARK: - Part B1: One-Time Pairing Token & On-Screen Claim Approval

    @discardableResult
    public func issueOneTimePairingToken() -> PairingTokenRecord {
        queue.sync {
            if let pending = pendingPairingClaimConnection {
                pending.timer.cancel()
                sendJSON(["error": "superseded"], status: "409 Conflict", on: pending.connection)
                pendingPairingClaimConnection = nil
            }
            return pairingManager.issueToken()
        }
    }

    public func invalidateOneTimePairingToken() {
        queue.async {
            if let pending = self.pendingPairingClaimConnection {
                pending.timer.cancel()
                self.sendJSON(["error": "denied"], status: "403 Forbidden", on: pending.connection)
                self.pendingPairingClaimConnection = nil
            }
            self.pairingManager.invalidate()
        }
    }

    public func resolvePairingClaim(id claimID: String, allow: Bool, ceilingOverride: DeviceApprovalCeiling? = nil) {
        queue.async {
            self.resolvePairingClaimLocked(id: claimID, allow: allow, ceilingOverride: ceilingOverride)
        }
    }

    private func resolvePairingClaimLocked(
        id claimID: String,
        allow: Bool,
        ceilingOverride: DeviceApprovalCeiling? = nil,
        inheritedCeiling: DeviceApprovalCeiling? = nil
    ) {
        let pendingConn = pendingPairingClaimConnection
        if let pendingConn, pendingConn.claimID == claimID {
            pendingConn.timer.cancel()
            pendingPairingClaimConnection = nil
        }

        if allow, let claim = pairingManager.pendingClaim, claim.id == claimID {
            // S1 + S2: Effective ceiling is fixed on the Mac. Handoffs inherit the old device's ceiling (never higher);
            // normal pairing uses Android-app suggestion (confirmable or lowerable to `.safe`), never raising web/unknown.
            let targetCeiling: DeviceApprovalCeiling
            if let inheritedCeiling {
                let suggested = DeviceApprovalCeiling.suggested(platform: claim.platform)
                targetCeiling = (inheritedCeiling == .full && suggested == .full) ? .full : .safe
            } else {
                targetCeiling = ceilingOverride ?? DeviceApprovalCeiling.suggested(platform: claim.platform)
            }
            let newDev = deviceRegistry.createDirectDevice(
                name: claim.deviceName,
                platform: claim.platform,
                ceiling: targetCeiling
            )
            let res = pairingManager.resolveClaim(
                claimID: claimID,
                allow: true,
                deviceID: newDev.id,
                deviceKeyBase64: newDev.deviceKeyBase64,
                macName: macDisplayName
            )
            if case .approved(let encrypted) = res, let pendingConn, pendingConn.claimID == claimID {
                sendJSON(encrypted, status: "200 OK", on: pendingConn.connection)
                updateBonjourServiceLocked()
                emitSnapshot()
                onEvent?(.pairingClaimResolved(claimID: claimID, approved: true))
                return
            }
        }

        _ = pairingManager.resolveClaim(claimID: claimID, allow: false)
        if let pendingConn, pendingConn.claimID == claimID {
            sendJSON(["error": "denied"], status: "403 Forbidden", on: pendingConn.connection)
        }
        onEvent?(.pairingClaimResolved(claimID: claimID, approved: false))
    }

    public var currentPhoneOnLocalLAN: Bool? {
        queue.sync { lastPhoneWasLocalLAN }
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
            ) != nil {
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
        queue.async {
            self.guardMode = mode
            Self.writeGuardModeFile(mode)
        }
    }

    private static func writeGuardModeFile(_ mode: GuardMode) {
        let dir = PilotSecretStore.appSupportDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("guard-mode")
        let token: String = {
            switch mode {
            case .monitorOnly: return "monitor"
            case .criticalOnly: return "yolo"
            case .guardAll: return "guard"
            }
        }()
        try? (token + "\n").write(to: url, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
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
            self.latestMacToPhoneHandoff = IncomingHandoffItem(text: trimmed, from: "mac")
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
        listener.newConnectionHandler = { [weak self] connection in
            self?.handleConnection(connection)
        }
        self.listener = listener
        queue.sync {
            Self.writeGuardModeFile(self.guardMode)
            self.updateBonjourServiceLocked()
        }
        listener.start(queue: queue)
    }

    /// S4: Advertise Bonjour ONLY when >= 1 phone is paired AND network trust allows it (never on PUBLIC),
    /// using anonymous `np-<8 hex>` instance name with TXT `v=2` (never broadcasts user's Mac name).
    private func updateBonjourServiceLocked() {
        guard let listener else { return }
        let shouldAdvertise = (deviceRegistry.hasAnyPairedDevice() || lastPairedDevice != nil)
            && advertiseOnThisNetwork
            && networkTrust.allowsBonjour
        if shouldAdvertise {
            let anonName = BridgeV2Crypto.bonjourInstanceName(masterKeyBase64: pairingKey)
            let txt = NWTXTRecord(["v": "2"])
            listener.service = NWListener.Service(name: anonName, type: "_nothingpilot._tcp", txtRecord: txt)
        } else {
            listener.service = nil
        }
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

            // Instant TLS ClientHello reject (0x16) on plain-HTTP port: prevents Brave/Safari
            // HTTPS-First upgrade from hanging 3-6 seconds before falling back to local HTTP.
            if buffer.first == 0x16 {
                connection.cancel()
                return
            }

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
    ) -> (keyBase64: String, deviceID: String?)? {
        let now = Date()
        let deviceIDHeader = headers["x-pilot-device"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeKey: String
        let matchedDeviceID: String?
        if let devID = deviceIDHeader, !devID.isEmpty {
            guard let rec = deviceRegistry.device(for: devID, now: now) else {
                return nil
            }
            activeKey = rec.deviceKeyBase64
            matchedDeviceID = devID
        } else {
            activeKey = pairingKey
            matchedDeviceID = nil
        }

        guard hmacValidator.verify(
            key: activeKey,
            method: method,
            path: path,
            timestampHeader: headers["x-pilot-ts"],
            signatureHeader: headers["x-pilot-sig"],
            body: body,
            channelHeader: headers["x-pilot-channel"]
        ) else {
            return nil
        }

        if let devID = matchedDeviceID {
            deviceRegistry.markFinalizedAndSeen(deviceID: devID, now: now)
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
        return (keyBase64: activeKey, deviceID: matchedDeviceID)
    }

    private enum PhoneAuthOutcome {
        case phone(PhoneAuthContext)
        case localAgent
        case upgradeRequired
        case unauthorized
        case rateLimited
    }

    private func isTailscaleIP(_ ip: String) -> Bool {
        guard ip.hasPrefix("100.") else { return false }
        let parts = ip.split(separator: ".")
        if parts.count == 4, let second = Int(parts[1]), (64...127).contains(second) { return true }
        return false
    }

    private func authenticatePhoneOrAgentLocked(
        method: String,
        fullTarget: String,
        rawPath: String,
        headers: [String: String],
        body: Data,
        connection: NWConnection
    ) -> PhoneAuthOutcome {
        let ip = remoteIP(connection)
        let loopback = isLoopback(connection)

        // 1. Check v2 protocol first (`X-Pilot-Proto: 2` or `X-Pilot-Nonce` present)
        let proto = headers["x-pilot-proto"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nonce = headers["x-pilot-nonce"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if proto == "2" || !nonce.isEmpty {
            let tsStr = headers["x-pilot-ts"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let sig = headers["x-pilot-sig"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            let enc = headers["x-pilot-enc"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rawCh = headers["x-pilot-channel"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            let deviceIDHeader = headers["x-pilot-device"]?.trimmingCharacters(in: .whitespacesAndNewlines)

            // S2: v2 clients MUST require encryption (`enc == "1"`) and non-empty nonce
            guard enc == "1", !nonce.isEmpty, sig.count == 64, let ts = TimeInterval(tsStr) else {
                return rateLimiter.recordFailure(ip: ip) ? .rateLimited : .unauthorized
            }
            let now = Date()
            guard abs(now.timeIntervalSince1970 - ts) <= 30 else {
                return rateLimiter.recordFailure(ip: ip) ? .rateLimited : .unauthorized
            }
            seenV2Signatures = seenV2Signatures.filter { now.timeIntervalSince($0.value) <= 60 }
            if seenV2Signatures[sig] != nil {
                return rateLimiter.recordFailure(ip: ip) ? .rateLimited : .unauthorized
            }

            // S8: Look up per-device key if `X-Pilot-Device` is present; otherwise allow shared key only if not finalized
            let activeKeyBase64: String
            var finalizedDeviceID: String? = nil
            var migrationOffer: DeviceMigrationOffer? = nil
            if let devID = deviceIDHeader, !devID.isEmpty {
                guard let rec = deviceRegistry.device(for: devID, now: now) else {
                    return rateLimiter.recordFailure(ip: ip) ? .rateLimited : .unauthorized
                }
                activeKeyBase64 = rec.deviceKeyBase64
                finalizedDeviceID = devID
            } else {
                activeKeyBase64 = pairingKey
            }

            // Build 1.2: Forward Secrecy ephemeral session key lookup when `X-Pilot-Session` is present
            let sessionHeader = headers["x-pilot-session"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let schedule: BridgeKeySchedule
            if let sid = sessionHeader, !sid.isEmpty {
                guard let fs = forwardSecrecyStore.session(for: sid, now: now),
                      (finalizedDeviceID == nil || fs.deviceID == finalizedDeviceID) else {
                    return rateLimiter.recordFailure(ip: ip) ? .rateLimited : .unauthorized
                }
                schedule = fs.schedule
            } else {
                schedule = BridgeKeySchedule(masterKeyBase64: activeKeyBase64)
            }
            let expected = BridgeV2Crypto.signV2(
                schedule: schedule,
                method: method,
                pathWithQuery: fullTarget,
                timestamp: tsStr,
                channel: rawCh,
                enc: enc,
                nonce: nonce,
                body: body
            )
            guard BridgeSecurity.constantTimeEquals(sig, expected) else {
                return rateLimiter.recordFailure(ip: ip) ? .rateLimited : .unauthorized
            }
            seenV2Signatures[sig] = now
            rateLimiter.reset(ip: ip)

            let clientHeader = headers["x-pilot-client"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let ua = (headers["user-agent"] ?? "").lowercased()
            let isAndroidApp = clientHeader?.lowercased().hasPrefix("android/") == true
            let family = isAndroidApp || ua.contains("android") ? "Android" : (ua.contains("iphone") ? "iPhone" : "Phone")

            if let devID = finalizedDeviceID {
                deviceRegistry.markFinalizedAndSeen(deviceID: devID, now: now)
            } else {
                // S8 Step 1: Issue or reuse a pending per-device key for this client
                let legacyClientID = BridgeV2Crypto.sha256Hex("\(family)|\(clientHeader ?? "phone")|\(ip)").prefix(16)
                let legacyKey = String(legacyClientID)
                if !deviceRegistry.allowsLegacyKeyForClient(legacyKey, now: now) {
                    return .unauthorized
                }
                let pending = deviceRegistry.issueOrReusePendingDevice(
                    legacyClientKey: legacyKey,
                    name: "\(family) (\(clientHeader ?? "app"))",
                    platform: family,
                    now: now
                )
                migrationOffer = DeviceMigrationOffer(deviceID: pending.id, deviceKeyBase64: pending.deviceKeyBase64)
            }

            // Part 2.3: Record whether phone reached us over LAN vs Tailscale
            lastPhoneWasLocalLAN = !isTailscaleIP(ip) && !loopback
            let info = PairedDeviceInfo(family: family, clientHeader: clientHeader, isAndroidApp: isAndroidApp, lastSeenAt: now)
            let seenKey = "\(finalizedDeviceID ?? ip)|\(family)|v2"
            let isNew = !seenPhoneKeys.contains(seenKey)
            seenPhoneKeys.insert(seenKey)
            lastPairedDevice = info
            updateBonjourServiceLocked()
            if isNew {
                emitSnapshot()
                onEvent?(.phoneConnected(info))
            }

            // S1 + S3: Effective channel is the lower of what the device claims and its Mac-stored approval ceiling.
            let storedCeiling: DeviceApprovalCeiling = {
                if let devID = finalizedDeviceID {
                    return deviceRegistry.ceiling(for: devID, now: now)
                }
                return isAndroidApp ? .full : .safe
            }()
            let effectiveCh = ApprovalChannelPolicy.effectiveChannel(
                claimedChannel: rawCh,
                isTLSListener: false,
                isLoopback: loopback,
                tailscaleHTTPSAllowed: tailscaleHTTPSAllowed,
                deviceCeiling: storedCeiling
            )
            return .phone(PhoneAuthContext(
                isV2: true,
                nonce: nonce,
                schedule: schedule,
                deviceID: finalizedDeviceID,
                migrationOffer: migrationOffer,
                effectiveChannel: effectiveCh
            ))
        }

        // 2. Localhost agent token (`Authorization: Bearer <agentToken>`) strictly on loopback
        if loopback,
           let token = extractBearerOrKey(headers),
           BridgeSecurity.constantTimeEquals(token, agentToken) {
            return .localAgent
        }

        // 3. v1 HMAC (v3 QR-paired mobile web app on private LAN + legacy <0.2.4 clients; NEVER on PUBLIC network)
        if let matched = verifyAndRecordPhoneHMACLocked(method: method, path: rawPath, headers: headers, body: body, remoteIP: ip) {
            let clientHeader = headers["x-pilot-client"]
            let isPairedWebDevice = (matched.deviceID != nil && clientHeader == nil && networkTrust != .public)
            if !isPairedWebDevice && !V1GracePolicy.allowsV1Fallback(clientHeader: clientHeader, networkTrust: networkTrust) {
                return .upgradeRequired
            }
            lastPhoneWasLocalLAN = !isTailscaleIP(ip) && !loopback
            updateBonjourServiceLocked()
            onEvent?(.legacyV1ClientConnected(client: clientHeader ?? "web"))
            let v1Ceiling: DeviceApprovalCeiling = {
                if let devID = matched.deviceID {
                    return deviceRegistry.ceiling(for: devID, now: Date())
                }
                return .safe
            }()
            let effectiveCh = ApprovalChannelPolicy.effectiveChannel(
                claimedChannel: headers["x-pilot-channel"],
                isTLSListener: false,
                isLoopback: loopback,
                tailscaleHTTPSAllowed: tailscaleHTTPSAllowed,
                deviceCeiling: v1Ceiling
            )
            return .phone(PhoneAuthContext(
                isV2: false,
                nonce: "",
                schedule: BridgeKeySchedule(masterKeyBase64: matched.keyBase64),
                deviceID: matched.deviceID,
                migrationOffer: nil,
                effectiveChannel: effectiveCh
            ))
        }

        return rateLimiter.recordFailure(ip: ip) ? .rateLimited : .unauthorized
    }

    private func sendAuthFailure(_ outcome: PhoneAuthOutcome, on connection: NWConnection) {
        switch outcome {
        case .upgradeRequired:
            sendText("Update your phone app to 0.2.4+ for v2 encryption.", status: "426 Upgrade Required", on: connection)
        case .rateLimited:
            sendText("Too Many Requests", status: "429 Too Many Requests", on: connection)
        default:
            sendText("Unauthorized", status: "401 Unauthorized", on: connection)
        }
    }

    private func buildSnapshotLocked(for auth: PhoneAuthContext?) -> AgentBridgeSnapshot {
        AgentBridgeSnapshot(
            sessions: Array(sessions.values).sorted { $0.updatedAt > $1.updatedAt },
            pendingApprovals: pendingApprovals,
            pendingQuestions: pendingQuestions,
            presence: currentPresence,
            lastPairedDevice: lastPairedDevice,
            revision: revision,
            buds: budsStateProvider?(),
            snoozeRemainingMinutes: snoozeMinutesProvider?() ?? 0,
            endpoints: endpointsProvider?(),
            deviceMigration: auth?.migrationOffer,
            networkTrust: networkTrust.rawValue,
            macName: macDisplayName,
            inboxItems: inboxStore.pendingItems(),
            pendingPhoneMediaCommand: pendingPhoneMediaCommand,
            webPushSubscribedCount: webPush.subscriptionCount,
            usage: usageProvider?()
        )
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
        ) != nil {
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

        // Public iOS Local LAN HTTPS Constrained CA profile download
        if method == "GET" && rawPath == "/mobile/earshot-lan-ca.mobileconfig" {
            if let data = try? Data(contentsOf: LocalLANHTTPSManager.mobileConfigURL) {
                let header = "HTTP/1.1 200 OK\r\nContent-Type: application/x-apple-aspen-config\r\nContent-Disposition: attachment; filename=\"earshot-lan-ca.mobileconfig\"\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\r\n"
                var resp = Data(header.utf8)
                resp.append(data)
                connection.send(content: resp, completion: .contentProcessed { _ in connection.cancel() })
            } else {
                sendText("Local LAN HTTPS profile not generated yet. Enable Local LAN HTTPS in Earshot Settings -> Advanced.", status: "404 Not Found", on: connection)
            }
            return
        }

        // Part B1: One-Time Pairing Token Mint (strictly loopback + local agentToken, for `earshot pair` CLI)
        if method == "POST" && rawPath == "/v1/pair/token" {
            guard isAuthorizedAgent(headers, connection: connection) else {
                rejectAuth(connection: connection, message: "Unauthorized (local agent token required)")
                return
            }
            let rec = pairingManager.issueToken()
            let host = NetworkAddressHelper.localWiFiIPv4() ?? "127.0.0.1"
            let url = PairingClaimCrypto.oneTimePairingURL(token: rec.token, host: host, port: port)
            struct PairTokenResp: Encodable {
                let token: String
                let expiresAt: Date
                let url: String
            }
            sendJSON(PairTokenResp(token: rec.token, expiresAt: rec.expiresAt, url: url), status: "200 OK", on: connection)
            return
        }

        // S2: Authenticated 1-for-1 Browser Handoff (`POST /v1/pair/handoff`):
        // Replaces the requesting device on claim, inherits its approval ceiling (never higher),
        // and rejects concurrent double-handoffs with 409 Conflict.
        if method == "POST" && rawPath == "/v1/pair/handoff" {
            let outcome = authenticatePhoneOrAgentLocked(method: method, fullTarget: fullTarget, rawPath: rawPath, headers: headers, body: body, connection: connection)
            switch outcome {
            case .phone(let auth):
                let now = Date()
                if let active = pendingHandoffTransfer, active.expiresAt > now {
                    sendAuthedJSON(["error": "handoff_in_progress"], auth: auth, headers: headers, statusCode: 409, statusText: "409 Conflict", on: connection)
                    return
                }
                guard let sourceID = auth.deviceID, !sourceID.isEmpty,
                      let sourceRec = deviceRegistry.device(for: sourceID, now: now) else {
                    sendAuthedJSON(["error": "device_required"], auth: auth, headers: headers, statusCode: 403, statusText: "403 Forbidden", on: connection)
                    return
                }
                let record = pairingManager.issueToken()
                pendingHandoffTransfer = (
                    token: record.token,
                    sourceDeviceID: sourceID,
                    sourceDeviceName: sourceRec.name,
                    sourceCeiling: sourceRec.approvalCeiling,
                    expiresAt: record.expiresAt
                )
                sendAuthedJSON(["token": record.token], auth: auth, headers: headers, statusCode: 200, statusText: "200 OK", on: connection)
            default:
                sendAuthFailure(outcome, on: connection)
            }
            return
        }

        // Part B1: Phone One-Time Pairing Claim (`POST /v1/pair/claim`, X25519 ephemeral wrap, 60s Mac on-screen gate)
        if method == "POST" && rawPath == "/v1/pair/claim" {
            let ip = remoteIP(connection)
            if rateLimiter.isRateLimited(ip: ip) {
                sendText("Too Many Requests", status: "429 Too Many Requests", on: connection)
                return
            }
            guard let req = try? decoder.decode(PairingClaimRequestPayload.self, from: body) else {
                _ = rateLimiter.recordFailure(ip: ip)
                sendJSON(["error": "invalid_payload"], status: "400 Bad Request", on: connection)
                return
            }
            switch pairingManager.beginClaim(
                token: req.token,
                deviceName: req.deviceName,
                platform: req.platform,
                ephemeralPubKeyBase64: req.ephemeralPubKeyBase64
            ) {
            case .invalidOrExpired:
                _ = rateLimiter.recordFailure(ip: ip)
                sendJSON(["error": "invalid_or_expired_token"], status: "401 Unauthorized", on: connection)
                return
            case .alreadyClaimed:
                sendJSON(["error": "already_claimed"], status: "409 Conflict", on: connection)
                return
            case .invalidPublicKey:
                sendJSON(["error": "invalid_public_key"], status: "400 Bad Request", on: connection)
                return
            case .pending(let claim):
                rateLimiter.reset(ip: ip)
                let claimID = claim.id
                let timeoutWork = DispatchWorkItem { [weak self] in
                    self?.resolvePairingClaimLocked(id: claimID, allow: false)
                }
                pendingPairingClaimConnection = (claimID: claimID, connection: connection, timer: timeoutWork)
                if let transfer = pendingHandoffTransfer,
                   transfer.expiresAt > Date(),
                   BridgeSecurity.constantTimeEquals(transfer.token, req.token) {
                    pendingHandoffTransfer = nil
                    // S2: Replace the source device 1-for-1 and inherit its ceiling (never higher)
                    deviceRegistry.remove(deviceID: transfer.sourceDeviceID)
                    forwardSecrecyStore.revokeDevice(transfer.sourceDeviceID)
                    resolvePairingClaimLocked(id: claimID, allow: true, inheritedCeiling: transfer.sourceCeiling)
                    onEvent?(.handoffCompleted(deviceName: transfer.sourceDeviceName, target: claim.deviceName))
                    return
                }
                queue.asyncAfter(deadline: .now() + pairingClaimTimeoutSeconds, execute: timeoutWork)
                onEvent?(.pairingClaimRequested(claim))
                return
            }
        }

        // Earshot 1.5: Phone-safe Mac awareness events (`GET /v1/mac-events`, same auth as approvals, zero paths/IDs/repos)
        if method == "GET" && rawPath == "/v1/mac-events" {
            let outcome = authenticatePhoneOrAgentLocked(method: method, fullTarget: fullTarget, rawPath: rawPath, headers: headers, body: body, connection: connection)
            let events = macEventsProvider?() ?? []
            switch outcome {
            case .phone(let auth):
                sendAuthedJSON(["events": events], auth: auth, headers: headers, statusCode: 200, statusText: "200 OK", on: connection)
            case .localAgent:
                sendJSON(["events": events], status: "200 OK", on: connection)
            default:
                sendAuthFailure(outcome, on: connection)
            }
            return
        }

        // Earshot 1.4: Local-only Claude statusline ingestion (`POST /v1/usage`, strictly loopback + agentToken)
        if method == "POST" && rawPath == "/v1/usage" {
            guard isAuthorizedAgent(headers, connection: connection) else {
                rejectAuth(connection: connection, message: "Unauthorized (local agent token required)")
                return
            }
            if let snap = try? decoder.decode(ClaudeStatuslineSnapshot.self, from: body) {
                onClaudeUsageReceived?(snap)
                emitSnapshot()
                sendJSON(["ok": true], status: "200 OK", on: connection)
            } else {
                sendJSON(["error": "invalid_usage_payload"], status: "400 Bad Request", on: connection)
            }
            return
        }

        // Part M: "After the meeting" endpoints (`POST /v1/meeting/ended`, `/start`, `/dismiss`)
        if method == "POST" && rawPath == "/v1/meeting/ended" {
            let outcome = authenticatePhoneOrAgentLocked(method: method, fullTarget: fullTarget, rawPath: rawPath, headers: headers, body: body, connection: connection)
            switch outcome {
            case .phone(let auth):
                onMeetingEndedRequested?()
                sendAuthedJSON(["ok": true], auth: auth, headers: headers, statusCode: 200, statusText: "200 OK", on: connection)
            case .localAgent:
                onMeetingEndedRequested?()
                sendJSON(["ok": true], status: "200 OK", on: connection)
            default:
                sendAuthFailure(outcome, on: connection)
            }
            return
        }

        if method == "POST" && rawPath == "/v1/meeting/start" {
            let outcome = authenticatePhoneOrAgentLocked(method: method, fullTarget: fullTarget, rawPath: rawPath, headers: headers, body: body, connection: connection)
            switch outcome {
            case .phone(let auth):
                // M4 + S1: Web app is Safe-only and read-only for meeting tasks — Start requires Mac or Android app.
                if auth.effectiveChannel != "app" {
                    sendAuthedJSON(["error": "needs_screen"], auth: auth, headers: headers, statusCode: 403, statusText: "403 Forbidden", on: connection)
                    return
                }
                let plain = decryptRequestBody(body: body, auth: auth, headers: headers) ?? body
                let repo = (try? JSONSerialization.jsonObject(with: plain) as? [String: Any])?["repoPath"] as? String
                onMeetingStartRequested?(repo)
                sendAuthedJSON(["ok": true], auth: auth, headers: headers, statusCode: 200, statusText: "200 OK", on: connection)
            case .localAgent:
                let repo = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["repoPath"] as? String
                onMeetingStartRequested?(repo)
                sendJSON(["ok": true], status: "200 OK", on: connection)
            default:
                sendAuthFailure(outcome, on: connection)
            }
            return
        }

        if method == "POST" && rawPath == "/v1/meeting/dismiss" {
            let outcome = authenticatePhoneOrAgentLocked(method: method, fullTarget: fullTarget, rawPath: rawPath, headers: headers, body: body, connection: connection)
            switch outcome {
            case .phone(let auth):
                onMeetingDismissRequested?()
                sendAuthedJSON(["ok": true], auth: auth, headers: headers, statusCode: 200, statusText: "200 OK", on: connection)
            case .localAgent:
                onMeetingDismissRequested?()
                sendJSON(["ok": true], status: "200 OK", on: connection)
            default:
                sendAuthFailure(outcome, on: connection)
            }
            return
        }

        // Phone + Local State (S1/S2 v2 E2EE + proof, or loopback agentToken)
        if method == "GET" && rawPath == "/v1/state" {
            let outcome = authenticatePhoneOrAgentLocked(method: method, fullTarget: fullTarget, rawPath: rawPath, headers: headers, body: body, connection: connection)
            switch outcome {
            case .phone(let auth):
                sendAuthedJSON(buildSnapshotLocked(for: auth), auth: auth, headers: headers, statusCode: 200, statusText: "200 OK", on: connection)
            case .localAgent:
                sendJSON(buildSnapshotLocked(for: nil), status: "200 OK", on: connection)
            default:
                sendAuthFailure(outcome, on: connection)
            }
            return
        }

        // Instant Local "Push" Long-Poll (`GET /v1/wait?since=<rev>`, S1 proof even on 204!)
        if method == "GET" && rawPath == "/v1/wait" {
            let outcome = authenticatePhoneOrAgentLocked(method: method, fullTarget: fullTarget, rawPath: rawPath, headers: headers, body: body, connection: connection)
            let phoneAuth: PhoneAuthContext?
            switch outcome {
            case .phone(let auth): phoneAuth = auth
            case .localAgent: phoneAuth = nil
            default:
                sendAuthFailure(outcome, on: connection)
                return
            }
            let sinceRev = parseQueryUInt64(queryString, key: "since")
            if sinceRev == nil || sinceRev! < revision {
                let snap = buildSnapshotLocked(for: phoneAuth)
                if let phoneAuth {
                    sendAuthedJSON(snap, auth: phoneAuth, headers: headers, statusCode: 200, statusText: "200 OK", on: connection)
                } else {
                    sendJSON(snap, status: "200 OK", on: connection)
                }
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
                    self.sendNoContent(auth: w.auth, on: w.connection)
                }
            }
            stateWaiters.append((id: waiterID, ip: ip, auth: phoneAuth, connection: connection, timer: timer))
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

        // Dual-device phone media status (S1/S2 v2 E2EE + proof)
        if method == "POST" && rawPath == "/v1/phone/media" {
            let outcome = authenticatePhoneOrAgentLocked(method: method, fullTarget: fullTarget, rawPath: rawPath, headers: headers, body: body, connection: connection)
            guard case .phone(let auth) = outcome else {
                sendAuthFailure(outcome, on: connection)
                return
            }
            let plainBody = decryptRequestBody(body: body, auth: auth, headers: headers)
            if let plainBody, let payload = try? decoder.decode(PhoneMediaPayload.self, from: plainBody) {
                pendingPhoneMediaCommand = nil
                phoneMediaHandler?(payload)
                sendAuthedJSON(["ok": true], auth: auth, headers: headers, statusCode: 200, statusText: "200 OK", on: connection)
            } else {
                sendText("Invalid JSON or Ciphertext", status: "400 Bad Request", on: connection)
            }
            return
        }

        // S6: Cross-platform encrypted Handoff (10/min rate limit, 10m expiry, NEVER auto-copies on Mac)
        if method == "POST" && rawPath == "/v1/handoff" {
            let outcome = authenticatePhoneOrAgentLocked(method: method, fullTarget: fullTarget, rawPath: rawPath, headers: headers, body: body, connection: connection)
            guard case .phone(let auth) = outcome else {
                sendAuthFailure(outcome, on: connection)
                return
            }
            guard handoffGuard.allowIncoming() else {
                sendText("Handoff rate limit (10/min)", status: "429 Too Many Requests", on: connection)
                return
            }
            let plainBody = decryptRequestBody(body: body, auth: auth, headers: headers)
            if let plainBody, let payload = try? decoder.decode(HandoffPayload.self, from: plainBody) {
                let item = IncomingHandoffItem(id: payload.id, text: payload.text, from: payload.from)
                onEvent?(.handoffReceived(item))
                handoffReceivedHandler?(payload)
                sendAuthedJSON(["ok": true], auth: auth, headers: headers, statusCode: 200, statusText: "200 OK", on: connection)
            } else {
                sendText("Invalid Handoff Payload", status: "400 Bad Request", on: connection)
            }
            return
        }

        if method == "GET" && rawPath == "/v1/handoff" {
            let outcome = authenticatePhoneOrAgentLocked(method: method, fullTarget: fullTarget, rawPath: rawPath, headers: headers, body: body, connection: connection)
            guard case .phone(let auth) = outcome else {
                sendAuthFailure(outcome, on: connection)
                return
            }
            if let item = latestMacToPhoneHandoff, !item.isExpired() {
                sendAuthedJSON(item, auth: auth, headers: headers, statusCode: 200, statusText: "200 OK", on: connection)
            } else {
                latestMacToPhoneHandoff = nil
                sendNoContent(auth: auth, on: connection)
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
            let outcome = authenticatePhoneOrAgentLocked(method: method, fullTarget: fullTarget, rawPath: rawPath, headers: headers, body: body, connection: connection)
            let phoneAuth: PhoneAuthContext?
            switch outcome {
            case .phone(let auth): phoneAuth = auth
            case .localAgent: phoneAuth = nil
            default:
                sendAuthFailure(outcome, on: connection)
                return
            }
            guard let plain = (phoneAuth.map { decryptRequestBody(body: body, auth: $0, headers: headers) } ?? body),
                  let req = try? decoder.decode(SnoozeRequestPayload.self, from: plain) else {
                sendText("Invalid snooze payload", status: "400 Bad Request", on: connection)
                return
            }
            snoozeHandler?(max(0, req.minutes))
            if let phoneAuth {
                sendAuthedJSON(SnoozeResponse(ok: true, minutes: max(0, req.minutes)), auth: phoneAuth, headers: headers, statusCode: 200, statusText: "200 OK", on: connection)
            } else {
                sendJSON(SnoozeResponse(ok: true, minutes: max(0, req.minutes)), status: "200 OK", on: connection)
            }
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

        // Build 1.2: Ephemeral X25519 Forward-Secret Session Handshake (phone-authenticated)
        if method == "POST" && rawPath == "/v1/session/handshake" {
            let authOutcome = authenticatePhoneOrAgentLocked(method: method, fullTarget: fullTarget, rawPath: rawPath, headers: headers, body: body, connection: connection)
            guard case .phone(let auth) = authOutcome else {
                sendAuthFailure(authOutcome, on: connection)
                return
            }
            guard let plainBody = decryptRequestBody(body: body, auth: auth, headers: headers),
                  let req = try? decoder.decode(SessionHandshakeRequest.self, from: plainBody),
                  let result = try? forwardSecrecyStore.establishSession(
                      deviceID: auth.deviceID ?? "shared",
                      clientEphemeralPubKeyBase64: req.clientEphemeralPubKeyBase64
                  ) else {
                sendAuthedJSON(["error": "invalid_handshake"], auth: auth, headers: headers, statusCode: 400, statusText: "Bad Request", on: connection)
                return
            }
            sendAuthedJSON(result.response, auth: auth, headers: headers, statusCode: 200, statusText: "OK", on: connection)
            return
        }

        // Build 1.1: Mobile 1-Click "Always Allow (Safe)" policy learning (phone-authenticated; Safe-only)
        if method == "POST" && rawPath == "/v1/policies/allow-safe" {
            let authOutcome = authenticatePhoneOrAgentLocked(method: method, fullTarget: fullTarget, rawPath: rawPath, headers: headers, body: body, connection: connection)
            guard case .phone(let auth) = authOutcome else {
                sendAuthFailure(authOutcome, on: connection)
                return
            }
            guard let plainBody = decryptRequestBody(body: body, auth: auth, headers: headers),
                  let obj = (try? JSONSerialization.jsonObject(with: plainBody)) as? [String: Any],
                  let approvalID = obj["approvalID"] as? String,
                  let pending = pendingApprovals.first(where: { $0.id == approvalID }) else {
                sendAuthedJSON(["error": "approval_not_found"], auth: auth, headers: headers, statusCode: 404, statusText: "Not Found", on: connection)
                return
            }
            guard let rule = policyEngine.addSafeAlwaysAllowRule(
                harnessName: pending.agentName,
                toolName: pending.toolName,
                command: pending.rawCommand
            ) else {
                sendAuthedJSON(["error": "safe_only"], auth: auth, headers: headers, statusCode: 403, statusText: "Forbidden", on: connection)
                return
            }
            let pid = pending.id
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.resolveApproval(id: pid, resolution: .allow, steerMessage: nil, decidedBy: "phone:policy")
            }
            sendAuthedJSON(["status": "ok", "ruleLabel": rule.label], auth: auth, headers: headers, statusCode: 200, statusText: "OK", on: connection)
            return
        }

        // Layer 3: External / Cloud Agent Webhook Bridge (Devin, Copilot Coding Agent, Custom)
        if method == "POST" && rawPath == "/v1/approvals/external" {
            let authHeader = headers["authorization"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let supplied = authHeader.hasPrefix("Bearer ") ? String(authHeader.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines) : ""
            guard !supplied.isEmpty, BridgeSecurity.constantTimeEquals(supplied, externalWebhookToken) else {
                rejectAuth(connection: connection, message: "Unauthorized (external webhook token required)")
                return
            }
            guard let req = try? decoder.decode(ExternalApprovalWebhookPayload.self, from: body) else {
                sendText("Invalid external approval payload", status: "400 Bad Request", on: connection)
                return
            }
            let tool = (req.toolName?.isEmpty == false) ? req.toolName! : "ExternalAction"
            let repo = (req.repo?.isEmpty == false) ? req.repo! : "cloud"
            let sid = (req.sessionID?.isEmpty == false) ? req.sessionID! : "ext-\(req.harness.lowercased())"
            let assessment = RiskClassifier.classify(toolName: tool, command: req.command)
            let policyResult = policyEngine.evaluate(
                harnessName: req.harness,
                toolName: tool,
                command: req.command,
                filePath: req.filePath,
                mcpServer: nil
            )
            if policyResult.action == .autoAllow || policyResult.action == .passthrough {
                let dec = ApprovalDecision(approvalID: UUID().uuidString, resolution: .allow, steerMessage: nil, decidedBy: "policy:\(policyResult.matchedRuleLabel)")
                sendJSON(dec, status: "200 OK", on: connection)
                return
            }
            if policyResult.action == .deny {
                let dec = ApprovalDecision(approvalID: UUID().uuidString, resolution: .deny, steerMessage: "Blocked by Earshot policy: \(policyResult.matchedRuleLabel)", decidedBy: "policy:\(policyResult.matchedRuleLabel)")
                sendJSON(dec, status: "200 OK", on: connection)
                return
            }
            let number = nextApprovalNumber
            nextApprovalNumber += 1
            let summary = CommandHumanizer.humanize(
                agentName: req.harness,
                repoName: repo,
                toolName: tool,
                command: req.command,
                risk: policyResult.effectiveTier,
                approveGesturePhrase: self.approveGesturePhrase,
                approvalNumber: number
            )
            let approval = PendingApproval(
                shortNumber: number,
                sessionID: sid,
                agentName: req.harness,
                repoName: repo,
                repoPath: repo,
                toolName: tool,
                rawCommand: req.command,
                humanizedSummary: summary,
                riskTier: policyResult.effectiveTier,
                riskReason: assessment.reason,
                diffPreview: req.diffPreview,
                matchedRule: policyResult.matchedRuleLabel
            )
            pendingApprovals.append(approval)
            upsertSession(id: sid, agentName: req.harness, repoName: repo, status: .waitingApproval, summary: summary)
            emitSnapshot()
            onEvent?(.approvalRequested(approval))

            if req.blocking == false {
                sendJSON(["status": "queued", "approvalID": approval.id], status: "202 Accepted", on: connection)
                return
            }
            waitingConnections[approval.id] = connection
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

            // Per-harness granular policy engine (evaluated before gating; strictly preserves Elevated/Critical safety floor)
            let policyResult = policyEngine.evaluate(
                harnessName: req.agentName,
                toolName: req.toolName,
                command: req.command,
                filePath: req.filePath,
                mcpServer: req.mcpServer,
                repoPath: req.repoPath
            )

            if policyResult.action == .passthrough || policyResult.action == .autoAllow {
                let decision = ApprovalDecision(
                    approvalID: UUID().uuidString,
                    resolution: policyResult.action == .autoAllow ? .allow : .passthrough,
                    steerMessage: nil,
                    decidedBy: "policy:\(policyResult.matchedRuleLabel)"
                )
                let activity = CommandHumanizer.shortActivity(toolName: req.toolName, command: req.command)
                upsertSession(id: req.sessionID, agentName: req.agentName, repoName: req.repoName, status: .running, summary: activity)
                emitSnapshot()
                sendJSON(decision, status: "200 OK", on: connection)
                return
            }

            if policyResult.action == .deny {
                let decision = ApprovalDecision(
                    approvalID: UUID().uuidString,
                    resolution: .deny,
                    steerMessage: "Blocked by Earshot policy: \(policyResult.matchedRuleLabel)",
                    decidedBy: "policy:\(policyResult.matchedRuleLabel)"
                )
                let activity = CommandHumanizer.shortActivity(toolName: req.toolName, command: req.command)
                upsertSession(id: req.sessionID, agentName: req.agentName, repoName: req.repoName, status: .running, summary: activity)
                emitSnapshot()
                sendJSON(decision, status: "200 OK", on: connection)
                return
            }

            let effectiveTier = policyResult.effectiveTier

            // Tester Fix #3: Gate ONLY terminal CLI sessions by default; non-CLI apps (T3 Code, Moshi, SDK)
            // and `bypassPermissions` sessions always get `.passthrough` unless user explicitly opts in.
            let shouldGate = HookScopePolicy.shouldGate(
                entrypoint: req.entrypoint,
                permissionMode: req.permissionMode,
                guardMode: self.guardMode,
                riskTier: effectiveTier,
                allowOtherClaudeApps: self.allowOtherClaudeApps
            )

            if !shouldGate {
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

            // Explicitly user-whitelisted via Always Allow (scoped by entrypoint + repoPath so T3/other apps never inherit CLI allows!)
            let entryScope = (req.entrypoint?.isEmpty == false) ? req.entrypoint!.lowercased() : "cli"
            let repoKey = "\(entryScope)|" + ((req.repoPath?.isEmpty == false) ? req.repoPath! : req.repoName)
            if (effectiveTier == .safe || effectiveTier == .standard),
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
                risk: effectiveTier,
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
                riskTier: effectiveTier,
                riskReason: assessment.reason,
                diffPreview: req.diffPreview,
                terminalApp: req.terminalApp,
                terminalBundleID: req.terminalBundleID,
                sessionPID: req.sessionPID,
                matchedRule: policyResult.matchedRuleLabel,
                mcpServer: req.mcpServer
            )
            upsertSession(
                id: req.sessionID,
                agentName: req.agentName,
                repoName: req.repoName,
                repoPath: req.repoPath,
                status: .waitingApproval,
                summary: summary,
                terminalApp: req.terminalApp,
                terminalBundleID: req.terminalBundleID,
                sessionPID: req.sessionPID
            )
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
            if currentPresence == .afk {
                webPush.notifySubscribers(
                    title: "\(approval.agentName) · \(approval.repoName)",
                    body: "[\(approval.riskTier.displayBadge)] \(approval.humanizedSummary)",
                    tag: "pilot-approval-\(approval.id)",
                    approvalID: approval.id,
                    riskTier: approval.riskTier.rawValue
                )
            }
            return
        }

        // Phone / Remote Approval Decision (S1/S2 v2 E2EE + S3 channel + S7 shown digest!)
        if method == "POST" && rawPath.hasPrefix("/v1/approvals/") && rawPath.hasSuffix("/decide") {
            let outcome = authenticatePhoneOrAgentLocked(method: method, fullTarget: fullTarget, rawPath: rawPath, headers: headers, body: body, connection: connection)
            let phoneAuth: PhoneAuthContext?
            switch outcome {
            case .phone(let auth): phoneAuth = auth
            case .localAgent: phoneAuth = nil
            default:
                sendAuthFailure(outcome, on: connection)
                return
            }
            let trimmed = rawPath
                .replacingOccurrences(of: "/v1/approvals/", with: "")
                .replacingOccurrences(of: "/decide", with: "")
            guard let plain = (phoneAuth.map { decryptRequestBody(body: body, auth: $0, headers: headers) } ?? body),
                  let payload = try? decoder.decode(RemoteDecisionPayload.self, from: plain) else {
                sendText("Invalid decision payload", status: "400 Bad Request", on: connection)
                return
            }
            let channel = phoneAuth?.effectiveChannel ?? ApprovalChannelPolicy.normalizedChannel(headers["x-pilot-channel"])
            if let target = pendingApprovals.first(where: { $0.id == trimmed }) {
                // S7: Verify `shown` digest matches what the server holds for this approval (including diffPreview when present)
                let expectedShown = BridgeV2Crypto.shownDigest(
                    riskTier: target.riskTier,
                    humanizedSummary: target.humanizedSummary,
                    rawCommand: target.rawCommand,
                    diffPreview: target.diffPreview
                )
                let expectedLegacyNoDiff = BridgeV2Crypto.shownDigest(
                    riskTier: target.riskTier,
                    humanizedSummary: target.humanizedSummary,
                    rawCommand: target.rawCommand
                )
                if let providedShown = payload.shown {
                    let matchesFull = BridgeSecurity.constantTimeEquals(providedShown.lowercased(), expectedShown)
                    let matchesLegacy = (target.diffPreview == nil) && BridgeSecurity.constantTimeEquals(providedShown.lowercased(), expectedLegacyNoDiff)
                    if !matchesFull && !matchesLegacy {
                        if let phoneAuth {
                            sendAuthedJSON(["error": "changed"], auth: phoneAuth, headers: headers, statusCode: 409, statusText: "409 Conflict", on: connection)
                        } else {
                            sendJSON(["error": "changed"], status: "409 Conflict", on: connection)
                        }
                        return
                    }
                } else if phoneAuth?.isV2 == true {
                    sendAuthedJSON(["error": "changed"], auth: phoneAuth!, headers: headers, statusCode: 409, statusText: "409 Conflict", on: connection)
                    return
                }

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
                    if let phoneAuth {
                        sendAuthedJSON(["error": "needs_screen"], auth: phoneAuth, headers: headers, statusCode: 403, statusText: "403 Forbidden", on: connection)
                    } else {
                        sendJSON(["error": "needs_screen"], status: "403 Forbidden", on: connection)
                    }
                    return
                }
            }
            resolveApproval(
                id: trimmed,
                resolution: payload.resolution,
                steerMessage: payload.steerMessage,
                decidedBy: payload.decidedBy ?? channel
            )
            if let phoneAuth {
                sendAuthedJSON(["ok": true], auth: phoneAuth, headers: headers, statusCode: 200, statusText: "200 OK", on: connection)
            } else {
                sendJSON(["ok": true], status: "200 OK", on: connection)
            }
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
                let existingTurnStart = sessions[req.sessionID]?.updatedAt ?? sessions[req.sessionID]?.startedAt ?? Date()
                let duration = req.durationSeconds ?? max(0, Date().timeIntervalSince(existingTurnStart))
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

        // Per-Session Queued Steering Inbox (`POST /v1/inbox` from Phone or Mac/CLI; `GET /v1/inbox/pop` from local hook/MCP)
        if method == "POST" && rawPath == "/v1/inbox" {
            let outcome = authenticatePhoneOrAgentLocked(method: method, fullTarget: fullTarget, rawPath: rawPath, headers: headers, body: body, connection: connection)
            let phoneAuth: PhoneAuthContext?
            switch outcome {
            case .phone(let auth): phoneAuth = auth
            case .localAgent: phoneAuth = nil
            default:
                sendAuthFailure(outcome, on: connection)
                return
            }
            guard let plain = (phoneAuth.map { decryptRequestBody(body: body, auth: $0, headers: headers) } ?? body),
                  let payload = try? decoder.decode(InboxEnqueuePayload.self, from: plain),
                  let item = inboxStore.enqueue(
                      sessionID: payload.sessionID,
                      repoName: payload.repoName,
                      text: payload.text,
                      from: payload.from ?? (phoneAuth != nil ? "phone" : "mac")
                  ) else {
                sendText("Invalid inbox payload", status: "400 Bad Request", on: connection)
                return
            }
            emitSnapshot()
            if let phoneAuth {
                sendAuthedJSON(item, auth: phoneAuth, headers: headers, statusCode: 200, statusText: "200 OK", on: connection)
            } else {
                sendJSON(item, status: "200 OK", on: connection)
            }
            return
        }

        if method == "GET" && rawPath == "/v1/inbox/pop" {
            guard isAuthorizedAgent(headers, connection: connection) else {
                rejectAuth(connection: connection, message: "Unauthorized (local agent token required)")
                return
            }
            let sessionID = parseQueryString(queryString, key: "session_id")
            let repoName = parseQueryString(queryString, key: "repo")
            let items = inboxStore.popMatching(sessionID: sessionID, repoName: repoName)
            if !items.isEmpty { emitSnapshot() }
            sendJSON(items, status: "200 OK", on: connection)
            return
        }

        // Part 3: Web Push VAPID Public Key & Subscription Management (RFC 8030 / RFC 8291)
        if method == "GET" && rawPath == "/v1/push/vapid-key" {
            let outcome = authenticatePhoneOrAgentLocked(method: method, fullTarget: fullTarget, rawPath: rawPath, headers: headers, body: body, connection: connection)
            switch outcome {
            case .phone(let auth):
                sendAuthedJSON(["publicKey": webPush.publicKeyBase64URL], auth: auth, headers: headers, statusCode: 200, statusText: "200 OK", on: connection)
            case .localAgent:
                sendJSON(["publicKey": webPush.publicKeyBase64URL], status: "200 OK", on: connection)
            default:
                sendAuthFailure(outcome, on: connection)
            }
            return
        }

        if method == "POST" && rawPath == "/v1/push/subscribe" {
            let outcome = authenticatePhoneOrAgentLocked(method: method, fullTarget: fullTarget, rawPath: rawPath, headers: headers, body: body, connection: connection)
            let phoneAuth: PhoneAuthContext?
            switch outcome {
            case .phone(let auth): phoneAuth = auth
            case .localAgent: phoneAuth = nil
            default:
                sendAuthFailure(outcome, on: connection)
                return
            }
            guard let plain = (phoneAuth.map { decryptRequestBody(body: body, auth: $0, headers: headers) } ?? body),
                  let sub = try? decoder.decode(WebPushSubscription.self, from: plain),
                  webPush.upsertSubscription(sub) else {
                sendText("Invalid or disallowed Web Push subscription", status: "400 Bad Request", on: connection)
                return
            }
            emitSnapshot()
            if let phoneAuth {
                sendAuthedJSON(["ok": true], auth: phoneAuth, headers: headers, statusCode: 200, statusText: "200 OK", on: connection)
            } else {
                sendJSON(["ok": true], status: "200 OK", on: connection)
            }
            return
        }

        if method == "DELETE" && rawPath == "/v1/push/subscribe" {
            let outcome = authenticatePhoneOrAgentLocked(method: method, fullTarget: fullTarget, rawPath: rawPath, headers: headers, body: body, connection: connection)
            let phoneAuth: PhoneAuthContext?
            switch outcome {
            case .phone(let auth): phoneAuth = auth
            case .localAgent: phoneAuth = nil
            default:
                sendAuthFailure(outcome, on: connection)
                return
            }
            if let plain = (phoneAuth.map { decryptRequestBody(body: body, auth: $0, headers: headers) } ?? body),
               let payload = try? decoder.decode(PushUnsubscribePayload.self, from: plain) {
                webPush.removeSubscription(endpoint: payload.endpoint)
                emitSnapshot()
            }
            if let phoneAuth {
                sendAuthedJSON(["ok": true], auth: phoneAuth, headers: headers, statusCode: 200, statusText: "200 OK", on: connection)
            } else {
                sendJSON(["ok": true], status: "200 OK", on: connection)
            }
            return
        }

        // Part 3: iOS Shortcuts Scoped Endpoints (`Authorization: Bearer nps_...`, Safe-only channel!)
        if method == "POST" && (rawPath == "/v1/shortcuts/approve-safe" || rawPath == "/v1/shortcuts/handoff") {
            guard ShortcutTokenStore.verify(headers["authorization"], expected: shortcutToken) else {
                rejectAuth(connection: connection, message: "Invalid shortcut token")
                return
            }
            if rawPath == "/v1/shortcuts/approve-safe" {
                guard let current = pendingApprovals.first else {
                    sendJSON(ApproveSafeResponse(ok: true, approved: 0), status: "200 OK", on: connection)
                    return
                }
                guard ApprovalChannelPolicy.isAllowed(channel: "shortcut", resolution: .allow, riskTier: current.riskTier, isCurrentApproval: true) else {
                    sendJSON(["error": "needs_screen"], status: "403 Forbidden", on: connection)
                    return
                }
                resolveApproval(id: current.id, resolution: .allow, decidedBy: "shortcut")
                sendJSON(ApproveSafeResponse(ok: true, approved: 1), status: "200 OK", on: connection)
                return
            } else {
                guard handoffGuard.allowIncoming() else {
                    sendText("Handoff rate limit (10/min)", status: "429 Too Many Requests", on: connection)
                    return
                }
                let text: String = {
                    if let obj = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
                       let t = obj["text"] as? String { return t }
                    return String(data: body, encoding: .utf8) ?? ""
                }()
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    sendText("Empty handoff", status: "400 Bad Request", on: connection)
                    return
                }
                let payload = HandoffPayload(text: text, from: "iphone-shortcut")
                let item = IncomingHandoffItem(id: payload.id, text: payload.text, from: payload.from)
                onEvent?(.handoffReceived(item))
                handoffReceivedHandler?(payload)
                sendJSON(["ok": true], status: "200 OK", on: connection)
                return
            }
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
        let rootFiles: Set<String> = ["index.html", "app.js", "styles.css", "manifest.json", "sw.js", "brand.js", "pair-v3.js"]
        if rootFiles.contains(relative) { return true }
        if relative == "android/dist/Earshot.apk"
            || relative == "android/dist/NothingPilot.apk"
            || relative == "android/dist/latest.json"
        {
            return true
        }
        for apkPrefix in ["android/dist/Earshot-", "android/dist/NothingPilot-"] {
            if relative.hasPrefix(apkPrefix) && relative.hasSuffix(".apk") {
                let start = relative.index(relative.startIndex, offsetBy: apkPrefix.count)
                let end = relative.index(relative.endIndex, offsetBy: -".apk".count)
                if start < end {
                    let version = relative[start..<end]
                    let allowed = CharacterSet(charactersIn: "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz._-")
                    if version.unicodeScalars.allSatisfy({ allowed.contains($0) }) {
                        return true
                    }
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
        } else if safeRelative == "sw.js" {
            extraHeaders = "Cache-Control: no-cache\r\nService-Worker-Allowed: /\r\n"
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
        repoPath: String? = nil,
        status: AgentSessionStatus,
        summary: String,
        incrementCompleted: Bool = false,
        terminalApp: String? = nil,
        terminalBundleID: String? = nil,
        sessionPID: Int? = nil
    ) {
        var session = sessions[id] ?? AgentSession(id: id, agentName: agentName, repoName: repoName, repoPath: repoPath)
        session.agentName = agentName
        session.repoName = repoName
        if let repoPath, !repoPath.isEmpty { session.repoPath = repoPath }
        session.status = status
        session.lastSummary = summary
        session.updatedAt = Date()
        if let terminalApp, !terminalApp.isEmpty { session.terminalApp = terminalApp }
        if let terminalBundleID, !terminalBundleID.isEmpty { session.terminalBundleID = terminalBundleID }
        if let sessionPID { session.sessionPID = sessionPID }
        if incrementCompleted { session.completedCount += 1 }
        sessions[id] = session
    }

    private func emitSnapshot() {
        revision += 1
        let snapshot = buildSnapshotLocked(for: nil)
        if !stateWaiters.isEmpty {
            let waiters = stateWaiters
            stateWaiters.removeAll()
            for w in waiters {
                w.timer.cancel()
                if let auth = w.auth {
                    sendAuthedJSON(buildSnapshotLocked(for: auth), auth: auth, headers: [:], statusCode: 200, statusText: "200 OK", on: w.connection)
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

    private func parseQueryString(_ query: String, key: String) -> String? {
        for pair in query.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            if kv.count == 2 && kv[0] == key {
                return String(kv[1]).removingPercentEncoding ?? String(kv[1])
            }
        }
        return nil
    }

    private func decryptRequestBody(body: Data, auth: PhoneAuthContext, headers: [String: String]) -> Data? {
        if auth.isV2 {
            if body.isEmpty { return body }
            guard let b64 = String(data: body, encoding: .utf8) else { return nil }
            return try? BridgeV2Crypto.decryptBase64(b64, schedule: auth.schedule)
        }
        return decryptBodyIfNeeded(body: body, headers: headers)
    }

    private func sendNoContent(auth: PhoneAuthContext? = nil, on connection: NWConnection) {
        var extra = ""
        if let auth, auth.isV2 {
            let proof = BridgeV2Crypto.macProof(schedule: auth.schedule, nonce: auth.nonce, statusCode: 204, responseBody: Data())
            extra = "X-Pilot-Proto: 2\r\nX-Pilot-Proof: \(proof)\r\n"
        }
        let header = "HTTP/1.1 204 No Content\r\n\(extra)Content-Length: 0\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(header.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }

    /// S1 + S2: Every v2 reply is encrypted with `k_enc` AND carries `X-Pilot-Proof` signed with `k_mac_proof`.
    private func sendAuthedJSON<T: Encodable>(
        _ value: T,
        auth: PhoneAuthContext,
        headers: [String: String],
        statusCode: Int,
        statusText: String,
        on connection: NWConnection
    ) {
        if auth.isV2 {
            let plain = (try? encoder.encode(value)) ?? Data("{}".utf8)
            let b64 = (try? BridgeV2Crypto.encryptBase64(plain, schedule: auth.schedule)) ?? ""
            let body = Data(b64.utf8)
            let proof = BridgeV2Crypto.macProof(schedule: auth.schedule, nonce: auth.nonce, statusCode: statusCode, responseBody: body)
            let header = "HTTP/1.1 \(statusText)\r\nContent-Type: text/plain\r\nX-Pilot-Proto: 2\r\nX-Pilot-Enc: 1\r\nX-Pilot-Proof: \(proof)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            var response = Data(header.utf8)
            response.append(body)
            connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
        } else {
            sendEncryptedOrJSON(value, headers: headers, status: statusText, on: connection)
        }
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
