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
    public var onKokoroFallback: ((String) -> Void)?
    public private(set) var lastKokoroErrorLine: String? = nil

    private let synthesizer = AVSpeechSynthesizer()
    private let queue = DispatchQueue(label: "com.nothingpilot.audio.tts")
    private let procLock = NSLock()
    private var batchedCompletions: [String] = []
    private var batchWorkItem: DispatchWorkItem?
    private var activeKokoroProcess: Process?
    private var notifiedFallbackThisSession = false

    public static var kokoroVenvPythonPath: String {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("NothingPilot/kokoro-venv/bin/python").path
    }

    public static var kokoroLogURL: URL {
        let logs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/NothingPilot", isDirectory: true)
        return logs.appendingPathComponent("kokoro.log")
    }

    public func currentKokoroStatus() -> KokoroStatus {
        let venvExists = FileManager.default.isExecutableFile(atPath: Self.kokoroVenvPythonPath)
        let uvPath = KokoroDiscovery.findUV()
        return KokoroDiscovery.evaluateStatus(
            uvPath: uvPath,
            venvPythonExists: venvExists,
            modelDir: Self.kokoroModelDirectory.path,
            modelFilesExist: Self.isKokoroInstalled,
            lastErrorLine: lastKokoroErrorLine
        )
    }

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
    /// Prefers offline `kokoro-venv/bin/python` (zero `uv`, zero network) before multi-path `uv`.
    private func launchKokoroAsync(text: String, scriptPath: String) -> Bool {
        let venvPy = Self.kokoroVenvPythonPath
        let useVenv = FileManager.default.isExecutableFile(atPath: venvPy)
        let uvPath = useVenv ? nil : KokoroDiscovery.findUV()
        guard useVenv || uvPath != nil else {
            notifyFallbackOnce("UV NOT FOUND")
            return false
        }

        terminateActiveKokoro()

        let proc = Process()
        if useVenv {
            proc.executableURL = URL(fileURLWithPath: venvPy)
            proc.arguments = [scriptPath, text]
        } else {
            proc.executableURL = URL(fileURLWithPath: uvPath!)
            proc.arguments = ["run", "--quiet", "--with", "kokoro-onnx", "--with", "soundfile", "python3", scriptPath, text]
        }
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(NSHomeDirectory())/.local/bin:\(NSHomeDirectory())/.cargo/bin:/usr/bin:/bin"
        proc.environment = env
        proc.standardOutput = Pipe()
        let errPipe = Pipe()
        proc.standardError = errPipe

        proc.terminationHandler = { [weak self] finished in
            guard let self else { return }
            self.procLock.lock()
            if self.activeKokoroProcess === finished {
                self.activeKokoroProcess = nil
            }
            self.procLock.unlock()
            if finished.terminationStatus != 0 && finished.terminationReason == .exit {
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let errStr = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                let firstLine = errStr.split(separator: "\n").first.map(String.init) ?? "exit \(finished.terminationStatus)"
                self.lastKokoroErrorLine = firstLine
                self.appendKokoroErrorLog(firstLine)
                self.notifyFallbackOnce(firstLine)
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
            let msg = error.localizedDescription
            lastKokoroErrorLine = msg
            appendKokoroErrorLog(msg)
            notifyFallbackOnce(msg)
            return false
        }
    }

    private func notifyFallbackOnce(_ reason: String) {
        if !notifiedFallbackThisSession {
            notifiedFallbackThisSession = true
            onKokoroFallback?(reason)
        }
    }

    private func appendKokoroErrorLog(_ line: String) {
        // Errors only — NEVER log spoken text!
        let url = Self.kokoroLogURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let entry = "[\(ISO8601DateFormatter().string(from: Date()))] \(line)\n"
        if let fh = try? FileHandle(forWritingTo: url) {
            _ = try? fh.seekToEnd()
            try? fh.write(contentsOf: Data(entry.utf8))
            try? fh.close()
        } else {
            try? entry.write(to: url, atomically: true, encoding: .utf8)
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
