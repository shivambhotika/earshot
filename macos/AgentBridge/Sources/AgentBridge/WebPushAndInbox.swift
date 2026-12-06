import Foundation
import CryptoKit

// MARK: - Per-Session Queued Steering Inbox (Phone / Voice / Notch -> Next Agent Turn)

public struct SessionInboxItem: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let sessionID: String
    public let repoName: String
    public let text: String
    public let from: String
    public let createdAt: Date
    public let expiresAt: Date

    /// Part B3.4: Cap phone inbox messages at 2,000 characters and wrap clearly so agents never treat them as approvals.
    public static let maxTextLength = 2000

    public static func formatForAgentTurn(_ raw: String, from: String = "phone") -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let capped = String(trimmed.prefix(maxTextLength))
        if from == "phone" || from == "mobile" {
            return "[Message from your phone via \(Brand.appName)]: \(capped)"
        }
        return capped
    }

    public init(
        id: String = UUID().uuidString,
        sessionID: String = "*",
        repoName: String = "",
        text: String,
        from: String = "mac",
        now: Date = Date(),
        ttlSeconds: TimeInterval = 3600
    ) {
        self.id = id
        self.sessionID = sessionID.isEmpty ? "*" : sessionID
        self.repoName = repoName
        self.text = Self.formatForAgentTurn(text, from: from)
        self.from = from
        self.createdAt = now
        self.expiresAt = now.addingTimeInterval(ttlSeconds)
    }
}

public final class SessionInboxStore {
    private let maxItems: Int
    private var items: [SessionInboxItem] = []

    public init(maxItems: Int = 25) {
        self.maxItems = maxItems
    }

    @discardableResult
    public func enqueue(
        sessionID: String? = nil,
        repoName: String? = nil,
        text: String,
        from: String = "mac",
        now: Date = Date()
    ) -> SessionInboxItem? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        prune(now: now)
        let item = SessionInboxItem(
            sessionID: (sessionID?.isEmpty == false) ? sessionID! : "*",
            repoName: repoName ?? "",
            text: trimmed,
            from: from,
            now: now
        )
        items.append(item)
        if items.count > maxItems {
            items.removeFirst(items.count - maxItems)
        }
        return item
    }

    public func pendingItems(now: Date = Date()) -> [SessionInboxItem] {
        prune(now: now)
        return items
    }

    public func popMatching(sessionID: String?, repoName: String?, now: Date = Date()) -> [SessionInboxItem] {
        prune(now: now)
        var matched: [SessionInboxItem] = []
        var remaining: [SessionInboxItem] = []
        let targetSession = (sessionID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let targetRepo = (repoName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        for item in items {
            let exactSession = !targetSession.isEmpty && item.sessionID == targetSession
            let wildcardForRepo = item.sessionID == "*" && (item.repoName.isEmpty || item.repoName.lowercased() == targetRepo)
            if exactSession || wildcardForRepo {
                matched.append(item)
            } else {
                remaining.append(item)
            }
        }
        items = remaining
        return matched
    }

    public func remove(id: String) {
        items.removeAll { $0.id == id }
    }

    private func prune(now: Date) {
        items.removeAll { $0.expiresAt <= now }
    }
}

// MARK: - iOS Shortcuts Scoped Token Store (Safe-Only Channel, Separate from Pairing & Agent Keys)

public enum ShortcutTokenStore {
    public static var tokenFileURL: URL {
        PilotSecretStore.appSupportDir.appendingPathComponent("shortcut-token")
    }

    public static func loadOrCreateToken(at url: URL = tokenFileURL) -> String {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if let existing = (try? String(contentsOf: url, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines),
           existing.count >= 32 {
            return existing
        }
        return rotateToken(at: url)
    }

    @discardableResult
    public static func rotateToken(at url: URL = tokenFileURL) -> String {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let token = "nps_" + Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        try? token.write(to: url, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return token
    }

    public static func verify(_ candidate: String?, expected: String) -> Bool {
        guard let candidate else { return false }
        let clean = candidate
            .replacingOccurrences(of: "Bearer ", with: "")
            .replacingOccurrences(of: "bearer ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        return BridgeSecurity.constantTimeEquals(clean, expected)
    }
}

// MARK: - RFC 8030 / RFC 8292 VAPID + RFC 8291 `aes128gcm` Web Push (iPhone Home-Screen PWA & Browsers)

public struct WebPushSubscription: Codable, Equatable, Sendable {
    public struct Keys: Codable, Equatable, Sendable {
        public let p256dh: String
        public let auth: String

        public init(p256dh: String, auth: String) {
            self.p256dh = p256dh
            self.auth = auth
        }
    }

    public let endpoint: String
    public let keys: Keys
    public var label: String?
    public var createdAt: Date

    public init(endpoint: String, keys: Keys, label: String? = nil, createdAt: Date = Date()) {
        self.endpoint = endpoint
        self.keys = keys
        self.label = label
        self.createdAt = createdAt
    }
}

public enum WebPushCrypto {
    /// Strict HTTPS vendor push gateway allowlist so a client can NEVER cause SSRF to LAN/loopback hosts.
    public static func isAllowedPushEndpoint(_ urlString: String) -> Bool {
        guard let comps = URLComponents(string: urlString),
              comps.scheme?.lowercased() == "https",
              let host = comps.host?.lowercased(),
              comps.port == nil || comps.port == 443 else {
            return false
        }
        let allowedSuffixes = [
            ".push.apple.com",
            "fcm.googleapis.com",
            ".fcm.googleapis.com",
            "updates.push.services.mozilla.com",
            ".push.services.mozilla.com",
            ".notify.windows.com",
        ]
        return allowedSuffixes.contains { suffix in
            suffix.hasPrefix(".") ? host.hasSuffix(suffix) : host == suffix
        }
    }

    public static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func base64URLDecode(_ str: String) -> Data? {
        var b64 = str
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 {
            b64 += String(repeating: "=", count: 4 - rem)
        }
        return Data(base64Encoded: b64)
    }

    /// Generates RFC 8292 VAPID `Authorization` header (`vapid t=<JWT>, k=<pubKeyBase64URL>`).
    public static func vapidAuthorizationHeader(
        endpoint: String,
        privateKey: P256.Signing.PrivateKey,
        subject: String = "mailto:local@nothingpilot.local",
        now: Date = Date()
    ) throws -> String {
        guard let comps = URLComponents(string: endpoint),
              let scheme = comps.scheme,
              let host = comps.host else {
            throw NSError(domain: "WebPushCrypto", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid endpoint URL"])
        }
        let audience = "\(scheme)://\(host)"
        let exp = Int(now.addingTimeInterval(12 * 3600).timeIntervalSince1970)
        let headerJSON = #"{"typ":"JWT","alg":"ES256"}"#
        let claimsDict: [String: Any] = [
            "aud": audience,
            "exp": exp,
            "sub": subject,
        ]
        let claimsData = try JSONSerialization.data(withJSONObject: claimsDict, options: [.sortedKeys])
        let signingInput = "\(base64URLEncode(Data(headerJSON.utf8))).\(base64URLEncode(claimsData))"
        let sig = try privateKey.signature(for: Data(signingInput.utf8))
        let jwt = "\(signingInput).\(base64URLEncode(sig.rawRepresentation))"
        let pubUncompressed = privateKey.publicKey.x963Representation
        return "vapid t=\(jwt), k=\(base64URLEncode(pubUncompressed))"
    }

    /// Encrypts a UTF-8 JSON payload using RFC 8291 (`aes128gcm` content-coding).
    public static func encryptRFC8291(
        plaintext: Data,
        subscriberP256dhBase64URL: String,
        subscriberAuthBase64URL: String,
        salt overrideSalt: Data? = nil,
        ephemeralKey overrideEphemeral: P256.KeyAgreement.PrivateKey? = nil
    ) throws -> Data {
        guard let uaPubBytes = base64URLDecode(subscriberP256dhBase64URL),
              let authSecret = base64URLDecode(subscriberAuthBase64URL),
              authSecret.count == 16 else {
            throw NSError(domain: "WebPushCrypto", code: 2, userInfo: [NSLocalizedDescriptionKey: "Invalid subscriber keys"])
        }
        let uaPub = try P256.KeyAgreement.PublicKey(x963Representation: uaPubBytes)
        let asPriv = overrideEphemeral ?? P256.KeyAgreement.PrivateKey()
        let asPubBytes = asPriv.publicKey.x963Representation // 65 bytes (0x04 || X || Y)

        let sharedSecret = try asPriv.sharedSecretFromKeyAgreement(with: uaPub)
        let ecdhBytes = sharedSecret.withUnsafeBytes { Data($0) }

        // RFC 8291 §3.3: IKM = HKDF(salt=auth_secret, IKM=ecdh_secret, info="WebPush: info\0" || ua_public || as_public, L=32)
        var keyInfo = Data("WebPush: info\0".utf8)
        keyInfo.append(uaPubBytes)
        keyInfo.append(asPubBytes)
        let ikmKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: ecdhBytes),
            salt: authSecret,
            info: keyInfo,
            outputByteCount: 32
        )
        let ikmData = ikmKey.withUnsafeBytes { Data($0) }

        let salt: Data = {
            if let overrideSalt, overrideSalt.count == 16 { return overrideSalt }
            var b = [UInt8](repeating: 0, count: 16)
            _ = SecRandomCopyBytes(kSecRandomDefault, b.count, &b)
            return Data(b)
        }()

        // RFC 8291 §3.4: CEK (16 bytes) & NONCE (12 bytes)
        let cek = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: ikmData),
            salt: salt,
            info: Data("Content-Encoding: aes128gcm\0".utf8),
            outputByteCount: 16
        )
        let nonceData = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: ikmData),
            salt: salt,
            info: Data("Content-Encoding: nonce\0".utf8),
            outputByteCount: 12
        ).withUnsafeBytes { Data($0) }
        let nonce = try AES.GCM.Nonce(data: nonceData)

        // Single final record: plaintext || 0x02 delimiter
        var padded = Data(plaintext.prefix(3800))
        padded.append(0x02)
        let sealed = try AES.GCM.seal(padded, using: cek, nonce: nonce)

        // RFC 8188 aes128gcm header: salt(16) || rs(4, 4096) || idlen(1, 65) || keyid(65, as_public) || ciphertext || tag
        var body = Data()
        body.append(salt)
        var rsBE = UInt32(4096).bigEndian
        withUnsafeBytes(of: &rsBE) { body.append(contentsOf: $0) }
        body.append(UInt8(asPubBytes.count))
        body.append(asPubBytes)
        body.append(sealed.ciphertext)
        body.append(sealed.tag)
        return body
    }

    /// Subscriber-side RFC 8291 decryptor (used in unit tests to prove byte-level Web Push spec compliance).
    public static func decryptRFC8291(
        payload: Data,
        subscriberPrivateKey: P256.KeyAgreement.PrivateKey,
        subscriberAuthSecret: Data
    ) throws -> Data {
        guard payload.count > 16 + 4 + 1 + 65 + 16 else {
            throw NSError(domain: "WebPushCrypto", code: 3, userInfo: [NSLocalizedDescriptionKey: "Payload too short"])
        }
        let salt = payload.subdata(in: 0..<16)
        let idLen = Int(payload[20])
        guard idLen == 65, payload.count > 21 + idLen + 16 else {
            throw NSError(domain: "WebPushCrypto", code: 4, userInfo: [NSLocalizedDescriptionKey: "Invalid keyid length"])
        }
        let asPubBytes = payload.subdata(in: 21..<(21 + idLen))
        let cipherAndTag = payload.subdata(in: (21 + idLen)..<payload.count)
        let ciphertext = cipherAndTag.subdata(in: 0..<(cipherAndTag.count - 16))
        let tag = cipherAndTag.subdata(in: (cipherAndTag.count - 16)..<cipherAndTag.count)

        let asPub = try P256.KeyAgreement.PublicKey(x963Representation: asPubBytes)
        let uaPubBytes = subscriberPrivateKey.publicKey.x963Representation
        let shared = try subscriberPrivateKey.sharedSecretFromKeyAgreement(with: asPub)
        let ecdhBytes = shared.withUnsafeBytes { Data($0) }

        var keyInfo = Data("WebPush: info\0".utf8)
        keyInfo.append(uaPubBytes)
        keyInfo.append(asPubBytes)
        let ikmData = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: ecdhBytes),
            salt: subscriberAuthSecret,
            info: keyInfo,
            outputByteCount: 32
        ).withUnsafeBytes { Data($0) }

        let cek = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: ikmData),
            salt: salt,
            info: Data("Content-Encoding: aes128gcm\0".utf8),
            outputByteCount: 16
        )
        let nonceData = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: ikmData),
            salt: salt,
            info: Data("Content-Encoding: nonce\0".utf8),
            outputByteCount: 12
        ).withUnsafeBytes { Data($0) }
        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonceData), ciphertext: ciphertext, tag: tag)
        var padded = try AES.GCM.open(box, using: cek)
        while let last = padded.last, last == 0x00 {
            padded.removeLast()
        }
        guard padded.last == 0x02 else {
            throw NSError(domain: "WebPushCrypto", code: 5, userInfo: [NSLocalizedDescriptionKey: "Missing 0x02 record delimiter"])
        }
        padded.removeLast()
        return padded
    }
}

public final class WebPushManager: @unchecked Sendable {
    private struct StoredVAPIDKey: Codable {
        let rawPrivateKeyBase64: String
    }

    private let vapidFileURL: URL
    private let subsFileURL: URL
    private let signingKey: P256.Signing.PrivateKey
    private var subscriptions: [WebPushSubscription] = []
    private let lock = NSLock()

    public init(directory: URL = PilotSecretStore.appSupportDir) {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        self.vapidFileURL = directory.appendingPathComponent("vapid-key.json")
        self.subsFileURL = directory.appendingPathComponent("webpush-subs.json")

        if let data = try? Data(contentsOf: vapidFileURL),
           let stored = try? JSONDecoder().decode(StoredVAPIDKey.self, from: data),
           let raw = Data(base64Encoded: stored.rawPrivateKeyBase64),
           let key = try? P256.Signing.PrivateKey(rawRepresentation: raw) {
            self.signingKey = key
        } else {
            let fresh = P256.Signing.PrivateKey()
            self.signingKey = fresh
            let stored = StoredVAPIDKey(rawPrivateKeyBase64: fresh.rawRepresentation.base64EncodedString())
            if let data = try? JSONEncoder().encode(stored) {
                try? data.write(to: vapidFileURL, options: .atomic)
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: vapidFileURL.path)
            }
        }

        if let data = try? Data(contentsOf: subsFileURL),
           let decoded = try? JSONDecoder().decode([WebPushSubscription].self, from: data) {
            self.subscriptions = decoded.filter { WebPushCrypto.isAllowedPushEndpoint($0.endpoint) }
        }
    }

    public var publicKeyBase64URL: String {
        WebPushCrypto.base64URLEncode(signingKey.publicKey.x963Representation)
    }

    public var subscriptionCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return subscriptions.count
    }

    public func upsertSubscription(_ sub: WebPushSubscription) -> Bool {
        guard WebPushCrypto.isAllowedPushEndpoint(sub.endpoint),
              WebPushCrypto.base64URLDecode(sub.keys.p256dh)?.count == 65,
              WebPushCrypto.base64URLDecode(sub.keys.auth)?.count == 16 else {
            return false
        }
        lock.lock()
        defer { lock.unlock() }
        subscriptions.removeAll { $0.endpoint == sub.endpoint }
        subscriptions.append(sub)
        if subscriptions.count > 10 {
            subscriptions.removeFirst(subscriptions.count - 10)
        }
        persistLocked()
        return true
    }

    public func removeSubscription(endpoint: String) {
        lock.lock()
        defer { lock.unlock() }
        subscriptions.removeAll { $0.endpoint == endpoint }
        persistLocked()
    }

    /// Sends an encrypted RFC 8291 Web Push notification to all subscribed iPhone/browser clients.
    /// Payload intentionally omits raw shell commands/secrets — carries only title, summary, tier, and approval ID.
    public func notifySubscribers(title: String, body: String, tag: String, approvalID: String? = nil, riskTier: String? = nil) {
        lock.lock()
        let targets = subscriptions
        lock.unlock()
        guard !targets.isEmpty else { return }

        var payloadObj: [String: String] = [
            "title": title,
            "body": String(body.prefix(180)),
            "tag": tag,
        ]
        if let approvalID { payloadObj["approvalId"] = approvalID }
        if let riskTier { payloadObj["riskTier"] = riskTier }
        guard let payloadData = try? JSONSerialization.data(withJSONObject: payloadObj) else { return }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: cfg)

        for sub in targets {
            guard WebPushCrypto.isAllowedPushEndpoint(sub.endpoint),
                  let url = URL(string: sub.endpoint),
                  let authHeader = try? WebPushCrypto.vapidAuthorizationHeader(endpoint: sub.endpoint, privateKey: signingKey),
                  let encrypted = try? WebPushCrypto.encryptRFC8291(
                      plaintext: payloadData,
                      subscriberP256dhBase64URL: sub.keys.p256dh,
                      subscriberAuthBase64URL: sub.keys.auth
                  ) else { continue }

            var req = URLRequest(url: url, timeoutInterval: 10)
            req.httpMethod = "POST"
            req.httpBody = encrypted
            req.setValue("aes128gcm", forHTTPHeaderField: "Content-Encoding")
            req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            req.setValue("300", forHTTPHeaderField: "TTL")
            req.setValue("high", forHTTPHeaderField: "Urgency")
            req.setValue(authHeader, forHTTPHeaderField: "Authorization")

            session.dataTask(with: req) { [weak self] _, resp, _ in
                if let code = (resp as? HTTPURLResponse)?.statusCode, (code == 404 || code == 410) {
                    self?.removeSubscription(endpoint: sub.endpoint)
                }
            }.resume()
        }
    }

    private func persistLocked() {
        if let data = try? JSONEncoder().encode(subscriptions) {
            try? data.write(to: subsFileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: subsFileURL.path)
        }
    }
}
