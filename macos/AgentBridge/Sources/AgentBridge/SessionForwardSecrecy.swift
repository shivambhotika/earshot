import Foundation
import CryptoKit

// MARK: - Build 1.2: Ephemeral X25519 Forward-Secret Session Keys (RAM-only, 1h TTL)

public struct EphemeralSessionRecord: Sendable {
    public let sessionID: String
    public let deviceID: String
    public let schedule: BridgeKeySchedule
    public let createdAt: Date
    public let expiresAt: Date
}

public struct SessionHandshakeRequest: Codable, Equatable, Sendable {
    public let clientEphemeralPubKeyBase64: String
    public init(clientEphemeralPubKeyBase64: String) {
        self.clientEphemeralPubKeyBase64 = clientEphemeralPubKeyBase64
    }
}

public struct SessionHandshakeResponse: Codable, Equatable, Sendable {
    public let ok: Bool
    public let sessionID: String
    public let macEphemeralPubKeyBase64: String
    public let expiresAtEpoch: Int
    public let forwardSecrecy: Bool

    public init(
        ok: Bool = true,
        sessionID: String,
        macEphemeralPubKeyBase64: String,
        expiresAtEpoch: Int,
        forwardSecrecy: Bool = true
    ) {
        self.ok = ok
        self.sessionID = sessionID
        self.macEphemeralPubKeyBase64 = macEphemeralPubKeyBase64
        self.expiresAtEpoch = expiresAtEpoch
        self.forwardSecrecy = forwardSecrecy
    }
}

/// Manages RAM-only X25519 ephemeral session keys for forward secrecy.
/// Keys are NEVER written to disk and expire automatically (default 1 hour).
public final class ForwardSecrecySessionStore: @unchecked Sendable {
    public static let hkdfSaltPrefix = "earshot-fs-v3:"
    private let lock = NSLock()
    private var sessions: [String: EphemeralSessionRecord] = [:]
    private let ttlSeconds: TimeInterval
    private let maxSessions: Int

    public init(ttlSeconds: TimeInterval = 3600, maxSessions: Int = 32) {
        self.ttlSeconds = ttlSeconds
        self.maxSessions = maxSessions
    }

    /// Derives a forward-secret `BridgeKeySchedule` from an X25519 shared secret + `sessionID`.
    public static func deriveSessionSchedule(sharedSecret: Data, sessionID: String) -> BridgeKeySchedule {
        let salt = Data((hkdfSaltPrefix + sessionID).utf8)
        let ikm = SymmetricKey(data: sharedSecret)
        let sessionMaster = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: salt,
            info: Data("earshot-fs-master".utf8),
            outputByteCount: 32
        )
        let masterB64 = sessionMaster.withUnsafeBytes { Data($0).base64EncodedString() }
        return BridgeKeySchedule(masterKeyBase64: masterB64)
    }

    /// Performs the Mac side of an ephemeral X25519 handshake, storing the derived session keys in RAM only.
    public func establishSession(
        deviceID: String,
        clientEphemeralPubKeyBase64: String,
        now: Date = Date(),
        macEphemeralKey: Curve25519.KeyAgreement.PrivateKey = Curve25519.KeyAgreement.PrivateKey(),
        sessionID: String = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    ) throws -> (record: EphemeralSessionRecord, response: SessionHandshakeResponse) {
        guard let clientPubData = Data(base64Encoded: clientEphemeralPubKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
              clientPubData.count == 32 else {
            throw NSError(domain: "ForwardSecrecySessionStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid X25519 public key"])
        }
        let clientPub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: clientPubData)
        let shared = try macEphemeralKey.sharedSecretFromKeyAgreement(with: clientPub)
        let sharedData = shared.withUnsafeBytes { Data($0) }
        let schedule = Self.deriveSessionSchedule(sharedSecret: sharedData, sessionID: sessionID)
        let expiresAt = now.addingTimeInterval(ttlSeconds)
        let record = EphemeralSessionRecord(
            sessionID: sessionID,
            deviceID: deviceID,
            schedule: schedule,
            createdAt: now,
            expiresAt: expiresAt
        )
        let macPubB64 = macEphemeralKey.publicKey.rawRepresentation.base64EncodedString()
        let response = SessionHandshakeResponse(
            ok: true,
            sessionID: sessionID,
            macEphemeralPubKeyBase64: macPubB64,
            expiresAtEpoch: Int(expiresAt.timeIntervalSince1970),
            forwardSecrecy: true
        )

        lock.lock()
        pruneLocked(now: now)
        sessions[sessionID] = record
        if sessions.count > maxSessions {
            let oldest = sessions.values.sorted { $0.createdAt < $1.createdAt }.prefix(sessions.count - maxSessions)
            for item in oldest { sessions.removeValue(forKey: item.sessionID) }
        }
        lock.unlock()
        return (record, response)
    }

    public func session(for sessionID: String, now: Date = Date()) -> EphemeralSessionRecord? {
        lock.lock()
        defer { lock.unlock() }
        pruneLocked(now: now)
        return sessions[sessionID]
    }

    public func revokeDevice(_ deviceID: String) {
        lock.lock()
        sessions = sessions.filter { $0.value.deviceID != deviceID }
        lock.unlock()
    }

    public func revokeAll() {
        lock.lock()
        sessions.removeAll()
        lock.unlock()
    }

    public var activeSessionCount: Int {
        lock.lock()
        defer { lock.unlock() }
        pruneLocked(now: Date())
        return sessions.count
    }

    private func pruneLocked(now: Date) {
        sessions = sessions.filter { $0.value.expiresAt > now }
    }
}
