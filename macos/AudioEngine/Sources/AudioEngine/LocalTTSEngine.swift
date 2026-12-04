import Foundation
import AVFoundation

public enum LocalTTSBackend: String, CaseIterable, Identifiable, Sendable {
    case appleNeural = "macOS Neural (Built-in)"
    case kokoroLocal = "Kokoro-82M (Local ONNX)"

    public var id: String { rawValue }
}

/// 100% Free, Local, Offline TTS Engine with smart 4-second completion batching.
public final class LocalTTSEngine: NSObject, @unchecked Sendable {
    public var backend: LocalTTSBackend = .appleNeural
    public var speechRate: Float = 0.51

    private let synthesizer = AVSpeechSynthesizer()
    private let queue = DispatchQueue(label: "com.nothingpilot.audio.tts")
    private var batchedCompletions: [String] = []
    private var batchWorkItem: DispatchWorkItem?

    public override init() {
        super.init()
    }

    public static var kokoroModelDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("NothingPilot/models/kokoro-82m", isDirectory: true)
    }

    public static var isKokoroInstalled: Bool {
        FileManager.default.fileExists(atPath: kokoroModelDirectory.appendingPathComponent("kokoro-v1.0.onnx").path)
    }

    /// Speaks an urgent prompt immediately (canceling lower-priority chatter if needed).
    public func speakNow(_ text: String, interrupt: Bool = false) {
        queue.async {
            if interrupt && self.synthesizer.isSpeaking {
                self.synthesizer.stopSpeaking(at: .immediate)
            }
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = self.preferredVoice()
            utterance.rate = self.speechRate
            utterance.pitchMultiplier = 1.0
            self.synthesizer.speak(utterance)
        }
    }

    /// Coalesces multiple agent completion notifications within a 4-second window to prevent spam.
    public func announceCompletion(agentName: String, repoName: String, debounceSeconds: TimeInterval = 4.0) {
        queue.async {
            let label = repoName.isEmpty ? agentName : "\(agentName) in \(repoName)"
            self.batchedCompletions.append(label)
            self.batchWorkItem?.cancel()

            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                let items = self.batchedCompletions
                self.batchedCompletions.removeAll()
                let message = Self.formatBatchedCompletions(items)
                if !message.isEmpty {
                    self.speakNow(message, interrupt: false)
                }
            }
            self.batchWorkItem = work
            self.queue.asyncAfter(deadline: .now() + debounceSeconds, execute: work)
        }
    }

    public static func formatBatchedCompletions(_ items: [String]) -> String {
        guard !items.isEmpty else { return "" }
        if items.count == 1 {
            return "\(items[0]) finished."
        }
        return "\(items.count) agents finished."
    }

    public func stop() {
        queue.async {
            self.batchWorkItem?.cancel()
            self.batchedCompletions.removeAll()
            self.synthesizer.stopSpeaking(at: .immediate)
        }
    }

    private func preferredVoice() -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") }
        if let premium = voices.first(where: { $0.quality == .premium }) { return premium }
        if let enhanced = voices.first(where: { $0.quality == .enhanced }) { return enhanced }
        return AVSpeechSynthesisVoice(language: "en-US")
    }
}
