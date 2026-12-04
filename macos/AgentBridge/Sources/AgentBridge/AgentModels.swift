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

public struct AgentBridgeSnapshot: Codable, Equatable, Sendable {
    public var sessions: [AgentSession]
    public var pendingApprovals: [PendingApproval]
    public var presence: PresenceState
    public var lastPairedDevice: PairedDeviceInfo?

    public init(
        sessions: [AgentSession] = [],
        pendingApprovals: [PendingApproval] = [],
        presence: PresenceState = .atDesk,
        lastPairedDevice: PairedDeviceInfo? = nil
    ) {
        self.sessions = sessions
        self.pendingApprovals = pendingApprovals
        self.presence = presence
        self.lastPairedDevice = lastPairedDevice
    }
}

public enum AgentBridgeEvent: Sendable {
    case snapshotUpdated(AgentBridgeSnapshot)
    case approvalRequested(PendingApproval)
    case approvalResolved(ApprovalDecision)
    case agentCompleted(agentName: String, repoName: String, summary: String, durationSeconds: TimeInterval)
    case agentErrored(agentName: String, repoName: String, summary: String)
    case phoneConnected(PairedDeviceInfo)
}
