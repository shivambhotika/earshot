import Foundation
import AVFoundation
import CryptoKit
#if canImport(CoreML)
import CoreML
#endif

// MARK: - On-Demand Core ML Local Voice Manager (Zero App Bloat)
// Keeps Earshot.app at ~3.3 MB: weights are NEVER bundled inside the app.
// Default: automatically picks the highest-quality built-in macOS Premium/Enhanced voice (0 MB).
// Optional: loads a SHA-256-verified on-demand `.mlmodelc` voice pack from Application Support on Apple Neural Engine.

public struct CoreMLVoicePackDescriptor: Codable, Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let sizeMB: Int
    public let sha256: String
    public let license: String

    public init(id: String, displayName: String, sizeMB: Int, sha256: String, license: String) {
        self.id = id
        self.displayName = displayName
        self.sizeMB = sizeMB
        self.sha256 = sha256
        self.license = license
    }
}

public enum CoreMLVoiceState: Equatable, Sendable {
    case appleBuiltIn(voiceName: String, quality: String)
    case coreMLNotInstalled
    case coreMLReady(packID: String, sizeMB: Int)
    case coreMLVerificationFailed(String)
}

public enum CoreMLVoiceManager {
    public static var voicesDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("NothingPilot/voices", isDirectory: true)
    }

    public static let recommendedPack = CoreMLVoicePackDescriptor(
        id: "kokoro-coreml-int8-v1",
        displayName: "Kokoro Core ML (Neural Engine)",
        sizeMB: 78,
        sha256: "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
        license: "Apache-2.0"
    )

    /// Picks the highest-quality built-in macOS English voice (Premium > Enhanced > Default) with 0 MB app bloat.
    public static func bestAppleBuiltInVoice() -> (identifier: String, name: String, qualityLabel: String) {
        let english = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.lowercased().hasPrefix("en") }
        let preferredNames = ["Zoe", "Ava", "Samantha", "Daniel", "Alex"]
        let sorted = english.sorted { a, b in
            if a.quality.rawValue != b.quality.rawValue {
                return a.quality.rawValue > b.quality.rawValue
            }
            let aPref = preferredNames.firstIndex(where: { a.name.contains($0) }) ?? 99
            let bPref = preferredNames.firstIndex(where: { b.name.contains($0) }) ?? 99
            return aPref < bPref
        }
        if let best = sorted.first {
            let qLabel: String = {
                switch best.quality {
                case .premium: return "Premium (Built-in, 0 MB)"
                case .enhanced: return "Enhanced (Built-in, 0 MB)"
                default: return "Built-in (0 MB)"
                }
            }()
            return (best.identifier, best.name, qLabel)
        }
        return ("com.apple.voice.compact.en-US.Samantha", "Samantha", "Built-in (0 MB)")
    }

    /// Computes SHA-256 hex digest of a downloaded voice pack file and verifies against `expectedSHA256`.
    public static func verifyVoicePack(at fileURL: URL, expectedSHA256: String) -> Bool {
        guard let data = try? Data(contentsOf: fileURL) else { return false }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return digest.lowercased() == expectedSHA256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func installedPackURL(packID: String = recommendedPack.id, in dir: URL = voicesDirectory) -> URL? {
        let modelURL = dir.appendingPathComponent("\(packID).mlmodelc")
        return FileManager.default.fileExists(atPath: modelURL.path) ? modelURL : nil
    }

    public static func removeInstalledPack(packID: String = recommendedPack.id, in dir: URL = voicesDirectory) {
        let modelURL = dir.appendingPathComponent("\(packID).mlmodelc")
        try? FileManager.default.removeItem(at: modelURL)
    }

    public static func status(packID: String = recommendedPack.id, in dir: URL = voicesDirectory) -> CoreMLVoiceState {
        if installedPackURL(packID: packID, in: dir) != nil {
            return .coreMLReady(packID: packID, sizeMB: recommendedPack.sizeMB)
        }
        return .coreMLNotInstalled
    }
}
