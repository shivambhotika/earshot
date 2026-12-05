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
    public let sha256: String
    public let sizeMB: Double?
    public let minMacOS: String?
    public let notes: [String]?
    public let changelogUrl: String?
    public let apkUrl: String?
    public let apk: ReleaseAPKMetadata?
    public let homebrewTap: Bool?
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

    /// Generates the standalone rollback-safe replacement helper script (Phase 6.2).
    public static func installHelperScript(
        pid: Int32,
        oldAppPath: String,
        newAppPath: String,
        rollbackDir: String,
        oldVersion: String
    ) -> String {
        """
        #!/usr/bin/env bash
        set -euo pipefail
        PID="\(pid)"
        OLD_APP="\(oldAppPath)"
        NEW_APP="\(newAppPath)"
        ROLLBACK_DIR="\(rollbackDir)"
        ROLLBACK_APP="$ROLLBACK_DIR/Nothing Pilot \(oldVersion).app"
        for _ in $(seq 1 40); do
          kill -0 "$PID" 2>/dev/null || break
          sleep 0.25
        done
        mkdir -p "$ROLLBACK_DIR"
        rm -rf "$ROLLBACK_DIR"/*
        if [ -d "$OLD_APP" ]; then
          mv "$OLD_APP" "$ROLLBACK_APP"
        fi
        mv "$NEW_APP" "$OLD_APP"
        xattr -dr com.apple.quarantine "$OLD_APP" 2>/dev/null || true
        open "$OLD_APP"
        """
    }
}
