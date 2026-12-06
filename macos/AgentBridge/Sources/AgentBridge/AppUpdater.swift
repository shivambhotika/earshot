import Foundation
import CryptoKit

public struct ReleaseAPKMetadata: Codable, Equatable, Sendable {
    public let versionName: String
    public let versionCode: Int
    public let sha256: String
}

public struct SignedReleaseManifest: Codable, Equatable, Sendable {
    public let schema: Int?
    public let version: String
    public let date: String
    public let `public`: Bool
    public let macZipUrl: String
    public let macDmgUrl: String?
    public let sha256: String
    public let sizeMB: Double?
    public let minMacOS: String?
    public let notes: [String]?
    public let changelogUrl: String?
    public let apkUrl: String?
    public let apk: ReleaseAPKMetadata?
    public let homebrewTap: Bool?
    public let teamId: String?
    public let signingTransition: String?
}

public enum UpdateVerificationError: Error, Equatable, Sendable {
    case invalidPublicKey
    case invalidSignature
    case invalidManifestJSON
    case notNewerVersion
    case unsupportedMacOS
    case disallowedDownloadHost
    case sha256Mismatch
    case signerMismatch
    case bundleIDMismatch
}

/// Pure, unit-testable native Ed25519 updater verifier (Phase 6.2 — zero Sparkle, zero analytics).
public enum AppUpdateVerifier {
    public static let allowedDownloadHosts: Set<String> = [
        "github.com",
        "objects.githubusercontent.com",
    ]

    /// Verifies base64 Ed25519 signature over the exact bytes of `release.json`.
    public static func verifySignature(
        manifestBytes: Data,
        signatureBase64: String,
        publicKeyBase64: String
    ) -> Bool {
        guard let pubData = Data(base64Encoded: publicKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
              let sigData = Data(base64Encoded: signatureBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
              let pubKey = try? Curve25519.Signing.PublicKey(rawRepresentation: pubData) else {
            return false
        }
        return pubKey.isValidSignature(sigData, for: manifestBytes)
    }

    /// Semver comparison supporting pre-release tags (`0.2.0` > `0.2.0-beta.1` > `0.1.0`).
    public static func isSemverGreater(_ candidate: String, than current: String) -> Bool {
        func parse(_ s: String) -> ([Int], String?) {
            let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
            let stripped = clean.hasPrefix("v") ? String(clean.dropFirst()) : clean
            let parts = stripped.split(separator: "-", maxSplits: 1)
            let nums = parts[0].split(separator: ".").map { Int($0) ?? 0 }
            let pre = parts.count > 1 ? String(parts[1]) : nil
            return (nums, pre)
        }
        let (cNums, cPre) = parse(candidate)
        let (curNums, curPre) = parse(current)
        let maxLen = max(cNums.count, curNums.count)
        for i in 0..<maxLen {
            let a = i < cNums.count ? cNums[i] : 0
            let b = i < curNums.count ? curNums[i] : 0
            if a != b { return a > b }
        }
        // Equal numeric core: release (nil pre) > pre-release (non-nil)
        if curPre != nil && cPre == nil { return true }
        if curPre == nil && cPre != nil { return false }
        if let a = cPre, let b = curPre { return a.compare(b, options: .numeric) == .orderedDescending }
        return false
    }

    /// Strict HTTPS + host allowlist check (`github.com`, `objects.githubusercontent.com`).
    public static func isAllowedDownloadURL(_ urlString: String) -> Bool {
        guard let url = URL(string: urlString),
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else {
            return false
        }
        return allowedDownloadHosts.contains(host)
    }

    /// Computes lowercase hex SHA-256 of `data`.
    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Full manifest validation in exact Phase 6.2 order.
    public static func verifyManifest(
        manifestBytes: Data,
        signatureBase64: String,
        publicKeyBase64: String,
        currentVersion: String,
        currentMacOS: String
    ) throws -> SignedReleaseManifest {
        guard verifySignature(manifestBytes: manifestBytes, signatureBase64: signatureBase64, publicKeyBase64: publicKeyBase64) else {
            throw UpdateVerificationError.invalidSignature
        }
        guard let manifest = try? JSONDecoder().decode(SignedReleaseManifest.self, from: manifestBytes) else {
            throw UpdateVerificationError.invalidManifestJSON
        }
        guard isSemverGreater(manifest.version, than: currentVersion) else {
            throw UpdateVerificationError.notNewerVersion
        }
        if let minOS = manifest.minMacOS, isSemverGreater(minOS, than: currentMacOS) {
            throw UpdateVerificationError.unsupportedMacOS
        }
        guard isAllowedDownloadURL(manifest.macZipUrl) else {
            throw UpdateVerificationError.disallowedDownloadHost
        }
        return manifest
    }

    /// Verifies downloaded zip bytes, signing certificate continuity, and CFBundleIdentifier.
    public static func verifyArtifact(
        zipData: Data,
        expectedSHA256: String,
        runningSignerSHA256: String,
        newSignerSHA256: String,
        expectedBundleID: String = "com.nothingpilot.app",
        newBundleID: String
    ) throws {
        let actual = sha256Hex(zipData)
        guard BridgeSecurity.constantTimeEquals(actual.lowercased(), expectedSHA256.lowercased()) else {
            throw UpdateVerificationError.sha256Mismatch
        }
        guard !runningSignerSHA256.isEmpty,
              BridgeSecurity.constantTimeEquals(runningSignerSHA256.lowercased(), newSignerSHA256.lowercased()) else {
            throw UpdateVerificationError.signerMismatch
        }
        guard newBundleID == expectedBundleID else {
            throw UpdateVerificationError.bundleIDMismatch
        }
    }

    /// Part C.3: Enforces Team ID continuity on signed updates, while allowing the one-time
    /// signed transition from ad-hoc/self-signed to Developer ID when `signingTransition == "developer-id"`.
    public static func verifyTeamIDContinuity(
        currentTeamID: String?,
        newTeamID: String?,
        expectedManifestTeamID: String?,
        signingTransition: String?
    ) throws {
        if let expected = expectedManifestTeamID, !expected.isEmpty {
            guard newTeamID == expected else {
                throw UpdateVerificationError.signerMismatch
            }
        }
        if let cur = currentTeamID, !cur.isEmpty, cur != "not set" {
            if signingTransition == "developer-id" {
                guard let newT = newTeamID, !newT.isEmpty, newT != "not set" else {
                    throw UpdateVerificationError.signerMismatch
                }
                return
            }
            guard newTeamID == cur else {
                throw UpdateVerificationError.signerMismatch
            }
        }
    }

    /// Generates the standalone rollback-safe replacement helper script (A3.1: installs Earshot.app
    /// and moves legacy Nothing Pilot.app to ~/.Trash rather than deleting outright).
    public static func installHelperScript(
        pid: Int32,
        oldAppPath: String,
        newAppPath: String,
        rollbackDir: String,
        oldVersion: String,
        targetAppName: String = "\(Brand.appName).app"
    ) -> String {
        """
        #!/usr/bin/env bash
        set -euo pipefail
        PID="\(pid)"
        OLD_APP="\(oldAppPath)"
        NEW_APP="\(newAppPath)"
        ROLLBACK_DIR="\(rollbackDir)"
        PARENT_DIR="$(dirname "$OLD_APP")"
        TARGET_APP="$PARENT_DIR/\(targetAppName)"
        ROLLBACK_APP="$ROLLBACK_DIR/\(Brand.appName) \(oldVersion).app"
        for _ in $(seq 1 40); do
          kill -0 "$PID" 2>/dev/null || break
          sleep 0.25
        done
        mkdir -p "$ROLLBACK_DIR"
        rm -rf "$ROLLBACK_DIR"/*
        if [ "$OLD_APP" = "$TARGET_APP" ]; then
          if [ -d "$OLD_APP" ]; then
            mv "$OLD_APP" "$ROLLBACK_APP"
          fi
          mv "$NEW_APP" "$TARGET_APP"
        else
          # A3.1: Rename upgrade (e.g. Nothing Pilot.app -> Earshot.app): install new bundle, then move old app to Trash.
          if [ -d "$TARGET_APP" ]; then
            mv "$TARGET_APP" "$ROLLBACK_APP"
          fi
          mv "$NEW_APP" "$TARGET_APP"
          if [ -d "$OLD_APP" ]; then
            TRASH_DST="$HOME/.Trash/$(basename "$OLD_APP" .app)-\(oldVersion)-$(date +%s).app"
            mv "$OLD_APP" "$TRASH_DST" 2>/dev/null || mv "$OLD_APP" "$ROLLBACK_APP"
          fi
        fi
        open "$TARGET_APP"
        """
    }

    /// Extracts the lowercase SHA-256 fingerprint of an app bundle's leaf code-signing certificate.
    public static func extractLeafCertSHA256(appPath: String) -> String? {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-cert-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let cs = Process()
        cs.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        cs.arguments = ["-dv", "--extract-certificates", appPath]
        cs.currentDirectoryURL = tmp
        cs.standardOutput = Pipe()
        cs.standardError = Pipe()
        do {
            try cs.run()
            cs.waitUntilExit()
        } catch {
            return nil
        }
        let certFile = tmp.appendingPathComponent("codesign0")
        guard FileManager.default.fileExists(atPath: certFile.path) else { return nil }

        let ssl = Process()
        let out = Pipe()
        ssl.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        ssl.arguments = ["x509", "-inform", "DER", "-in", certFile.path, "-noout", "-fingerprint", "-sha256"]
        ssl.standardOutput = out
        ssl.standardError = Pipe()
        do {
            try ssl.run()
            ssl.waitUntilExit()
            let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            guard let eq = text.firstIndex(of: "=") else { return nil }
            let hex = text[text.index(after: eq)...]
                .replacingOccurrences(of: ":", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            return hex.count == 64 ? hex : nil
        } catch {
            return nil
        }
    }

    /// Verifies that an app bundle's leaf signing certificate matches the pinned SHA-256 fingerprint.
    public static func verifyPinnedCertificate(appPath: String, expectedSHA256: String = Brand.pinnedMacCertSHA256) -> Bool {
        guard let actual = extractLeafCertSHA256(appPath: appPath) else { return false }
        return BridgeSecurity.constantTimeEquals(actual.lowercased(), expectedSHA256.lowercased())
    }
}
