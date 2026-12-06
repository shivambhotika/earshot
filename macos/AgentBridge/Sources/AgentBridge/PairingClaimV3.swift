import Foundation
import CryptoKit

// MARK: - Part B1: One-Time Pairing QR + X25519 Ephemeral Claim (v3)

public struct PairingTokenRecord: Codable, Equatable, Sendable {
    public let token: String
    public let createdAt: Date
    public let expiresAt: Date

    public init(token: String, createdAt: Date = Date(), ttlSeconds: TimeInterval = 120.0) {
        self.token = token
        self.createdAt = createdAt
        self.expiresAt = createdAt.addingTimeInterval(ttlSeconds)
    }
}

public struct PendingPairingClaim: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let deviceName: String
    public let platform: String
    public let ephemeralPubKeyBase64: String
    public let createdAt: Date

    public init(
        id: String = UUID().uuidString,
        deviceName: String,
        platform: String,
        ephemeralPubKeyBase64: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.deviceName = String(deviceName.prefix(48))
        self.platform = String(platform.prefix(24))
        self.ephemeralPubKeyBase64 = ephemeralPubKeyBase64
        self.createdAt = createdAt
    }
}

public struct PairingClaimRequestPayload: Codable, Equatable, Sendable {
    public let token: String
    public let deviceName: String
    public let platform: String
    public let ephemeralPubKeyBase64: String

    public init(token: String, deviceName: String, platform: String, ephemeralPubKeyBase64: String) {
        self.token = token
        self.deviceName = deviceName
        self.platform = platform
        self.ephemeralPubKeyBase64 = ephemeralPubKeyBase64
    }
}

public struct PairingClaimSecretPayload: Codable, Equatable, Sendable {
    public let deviceID: String
    public let deviceKeyBase64: String
    public let macName: String

    public init(deviceID: String, deviceKeyBase64: String, macName: String) {
        self.deviceID = deviceID
        self.deviceKeyBase64 = deviceKeyBase64
        self.macName = macName
    }
}

public struct PairingClaimEncryptedResponse: Codable, Equatable, Sendable {
    public let ok: Bool
    public let macEphemeralPubKeyBase64: String
    public let encryptedPayloadBase64: String

    public init(ok: Bool = true, macEphemeralPubKeyBase64: String, encryptedPayloadBase64: String) {
        self.ok = ok
        self.macEphemeralPubKeyBase64 = macEphemeralPubKeyBase64
        self.encryptedPayloadBase64 = encryptedPayloadBase64
    }
}

public enum PairingClaimCrypto {
    public static let hkdfInfo = Data("earshot-pair-v3".utf8)
    public static let legacyLinkErrorMessage =
        "This pairing link is from an older version. Scan the new code on your Mac."

    /// Builds the v3 one-time pairing URL (carries a 2-minute one-time token, NEVER a long-term key).
    public static func oneTimePairingURL(token: String, host: String, port: UInt16, https: Bool = false) -> String {
        let scheme = https ? "https" : "http"
        let hostPart = (https && port == 443) ? host : "\(host):\(port)"
        let encodedHost = host.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? host
        return "\(scheme)://\(hostPart)/mobile#t=\(token)&h=\(encodedHost)&p=\(port)&v=3"
    }

    public static func isLegacyKeyLink(_ rawURL: String) -> Bool {
        let lower = rawURL.lowercased()
        return lower.contains("#key=") || lower.contains("&key=")
    }

    public static func generateOneTimeToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 16) // 128 random bits
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func deriveWrapKey(sharedSecret: Data, token: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: sharedSecret),
            salt: Data(token.utf8),
            info: hkdfInfo,
            outputByteCount: 32
        )
    }

    public static func encryptClaimResponse(
        payload: PairingClaimSecretPayload,
        phoneEphemeralPubKeyBase64: String,
        token: String,
        macEphemeralKey overrideKey: Curve25519.KeyAgreement.PrivateKey? = nil,
        nonce overrideNonce: AES.GCM.Nonce? = nil
    ) throws -> PairingClaimEncryptedResponse {
        guard let phonePubBytes = Data(base64Encoded: phoneEphemeralPubKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
              phonePubBytes.count == 32 else {
            throw NSError(domain: "PairingClaimCrypto", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid X25519 public key"])
        }
        let phonePub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: phonePubBytes)
        let macPriv = overrideKey ?? Curve25519.KeyAgreement.PrivateKey()
        let shared = try macPriv.sharedSecretFromKeyAgreement(with: phonePub)
        let sharedData = shared.withUnsafeBytes { Data($0) }
        let wrapKey = deriveWrapKey(sharedSecret: sharedData, token: token)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let plaintext = try encoder.encode(payload)
        let sealed = try AES.GCM.seal(plaintext, using: wrapKey, nonce: overrideNonce ?? AES.GCM.Nonce())
        guard let combined = sealed.combined else {
            throw NSError(domain: "PairingClaimCrypto", code: 2, userInfo: [NSLocalizedDescriptionKey: "AES-GCM combined failed"])
        }
        return PairingClaimEncryptedResponse(
            ok: true,
            macEphemeralPubKeyBase64: macPriv.publicKey.rawRepresentation.base64EncodedString(),
            encryptedPayloadBase64: combined.base64EncodedString()
        )
    }

    public static func decryptClaimResponse(
        response: PairingClaimEncryptedResponse,
        phoneEphemeralKey: Curve25519.KeyAgreement.PrivateKey,
        token: String
    ) throws -> PairingClaimSecretPayload {
        guard let macPubBytes = Data(base64Encoded: response.macEphemeralPubKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
              macPubBytes.count == 32,
              let combined = Data(base64Encoded: response.encryptedPayloadBase64.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw NSError(domain: "PairingClaimCrypto", code: 3, userInfo: [NSLocalizedDescriptionKey: "Invalid claim response"])
        }
        let macPub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: macPubBytes)
        let shared = try phoneEphemeralKey.sharedSecretFromKeyAgreement(with: macPub)
        let sharedData = shared.withUnsafeBytes { Data($0) }
        let wrapKey = deriveWrapKey(sharedSecret: sharedData, token: token)
        let box = try AES.GCM.SealedBox(combined: combined)
        let plaintext = try AES.GCM.open(box, using: wrapKey)
        return try JSONDecoder().decode(PairingClaimSecretPayload.self, from: plaintext)
    }
}

public final class OneTimePairingManager {
    public enum ClaimStartResult: Equatable, Sendable {
        case pending(PendingPairingClaim)
        case invalidOrExpired
        case alreadyClaimed
        case invalidPublicKey
    }

    public enum ClaimResolutionResult: Equatable, Sendable {
        case approved(PairingClaimEncryptedResponse)
        case denied
        case notFound
    }

    private enum TokenState {
        case open
        case claimed(PendingPairingClaim)
    }

    public let tokenTTLSeconds: TimeInterval
    private var activeRecord: PairingTokenRecord?
    private var tokenState: TokenState = .open

    public init(tokenTTLSeconds: TimeInterval = 120.0) {
        self.tokenTTLSeconds = tokenTTLSeconds
    }

    @discardableResult
    public func issueToken(now: Date = Date()) -> PairingTokenRecord {
        let rec = PairingTokenRecord(token: PairingClaimCrypto.generateOneTimeToken(), createdAt: now, ttlSeconds: tokenTTLSeconds)
        activeRecord = rec
        tokenState = .open
        return rec
    }

    public func currentToken(now: Date = Date()) -> PairingTokenRecord? {
        guard let rec = activeRecord, now < rec.expiresAt else {
            invalidate()
            return nil
        }
        return rec
    }

    public var pendingClaim: PendingPairingClaim? {
        if case .claimed(let claim) = tokenState { return claim }
        return nil
    }

    public func invalidate() {
        activeRecord = nil
        tokenState = .open
    }

    public func beginClaim(
        token: String,
        deviceName: String,
        platform: String,
        ephemeralPubKeyBase64: String,
        now: Date = Date()
    ) -> ClaimStartResult {
        guard let rec = activeRecord else { return .invalidOrExpired }
        if now >= rec.expiresAt {
            invalidate()
            return .invalidOrExpired
        }
        guard BridgeSecurity.constantTimeEquals(token.trimmingCharacters(in: .whitespacesAndNewlines), rec.token) else {
            return .invalidOrExpired
        }
        if case .claimed = tokenState {
            // Race condition: a second phone tried to claim the same token -> reject!
            return .alreadyClaimed
        }
        guard let pubBytes = Data(base64Encoded: ephemeralPubKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
              pubBytes.count == 32 else {
            return .invalidPublicKey
        }
        let cleanName = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let claim = PendingPairingClaim(
            deviceName: cleanName.isEmpty ? "Phone" : cleanName,
            platform: platform.isEmpty ? "Mobile" : platform,
            ephemeralPubKeyBase64: ephemeralPubKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines),
            createdAt: now
        )
        tokenState = .claimed(claim)
        return .pending(claim)
    }

    public func resolveClaim(
        claimID: String,
        allow: Bool,
        deviceID: String? = nil,
        deviceKeyBase64: String? = nil,
        macName: String = Brand.appName
    ) -> ClaimResolutionResult {
        guard let rec = activeRecord,
              case .claimed(let claim) = tokenState,
              claim.id == claimID else {
            return .notFound
        }
        // Destroy the one-time token regardless of Allow or Deny!
        let tokenValue = rec.token
        invalidate()

        guard allow, let deviceID, let deviceKeyBase64 else {
            return .denied
        }
        do {
            let secret = PairingClaimSecretPayload(deviceID: deviceID, deviceKeyBase64: deviceKeyBase64, macName: macName)
            let encrypted = try PairingClaimCrypto.encryptClaimResponse(
                payload: secret,
                phoneEphemeralPubKeyBase64: claim.ephemeralPubKeyBase64,
                token: tokenValue
            )
            return .approved(encrypted)
        } catch {
            return .denied
        }
    }
}
