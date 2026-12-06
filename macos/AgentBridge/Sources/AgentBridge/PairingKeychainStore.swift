import Foundation
import Security

// MARK: - Part B2: Mac Pairing Secrets in Keychain (S10)

public protocol KeychainBackend: Sendable {
    func writeSecret(_ value: String, service: String, account: String) throws
    func readSecret(service: String, account: String) throws -> String?
    func deleteSecret(service: String, account: String) throws
}

public enum KeychainStoreError: Error, Equatable {
    case osStatus(OSStatus)
    case readbackMismatch
    case invalidData
}

/// Real macOS Keychain backend using `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`
/// and `kSecAttrSynchronizable = false` (local-only, never synced to iCloud Keychain).
public struct SecurityKeychainBackend: KeychainBackend {
    public init() {}

    public func writeSecret(_ value: String, service: String, account: String) throws {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse!,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]

        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainStoreError.osStatus(addStatus)
            }
        } else if status != errSecSuccess {
            throw KeychainStoreError.osStatus(status)
        }
    }

    public func readSecret(service: String, account: String) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse!,
            kSecReturnData as String: kCFBooleanTrue!,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw KeychainStoreError.osStatus(status)
        }
        guard let data = result as? Data, let str = String(data: data, encoding: .utf8) else {
            throw KeychainStoreError.invalidData
        }
        return str
    }

    public func deleteSecret(service: String, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse!,
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw KeychainStoreError.osStatus(status)
        }
    }
}

public enum KeychainMigrationResult: Equatable, Sendable {
    case migrated
    case alreadyMigrated
    case noFile
    case failedLeaveFileIntact(String)
}

public enum PairingKeychainStore {
    public static let service = Brand.keychainService
    public static let baseKeyAccount = "base-pairing-key"

    public static func deviceKeyAccount(_ deviceID: String) -> String {
        "device.\(deviceID)"
    }

    /// Writes a secret to Keychain and reads it back to verify before the caller strips it from disk.
    public static func writeAndVerify(
        _ secret: String,
        account: String,
        backend: KeychainBackend = SecurityKeychainBackend()
    ) throws {
        try backend.writeSecret(secret, service: service, account: account)
        guard let readBack = try backend.readSecret(service: service, account: account),
              readBack == secret else {
            throw KeychainStoreError.readbackMismatch
        }
    }

    /// Idempotently migrates `pairing.json` secret into Keychain.
    /// Reads file -> writes Keychain -> reads back & compares -> only then rewrites file without secret.
    /// On any failure, leaves `pairing.json` untouched so existing pairings keep working.
    @discardableResult
    public static func migratePairingFileIfNeeded(
        fileURL: URL = PilotSecretStore.pairingFileURL,
        backend: KeychainBackend = SecurityKeychainBackend()
    ) -> KeychainMigrationResult {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let saved = try? JSONDecoder().decode(PairingCredentials.self, from: data) else {
            return .noFile
        }
        if saved.symmetricKeyBase64.isEmpty {
            return .alreadyMigrated
        }
        do {
            try writeAndVerify(saved.symmetricKeyBase64, account: baseKeyAccount, backend: backend)
            let stripped = PairingCredentials(
                deviceID: saved.deviceID,
                symmetricKeyBase64: "",
                localHost: saved.localHost,
                port: saved.port,
                relayURL: saved.relayURL
            )
            let encoded = try JSONEncoder().encode(stripped)
            try encoded.write(to: fileURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            return .migrated
        } catch {
            return .failedLeaveFileIntact("Could not save pairing key to Keychain. Click Fix to retry.")
        }
    }

    /// Reads the base pairing key from Keychain, falling back to `pairing.json` if Keychain read fails
    /// (for example after a signing certificate transition). Never crashes.
    public static func loadBasePairingKey(
        fileURL: URL = PilotSecretStore.pairingFileURL,
        backend: KeychainBackend = SecurityKeychainBackend()
    ) -> (key: String?, needsRepair: Bool) {
        if let kc = try? backend.readSecret(service: service, account: baseKeyAccount),
           kc.count >= 32 {
            return (kc, false)
        }
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode(PairingCredentials.self, from: data),
           saved.symmetricKeyBase64.count >= 32 {
            return (saved.symmetricKeyBase64, false)
        }
        // If metadata file exists without an inline key and Keychain read failed, ask user to re-pair.
        let hasMetadataOnly = FileManager.default.fileExists(atPath: fileURL.path)
        return (nil, hasMetadataOnly)
    }

    /// Migrates per-device keys from `paired-devices.json` into Keychain, stripping keys from disk only
    /// after every device key is written and verified. Leaves the file untouched on failure.
    @discardableResult
    public static func migratePairedDevicesFileIfNeeded(
        fileURL: URL,
        backend: KeychainBackend = SecurityKeychainBackend()
    ) -> KeychainMigrationResult {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let records = try? JSONDecoder().decode([PairedDeviceRecord].self, from: data) else {
            return .noFile
        }
        let hasInlineSecrets = records.contains { !$0.deviceKeyBase64.isEmpty }
        guard hasInlineSecrets else { return .alreadyMigrated }
        do {
            for rec in records where !rec.deviceKeyBase64.isEmpty {
                try writeAndVerify(rec.deviceKeyBase64, account: deviceKeyAccount(rec.id), backend: backend)
            }
            let stripped = records.map { rec -> PairedDeviceRecord in
                var copy = rec
                copy.deviceKeyBase64 = ""
                return copy
            }
            let encoded = try JSONEncoder().encode(stripped)
            try encoded.write(to: fileURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            return .migrated
        } catch {
            return .failedLeaveFileIntact("Could not save device keys to Keychain. Click Fix to retry.")
        }
    }

    public static func loadDeviceKey(
        deviceID: String,
        fallbackInlineKey: String,
        backend: KeychainBackend = SecurityKeychainBackend()
    ) -> String? {
        if let kc = try? backend.readSecret(service: service, account: deviceKeyAccount(deviceID)),
           !kc.isEmpty {
            return kc
        }
        return fallbackInlineKey.isEmpty ? nil : fallbackInlineKey
    }

    public static func deleteDeviceKey(
        deviceID: String,
        backend: KeychainBackend = SecurityKeychainBackend()
    ) {
        try? backend.deleteSecret(service: service, account: deviceKeyAccount(deviceID))
    }
}
