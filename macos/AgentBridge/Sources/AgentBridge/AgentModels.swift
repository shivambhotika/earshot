import Foundation

public enum AgentSessionStatus: String, Codable, Equatable, Sendable {
    case running
    case waitingApproval
    case waitingInput
    case completed
    case errored
    case idle
}

public struct AgentSession: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var agentName: String
    public var repoName: String
    public var status: AgentSessionStatus
    public var lastSummary: String
    public var startedAt: Date
    public var updatedAt: Date
    public var completedCount: Int
    public var approvalCount: Int

    public init(
        id: String,
        agentName: String,
        repoName: String,
        status: AgentSessionStatus = .running,
        lastSummary: String = "",
        startedAt: Date = Date(),
        updatedAt: Date = Date(),
        completedCount: Int = 0,
        approvalCount: Int = 0
    ) {
        self.id = id
        self.agentName = agentName
        self.repoName = repoName
        self.status = status
        self.lastSummary = lastSummary
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.completedCount = completedCount
        self.approvalCount = approvalCount
    }
}

public enum ApprovalResolution: String, Codable, Equatable, Sendable {
    case allow
    case deny
    /// Returned when Nothing Pilot is not gating (Monitor mode / YOLO auto-pass) so the harness's own normal permission flow still applies.
    case passthrough
}

public struct ApprovalDecision: Codable, Equatable, Sendable {
    public let approvalID: String
    public let resolution: ApprovalResolution
    public let steerMessage: String?
    public let decidedBy: String

    public init(
        approvalID: String,
        resolution: ApprovalResolution,
        steerMessage: String? = nil,
        decidedBy: String = "mac"
    ) {
        self.approvalID = approvalID
        self.resolution = resolution
        self.steerMessage = steerMessage
        self.decidedBy = decidedBy
    }
}

public struct PendingApproval: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let shortNumber: Int
    public let sessionID: String
    public let agentName: String
    public let repoName: String
    public let repoPath: String
    public let toolName: String
    public let rawCommand: String
    public let humanizedSummary: String
    public let riskTier: RiskTier
    public let riskReason: String
    public let createdAt: Date

    public init(
        id: String = UUID().uuidString,
        shortNumber: Int = 0,
        sessionID: String,
        agentName: String,
        repoName: String,
        repoPath: String = "",
        toolName: String,
        rawCommand: String,
        humanizedSummary: String,
        riskTier: RiskTier,
        riskReason: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.shortNumber = shortNumber
        self.sessionID = sessionID
        self.agentName = agentName
        self.repoName = repoName
        self.repoPath = repoPath.isEmpty ? repoName : repoPath
        self.toolName = toolName
        self.rawCommand = rawCommand
        self.humanizedSummary = humanizedSummary
        self.riskTier = riskTier
        self.riskReason = riskReason
        self.createdAt = createdAt
    }
}

public struct PairedDeviceInfo: Codable, Equatable, Sendable {
    public let family: String
    public let clientHeader: String?
    public let isAndroidApp: Bool
    public let lastSeenAt: Date

    public init(family: String, clientHeader: String? = nil, isAndroidApp: Bool = false, lastSeenAt: Date = Date()) {
        self.family = family
        self.clientHeader = clientHeader
        self.isAndroidApp = isAndroidApp
        self.lastSeenAt = lastSeenAt
    }
}

public struct PendingQuestion: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let question: String
    public let options: [String]
    public let agentName: String
    public let repoName: String
    public let createdAt: Date
    public let expiresAt: Date
    public let isRisky: Bool

    public init(
        id: String = UUID().uuidString,
        question: String,
        options: [String],
        agentName: String = "CLI",
        repoName: String = "workspace",
        createdAt: Date = Date(),
        expiresAt: Date = Date().addingTimeInterval(60),
        isRisky: Bool = false
    ) {
        self.id = id
        self.question = question
        self.options = options
        self.agentName = agentName
        self.repoName = repoName
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.isRisky = isRisky
    }
}

public struct QuestionAnswer: Codable, Equatable, Sendable {
    public let id: String
    public let choice: String?
    public let timedOut: Bool
    public let answeredBy: String?

    public init(id: String, choice: String?, timedOut: Bool = false, answeredBy: String? = nil) {
        self.id = id
        self.choice = choice
        self.timedOut = timedOut
        self.answeredBy = answeredBy
    }
}

public struct BudsBridgeState: Codable, Equatable, Sendable {
    public let connected: Bool
    public let deviceName: String?
    public let leftBattery: Int?
    public let rightBattery: Int?
    public let caseBattery: Int?
    public let noiseMode: String?
    public let firmware: String?
    public let captureActive: Bool

    public init(
        connected: Bool = false,
        deviceName: String? = nil,
        leftBattery: Int? = nil,
        rightBattery: Int? = nil,
        caseBattery: Int? = nil,
        noiseMode: String? = nil,
        firmware: String? = nil,
        captureActive: Bool = false
    ) {
        self.connected = connected
        self.deviceName = deviceName
        self.leftBattery = leftBattery
        self.rightBattery = rightBattery
        self.caseBattery = caseBattery
        self.noiseMode = noiseMode
        self.firmware = firmware
        self.captureActive = captureActive
    }
}

public struct PilotStatusPayload: Codable, Equatable, Sendable {
    public let bridgeRunning: Bool
    public let port: UInt16
    public let presence: PresenceState
    public let guardMode: GuardMode
    public let muted: Bool
    public let snoozeRemainingMinutes: Int
    public let pendingApprovals: Int
    public let pendingQuestions: Int
    public let sessions: Int
    public let phoneConnected: Bool
    public let phoneFamily: String?
    public let buds: BudsBridgeState
    public let meetingMode: String

    public init(
        bridgeRunning: Bool = true,
        port: UInt16 = 47321,
        presence: PresenceState = .atDesk,
        guardMode: GuardMode = .monitorOnly,
        muted: Bool = false,
        snoozeRemainingMinutes: Int = 0,
        pendingApprovals: Int = 0,
        pendingQuestions: Int = 0,
        sessions: Int = 0,
        phoneConnected: Bool = false,
        phoneFamily: String? = nil,
        buds: BudsBridgeState = BudsBridgeState(),
        meetingMode: String = "FREE"
    ) {
        self.bridgeRunning = bridgeRunning
        self.port = port
        self.presence = presence
        self.guardMode = guardMode
        self.muted = muted
        self.snoozeRemainingMinutes = snoozeRemainingMinutes
        self.pendingApprovals = pendingApprovals
        self.pendingQuestions = pendingQuestions
        self.sessions = sessions
        self.phoneConnected = phoneConnected
        self.phoneFamily = phoneFamily
        self.buds = buds
        self.meetingMode = meetingMode
    }
}

public struct DeviceMigrationOffer: Codable, Equatable, Sendable {
    public let deviceID: String
    public let deviceKeyBase64: String

    public init(deviceID: String, deviceKeyBase64: String) {
        self.deviceID = deviceID
        self.deviceKeyBase64 = deviceKeyBase64
    }
}

public struct AgentBridgeSnapshot: Codable, Equatable, Sendable {
    public var sessions: [AgentSession]
    public var pendingApprovals: [PendingApproval]
    public var pendingQuestions: [PendingQuestion]
    public var presence: PresenceState
    public var lastPairedDevice: PairedDeviceInfo?
    public var revision: UInt64
    public var buds: BudsBridgeState?
    public var snoozeRemainingMinutes: Int
    public var endpoints: [BridgeEndpoint]?
    public var deviceMigration: DeviceMigrationOffer?
    public var networkTrust: String?

    public init(
        sessions: [AgentSession] = [],
        pendingApprovals: [PendingApproval] = [],
        pendingQuestions: [PendingQuestion] = [],
        presence: PresenceState = .atDesk,
        lastPairedDevice: PairedDeviceInfo? = nil,
        revision: UInt64 = 0,
        buds: BudsBridgeState? = nil,
        snoozeRemainingMinutes: Int = 0,
        endpoints: [BridgeEndpoint]? = nil,
        deviceMigration: DeviceMigrationOffer? = nil,
        networkTrust: String? = nil
    ) {
        self.sessions = sessions
        self.pendingApprovals = pendingApprovals
        self.pendingQuestions = pendingQuestions
        self.presence = presence
        self.lastPairedDevice = lastPairedDevice
        self.revision = revision
        self.buds = buds
        self.snoozeRemainingMinutes = snoozeRemainingMinutes
        self.endpoints = endpoints
        self.deviceMigration = deviceMigration
        self.networkTrust = networkTrust
    }
}

public enum AgentBridgeEvent: Sendable {
    case snapshotUpdated(AgentBridgeSnapshot)
    case approvalRequested(PendingApproval)
    case approvalResolved(ApprovalDecision)
    case agentCompleted(agentName: String, repoName: String, summary: String, durationSeconds: TimeInterval)
    case agentErrored(agentName: String, repoName: String, summary: String)
    case phoneConnected(PairedDeviceInfo)
    case questionAsked(PendingQuestion)
    case questionAnswered(QuestionAnswer)
    case cliNotify(text: String, level: String)
    case legacyV1ClientConnected(client: String)
    case handoffReceived(IncomingHandoffItem)
}
