import Foundation
import AVFoundation

public enum LocalTTSBackend: String, CaseIterable, Identifiable, Sendable {
    case appleNeural = "Apple Neural (0 MB)"
    case kokoroLocal = "Kokoro-82M (int8)"

    public var id: String { rawValue }
}

/// 100% Free, Local, Offline TTS Engine supporting:
/// 1. Built-in macOS Neural `AVSpeechSynthesizer` (0 MB, instant)
/// 2. Downloaded **Kokoro-82M (int8 ONNX)** via `tools/kokoro-speak.py` + `uv` (non-blocking & instantly interruptible!)
public final class LocalTTSEngine: NSObject, @unchecked Sendable {
    public var backend: LocalTTSBackend = .appleNeural
    public var speechRate: Float = 0.51
    public var kokoroScriptPath: String?

    private let synthesizer = AVSpeechSynthesizer()
    private let queue = DispatchQueue(label: "com.nothingpilot.audio.tts")
    private let procLock = NSLock()
    private var batchedCompletions: [String] = []
    private var batchWorkItem: DispatchWorkItem?
    private var activeKokoroProcess: Process?

    public override init() {
        super.init()
        var candidates: [String] = []
        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("tools/kokoro-speak.py").path)
        }
        candidates.append(FileManager.default.currentDirectoryPath + "/tools/kokoro-speak.py")
        self.kokoroScriptPath = candidates.first { FileManager.default.fileExists(atPath: $0) }
    }

    public static var kokoroModelDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("NothingPilot/models/kokoro-82m", isDirectory: true)
    }

    public static var isKokoroInstalled: Bool {
        FileManager.default.fileExists(atPath: kokoroModelDirectory.appendingPathComponent("kokoro-v1.0.int8.onnx").path)
            || FileManager.default.fileExists(atPath: kokoroModelDirectory.appendingPathComponent("kokoro-v1.0.onnx").path)
    }

    public func speakNow(_ text: String, interrupt: Bool = false) {
        if interrupt {
            terminateActiveKokoro()
        }
        queue.async {
            if interrupt && self.synthesizer.isSpeaking {
                self.synthesizer.stopSpeaking(at: .immediate)
            }

            if self.backend == .kokoroLocal,
               Self.isKokoroInstalled,
               let script = self.kokoroScriptPath,
               self.launchKokoroAsync(text: text, scriptPath: script) {
                return
            }

            self.speakWithApple(text)
        }
    }

    private func speakWithApple(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = preferredVoice()
        utterance.rate = speechRate
        utterance.pitchMultiplier = 1.0
        synthesizer.speak(utterance)
    }

    /// Launches Kokoro asynchronously WITHOUT blocking `queue`, so `stop()` interrupts immediately (<10ms).
    private func launchKokoroAsync(text: String, scriptPath: String) -> Bool {
        let uvPath = "/opt/homebrew/bin/uv"
        guard FileManager.default.isExecutableFile(atPath: uvPath) else { return false }

        terminateActiveKokoro()

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: uvPath)
        proc.arguments = ["run", "--quiet", "--with", "kokoro-onnx", "--with", "soundfile", "python3", scriptPath, text]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        proc.environment = env
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()

        proc.terminationHandler = { [weak self] finished in
            guard let self else { return }
            self.procLock.lock()
            if self.activeKokoroProcess === finished {
                self.activeKokoroProcess = nil
            }
            self.procLock.unlock()
            // Fallback to Apple Neural if Kokoro exited abnormally (and wasn't intentionally killed by SIGTERM)
            if finished.terminationStatus != 0 && finished.terminationReason == .exit {
                self.queue.async { self.speakWithApple(text) }
            }
        }

        do {
            try proc.run()
            procLock.lock()
            activeKokoroProcess = proc
            procLock.unlock()
            return true
        } catch {
            return false
        }
    }

    private func terminateActiveKokoro() {
        procLock.lock()
        let proc = activeKokoroProcess
        activeKokoroProcess = nil
        procLock.unlock()
        if let proc, proc.isRunning {
            proc.terminate()
        }
    }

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
        terminateActiveKokoro()
        queue.async {
            self.batchWorkItem?.cancel()
            self.batchedCompletions.removeAll()
            if self.synthesizer.isSpeaking {
                self.synthesizer.stopSpeaking(at: .immediate)
            }
        }
    }

    private func preferredVoice() -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") }
        if let premium = voices.first(where: { $0.quality == .premium }) { return premium }
        if let enhanced = voices.first(where: { $0.quality == .enhanced }) { return enhanced }
        return AVSpeechSynthesisVoice(language: "en-US")
    }
}
