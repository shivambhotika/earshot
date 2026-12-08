import Foundation
import CryptoKit

// MARK: - S1 & S2: HKDF-SHA256 Key Separation + Canonical v2 + Mac Proof + AES-GCM

public struct BridgeKeySchedule: Sendable {
    public let kSig: SymmetricKey
    public let kEnc: SymmetricKey
    public let kMacProof: SymmetricKey
    public let kPush: SymmetricKey

    public static let hkdfSalt = Data("nothing-pilot-v2".utf8)

    public static func masterKeyData(from base64OrString: String) -> Data {
        let trimmed = base64OrString.trimmingCharacters(in: .whitespacesAndNewlines)
        if let raw = Data(base64Encoded: trimmed), raw.count == 32 {
            return raw
        }
        return Data(SHA256.hash(data: Data(trimmed.utf8)))
    }

    public init(masterKeyBase64: String) {
        let ikm = SymmetricKey(data: Self.masterKeyData(from: masterKeyBase64))
        self.kSig = HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: Self.hkdfSalt, info: Data("np-v2-sig".utf8), outputByteCount: 32)
        self.kEnc = HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: Self.hkdfSalt, info: Data("np-v2-enc".utf8), outputByteCount: 32)
        self.kMacProof = HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: Self.hkdfSalt, info: Data("np-v2-proof".utf8), outputByteCount: 32)
        self.kPush = HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: Self.hkdfSalt, info: Data("np-v2-push".utf8), outputByteCount: 32)
    }
}

public enum BridgeV2Crypto {
    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256Hex(_ string: String) -> String {
        sha256Hex(Data(string.utf8))
    }

    public static func hmacHex(key: SymmetricKey, message: Data) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: key)
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    /// S2 canonical string v2: newline-separated so fields can never shift into each other.
    /// `v2\nMETHOD\nPATH?QUERY\nTS\nCHANNEL\nENC\nNONCE\nsha256(body)`
    public static func canonicalV2String(
        method: String,
        pathWithQuery: String,
        timestamp: String,
        channel: String,
        enc: String,
        nonce: String,
        body: Data
    ) -> String {
        let cleanMethod = method.uppercased().replacingOccurrences(of: "\n", with: "")
        let cleanPath = pathWithQuery.replacingOccurrences(of: "\n", with: "")
        let cleanTs = timestamp.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: "")
        let cleanCh = channel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "\n", with: "")
        let cleanEnc = enc.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: "")
        let cleanNonce = nonce.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: "")
        let bodyHash = sha256Hex(body)
        return "v2\n\(cleanMethod)\n\(cleanPath)\n\(cleanTs)\n\(cleanCh)\n\(cleanEnc)\n\(cleanNonce)\n\(bodyHash)"
    }

    public static func signV2(
        schedule: BridgeKeySchedule,
        method: String,
        pathWithQuery: String,
        timestamp: String,
        channel: String,
        enc: String,
        nonce: String,
        body: Data
    ) -> String {
        let canonical = canonicalV2String(
            method: method,
            pathWithQuery: pathWithQuery,
            timestamp: timestamp,
            channel: channel,
            enc: enc,
            nonce: nonce,
            body: body
        )
        return hmacHex(key: schedule.kSig, message: Data(canonical.utf8))
    }

    /// S1 Mac identity proof: `HMAC(k_mac_proof, "proof|" + nonce + "|" + status + "|" + sha256(responseBody))`
    public static func macProof(
        schedule: BridgeKeySchedule,
        nonce: String,
        statusCode: Int,
        responseBody: Data
    ) -> String {
        let bodyHash = sha256Hex(responseBody)
        let msg = "proof|\(nonce)|\(statusCode)|\(bodyHash)"
        return hmacHex(key: schedule.kMacProof, message: Data(msg.utf8))
    }

    public static func verifyMacProof(
        schedule: BridgeKeySchedule,
        nonce: String,
        statusCode: Int,
        responseBody: Data,
        proofHeader: String?
    ) -> Bool {
        guard let proof = proofHeader?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              proof.count == 64 else { return false }
        let expected = macProof(schedule: schedule, nonce: nonce, statusCode: statusCode, responseBody: responseBody)
        return BridgeSecurity.constantTimeEquals(proof, expected)
    }

    /// S2 AES-256-GCM encryption using `k_enc` (Base64(12B nonce || ciphertext || 16B tag)).
    public static func encryptBase64(_ plaintext: Data, schedule: BridgeKeySchedule, nonce: AES.GCM.Nonce? = nil) throws -> String {
        let sealed = try AES.GCM.seal(plaintext, using: schedule.kEnc, nonce: nonce)
        guard let combined = sealed.combined else {
            throw NSError(domain: "BridgeV2Crypto", code: 1, userInfo: [NSLocalizedDescriptionKey: "AES-GCM combined failed"])
        }
        return combined.base64EncodedString()
    }

    public static func decryptBase64(_ base64Ciphertext: String, schedule: BridgeKeySchedule) throws -> Data {
        let trimmed = base64Ciphertext.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let combined = Data(base64Encoded: trimmed) else {
            throw NSError(domain: "BridgeV2Crypto", code: 2, userInfo: [NSLocalizedDescriptionKey: "Invalid base64"])
        }
        let box = try AES.GCM.SealedBox(combined: combined)
        return try AES.GCM.open(box, using: schedule.kEnc)
    }

    /// S4 anonymous Bonjour instance name: `np-<first 8 hex of HMAC(k_sig, "bonjour-id")>`
    public static func bonjourInstanceName(masterKeyBase64: String) -> String {
        let schedule = BridgeKeySchedule(masterKeyBase64: masterKeyBase64)
        let full = hmacHex(key: schedule.kSig, message: Data("bonjour-id".utf8))
        return "np-\(full.prefix(8))"
    }

    /// S7 approval content binding: `sha256(riskTier + "|" + humanizedSummary + "|" + rawCommand [+ "|" + diffPreview])`.
    /// When `diffPreview` is nil or empty, matches the exact 0.2.4 vector format.
    public static func shownDigest(
        riskTier: RiskTier,
        humanizedSummary: String,
        rawCommand: String,
        diffPreview: String? = nil
    ) -> String {
        if let diffPreview, !diffPreview.isEmpty {
            return sha256Hex("\(riskTier.rawValue)|\(humanizedSummary)|\(rawCommand)|\(diffPreview)")
        }
        return sha256Hex("\(riskTier.rawValue)|\(humanizedSummary)|\(rawCommand)")
    }
}

// MARK: - S2 Grace Window Policy (< 0.2.4 for 30 days, never on PUBLIC)

public enum V1GracePolicy {
    /// 30 days after 0.2.4 ship date (2026-12-05 -> 2027-01-04 UTC).
    public static let graceCutoffUnix: TimeInterval = 1_799_020_800 // 2027-01-04T00:00:00Z

    public static func isLegacyClientHeader(_ clientHeader: String?) -> Bool {
        guard let raw = clientHeader?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return false
        }
        // e.g. "android/0.2.3" or "android/0.2.0"
        let parts = raw.split(separator: "/", maxSplits: 1)
        guard parts.count == 2 else { return false }
        let ver = String(parts[1])
        return AppUpdateVerifier.isSemverGreater("0.2.4", than: ver)
    }

    public static func allowsV1Fallback(
        clientHeader: String?,
        networkTrust: NetworkTrustLevel,
        now: Date = Date()
    ) -> Bool {
        guard networkTrust != .public else { return false }
        guard now.timeIntervalSince1970 < graceCutoffUnix else { return false }
        return isLegacyClientHeader(clientHeader)
    }
}

// MARK: - Part 2.1 & 2.4: Endpoints & Network Trust

public struct BridgeEndpoint: Codable, Equatable, Sendable {
    public let kind: String // "lan" | "bonjour" | "tailscale"
    public let host: String?
    public let id: String?

    public init(kind: String, host: String? = nil, id: String? = nil) {
        self.kind = kind
        self.host = host
        self.id = id
    }
}

public enum NetworkTrustLevel: String, Codable, CaseIterable, Equatable, Sendable {
    case home = "HOME"
    case work = "WORK"
    case `public` = "PUBLIC"

    public var allowsBonjour: Bool { self != .public }
    public var allowsV1Fallback: Bool { self != .public }
}

// MARK: - S6: Handoff Guard (No Auto-Clipboard, Shell Flag, 10m Expiry, 10/min Rate Limit)

public struct IncomingHandoffItem: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let text: String
    public let from: String
    public let createdAt: Date
    public let expiresAt: Date
    public let looksLikeCommand: Bool

    public init(id: String = UUID().uuidString, text: String, from: String, now: Date = Date()) {
        self.id = id
        let capped = String(text.prefix(8192))
        self.text = capped
        self.from = from
        self.createdAt = now
        self.expiresAt = now.addingTimeInterval(600) // 10 minutes
        self.looksLikeCommand = HandoffGuard.looksLikeShellCommand(capped)
    }

    public func isExpired(at now: Date = Date()) -> Bool {
        now >= expiresAt
    }
}

public final class HandoffGuard: @unchecked Sendable {
    private var recentTimestamps: [Date] = []
    public let maxPerMinute: Int

    public init(maxPerMinute: Int = 10) {
        self.maxPerMinute = maxPerMinute
    }

    public func allowIncoming(now: Date = Date()) -> Bool {
        let cutoff = now.addingTimeInterval(-60)
        recentTimestamps.removeAll { $0 < cutoff }
        guard recentTimestamps.count < maxPerMinute else { return false }
        recentTimestamps.append(now)
        return true
    }

    public static func looksLikeShellCommand(_ text: String) -> Bool {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let prefixes = ["curl ", "sudo ", "rm ", "wget ", "chmod ", "chown ", "bash ", "sh ", "zsh ", "eval "]
        if prefixes.contains(where: { lower.hasPrefix($0) }) { return true }
        if lower.contains("| sh") || lower.contains("|sh") || lower.contains("| bash") || lower.contains("|bash") || lower.contains("| zsh") {
            return true
        }
        return false
    }
}

// MARK: - S1 + S8: Per-Device Approval Ceiling & Key Registry

/// S1: Server-stored approval ceiling fixed on the Mac when the user taps Allow.
/// Can be lowered from `.full` to `.safe` in Settings, never raised beyond pairing.
public enum DeviceApprovalCeiling: String, Codable, Equatable, Sendable {
    case full
    case safe

    /// Client-claimed platform is only a suggestion: only native Android app claims pre-select `.full`;
    /// everything else (web, iOS Safari, unknown) is strictly `.safe` and cannot be raised.
    public static func suggested(platform: String, clientHeader: String? = nil) -> DeviceApprovalCeiling {
        let p = platform.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let c = (clientHeader ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if p == "android-app" || p == "android_app" || (p == "android" && !c.contains("web")) || c.contains("android-app") {
            return .full
        }
        return .safe
    }

    public var displayBadge: String {
        switch self {
        case .full: return "FULL (SCREEN HOLD)"
        case .safe: return "SAFE ONLY"
        }
    }

    public func allowPromptText(deviceName: String) -> String {
        switch self {
        case .full:
            return "Allow \(deviceName) (Android app): can approve risky steps from its screen"
        case .safe:
            return "Allow \(deviceName) (web): safe steps only"
        }
    }
}

public struct PairedDeviceRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var platform: String
    public var deviceKeyBase64: String
    public var isPendingMigration: Bool
    public var approvalCeiling: DeviceApprovalCeiling
    public var createdAt: Date
    public var lastSeenAt: Date

    enum CodingKeys: String, CodingKey {
        case id, name, platform, deviceKeyBase64, isPendingMigration, approvalCeiling, createdAt, lastSeenAt
    }

    public init(
        id: String = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased(),
        name: String,
        platform: String,
        deviceKeyBase64: String? = nil,
        isPendingMigration: Bool = false,
        approvalCeiling: DeviceApprovalCeiling? = nil,
        now: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.platform = platform
        if let deviceKeyBase64 {
            self.deviceKeyBase64 = deviceKeyBase64
        } else {
            let k = SymmetricKey(size: .bits256)
            self.deviceKeyBase64 = k.withUnsafeBytes { Data($0).base64EncodedString() }
        }
        self.isPendingMigration = isPendingMigration
        self.approvalCeiling = approvalCeiling ?? DeviceApprovalCeiling.suggested(platform: platform)
        self.createdAt = now
        self.lastSeenAt = now
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.platform = try c.decode(String.self, forKey: .platform)
        self.deviceKeyBase64 = try c.decode(String.self, forKey: .deviceKeyBase64)
        self.isPendingMigration = try c.decodeIfPresent(Bool.self, forKey: .isPendingMigration) ?? false
        self.approvalCeiling = try c.decodeIfPresent(DeviceApprovalCeiling.self, forKey: .approvalCeiling)
            ?? DeviceApprovalCeiling.suggested(platform: self.platform)
        self.createdAt = try c.decode(Date.self, forKey: .createdAt)
        self.lastSeenAt = try c.decode(Date.self, forKey: .lastSeenAt)
    }
}

public final class PairedDeviceRegistry: @unchecked Sendable {
    public static let pendingTTLSeconds: TimeInterval = 7 * 24 * 3600 // 7 days
    private var devices: [String: PairedDeviceRecord] = [:]
    private let storageURL: URL?
    /// S1: Populated once when existing records without `approvalCeiling` are migrated on load.
    public private(set) var lastMigrationNotice: String? = nil

    public init(storageURL: URL? = nil) {
        self.storageURL = storageURL
        load()
    }

    public func allDevices(now: Date = Date()) -> [PairedDeviceRecord] {
        pruneExpiredPending(now: now)
        return Array(devices.values).sorted { $0.lastSeenAt > $1.lastSeenAt }
    }

    public func hasAnyPairedDevice(now: Date = Date()) -> Bool {
        pruneExpiredPending(now: now)
        return !devices.isEmpty
    }

    public func device(for id: String, now: Date = Date()) -> PairedDeviceRecord? {
        pruneExpiredPending(now: now)
        return devices[id]
    }

    public func ceiling(for id: String, now: Date = Date()) -> DeviceApprovalCeiling {
        device(for: id, now: now)?.approvalCeiling ?? .safe
    }

    /// S1: Allows lowering a device's ceiling from `.full` to `.safe`. Never raises `.safe` to `.full`.
    @discardableResult
    public func lowerCeiling(deviceID: String) -> Bool {
        guard var rec = devices[deviceID], rec.approvalCeiling == .full else { return false }
        rec.approvalCeiling = .safe
        devices[deviceID] = rec
        save()
        return true
    }

    /// Step 1 of S8 migration: issues or returns an existing pending key for a migrating phone.
    /// If the reply is dropped mid-way, the phone retries with the old key and gets the same pending key.
    public func issueOrReusePendingDevice(
        legacyClientKey: String,
        name: String,
        platform: String,
        ceiling: DeviceApprovalCeiling? = nil,
        now: Date = Date()
    ) -> PairedDeviceRecord {
        pruneExpiredPending(now: now)
        if let existing = devices[legacyClientKey], existing.isPendingMigration {
            return existing
        }
        let rec = PairedDeviceRecord(
            id: legacyClientKey,
            name: name,
            platform: platform,
            isPendingMigration: true,
            approvalCeiling: ceiling ?? DeviceApprovalCeiling.suggested(platform: platform),
            now: now
        )
        devices[rec.id] = rec
        save()
        return rec
    }

    /// B1 + S1: Creates a finalized per-device key directly after the user approves a one-time QR claim on Mac.
    @discardableResult
    public func createDirectDevice(
        name: String,
        platform: String,
        ceiling: DeviceApprovalCeiling? = nil,
        now: Date = Date()
    ) -> PairedDeviceRecord {
        let suggested = DeviceApprovalCeiling.suggested(platform: platform)
        // Never allow raising above what the platform supports (web/unknown is always `.safe`)
        let finalCeiling: DeviceApprovalCeiling = (suggested == .full && ceiling != .safe) ? .full : .safe
        let rec = PairedDeviceRecord(
            name: name,
            platform: platform,
            isPendingMigration: false,
            approvalCeiling: finalCeiling,
            now: now
        )
        devices[rec.id] = rec
        save()
        return rec
    }

    /// Step 2 of S8 migration: finalizes once the Mac receives a valid request signed with the new device key.
    public func markFinalizedAndSeen(deviceID: String, now: Date = Date()) {
        guard var rec = devices[deviceID] else { return }
        rec.isPendingMigration = false
        rec.lastSeenAt = now
        devices[deviceID] = rec
        save()
    }

    /// Whether a legacy shared key is still accepted for a given client ID (true ONLY until finalized!).
    public func allowsLegacyKeyForClient(_ clientID: String, now: Date = Date()) -> Bool {
        pruneExpiredPending(now: now)
        guard let rec = devices[clientID] else { return true }
        return rec.isPendingMigration
    }

    public func remove(deviceID: String) {
        devices.removeValue(forKey: deviceID)
        save()
    }

    public func removeAll() {
        devices.removeAll()
        save()
    }

    private func pruneExpiredPending(now: Date) {
        let before = devices.count
        devices = devices.filter { _, rec in
            if rec.isPendingMigration && now.timeIntervalSince(rec.createdAt) > Self.pendingTTLSeconds {
                return false
            }
            return true
        }
        if devices.count != before { save() }
    }

    private func load() {
        guard let url = storageURL, let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([PairedDeviceRecord].self, from: data) else { return }
        for rec in list { devices[rec.id] = rec }
        // S1 idempotent migration: if persisted JSON lacked `approvalCeiling`, re-save with explicit ceilings and record a one-shot notice.
        if let rawText = String(data: data, encoding: .utf8),
           !list.isEmpty,
           !rawText.contains("\"approvalCeiling\"") {
            let summary = list.map { "\($0.name) (\($0.approvalCeiling.rawValue))" }.joined(separator: ", ")
            lastMigrationNotice = "Device levels: \(summary)"
            save()
        }
    }

    private func save() {
        guard let url = storageURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(Array(devices.values)) {
            try? data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }
}

// MARK: - Tester Fix #3: Claude Code Entrypoint Scope Policy

public enum HookScopePolicy {
    public static func isTerminalCLI(entrypoint: String?) -> Bool {
        let clean = (entrypoint ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Empty entrypoint on legacy hooks defaults to watch-only only when unknown; CLI is "cli"
        return clean == "cli"
    }

    /// Pure decision table: returns true ONLY if Pilot should gate (hold for approval) this tool call.
    /// Non-CLI entrypoints (e.g. T3 Code, Moshi, sdk-ts, sdk-py, claude-desktop, unknown) are watch-only
    /// unless `allowOtherClaudeApps` is explicitly enabled, and `bypassPermissions` ALWAYS passes through.
    public static func shouldGate(
        entrypoint: String?,
        permissionMode: String?,
        guardMode: GuardMode,
        riskTier: RiskTier,
        allowOtherClaudeApps: Bool,
        isEarshotStarted: Bool = false
    ) -> Bool {
        // New Rule 2: Sessions started by Earshot ("After the meeting") are ALWAYS gated,
        // even if the user's own default is `bypassPermissions`.
        if isEarshotStarted {
            return true
        }
        let pm = (permissionMode ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if pm == "bypasspermissions" { return false }

        let isCLI = isTerminalCLI(entrypoint: entrypoint)
        if !isCLI && !allowOtherClaudeApps {
            return false
        }

        switch guardMode {
        case .monitorOnly:
            return false
        case .criticalOnly:
            return riskTier == .elevated || riskTier == .critical
        case .guardAll:
            return true
        }
    }
}
