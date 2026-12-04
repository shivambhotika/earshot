import Foundation

public struct DiscoveredModel: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let role: String // "TTS" | "STT"
    public let path: String
    public let sizeMB: Int

    public init(name: String, role: String, path: String, sizeMB: Int) {
        self.id = path
        self.name = name
        self.role = role
        self.path = path
        self.sizeMB = sizeMB
    }
}

/// Scans standard macOS & open-source AI caches so Nothing Pilot automatically reuses
/// any Kokoro, Whisper, Moonshine, or Parakeet models the user already has installed.
public enum ModelOrchestrator {
    public static func discoverInstalledModels() -> [DiscoveredModel] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let searchRoots = [
            "\(home)/Library/Application Support/NothingPilot/models",
            "\(home)/.cache/huggingface/hub",
            "\(home)/.cache/whisper",
            "\(home)/.cache/mlx_audio",
            "\(home)/Library/Application Support/superwhisper",
            "/opt/homebrew/share/whisper-cpp"
        ]

        var found: [DiscoveredModel] = []
        var seen = Set<String>()

        for root in searchRoots {
            guard fm.fileExists(atPath: root),
                  let enumerator = fm.enumerator(atPath: root) else { continue }
            while let rel = enumerator.nextObject() as? String {
                // Keep scan fast (max depth 4)
                if rel.split(separator: "/").count > 4 {
                    enumerator.skipDescendants()
                    continue
                }
                let lower = rel.lowercased()
                let fullPath = (root as NSString).appendingPathComponent(rel)
                guard !seen.contains(fullPath) else { continue }

                var matchedName: String?
                var role: String?

                if lower.contains("kokoro") && lower.hasSuffix(".onnx") {
                    matchedName = "Kokoro-82M (ONNX)"
                    role = "TTS"
                } else if lower.hasPrefix("ggml-") && lower.hasSuffix(".bin") || (lower.contains("ggml-") && lower.hasSuffix(".bin")) {
                    let filename = (rel as NSString).lastPathComponent
                    matchedName = "Whisper (\(filename))"
                    role = "STT"
                } else if lower.contains("parakeet") && (lower.hasSuffix(".onnx") || lower.hasSuffix(".safetensors")) {
                    matchedName = "Parakeet TDT"
                    role = "STT"
                } else if lower.contains("moonshine") && (lower.hasSuffix(".onnx") || lower.hasSuffix(".safetensors")) {
                    matchedName = "Moonshine"
                    role = "STT"
                }

                if let matchedName, let role {
                    seen.insert(fullPath)
                    let attrs = try? fm.attributesOfItem(atPath: fullPath)
                    let bytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                    let mb = max(1, Int(bytes / (1024 * 1024)))
                    found.append(DiscoveredModel(name: matchedName, role: role, path: fullPath, sizeMB: mb))
                }
            }
        }
        return found.sorted { $0.role < $1.role }
    }

    public static func detectInstalledHarnesses() -> [String] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var list: [String] = []
        if fm.fileExists(atPath: "\(home)/.claude") { list.append("Claude Code") }
        if fm.fileExists(atPath: "\(home)/.codex") { list.append("Codex") }
        if fm.fileExists(atPath: "\(home)/.gemini") { list.append("Gemini / Antigravity") }
        if fm.fileExists(atPath: "\(home)/.cursor") { list.append("Cursor") }
        if fm.fileExists(atPath: "\(home)/.codeium/windsurf") { list.append("Windsurf") }
        return list
    }
}
