import Foundation
import AVFoundation
import Speech

public enum VoiceIntent: Equatable, Sendable {
    case status
    case approve
    case deny
    case approveAllSafe
    case steer(agentHint: String?, instruction: String)
    case unknown(transcript: String)
}

/// Deterministic, zero-latency local intent parser for hands-free Voice Steering.
public enum VoiceIntentParser {
    public static func parse(_ rawTranscript: String) -> VoiceIntent {
        let trimmed = rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        guard !lower.isEmpty else { return .unknown(transcript: "") }

        if lower == "status" || lower.contains("what's running") || lower.contains("agent status") || lower.contains("what is pending") {
            return .status
        }
        if lower.contains("approve all safe") || lower.contains("approve safe") {
            return .approveAllSafe
        }
        if lower == "approve" || lower == "allow" || lower == "yes" || lower == "go ahead" {
            return .approve
        }
        if lower == "deny" || lower == "reject" || lower == "no" || lower == "cancel" || lower == "stop" {
            return .deny
        }
        if lower.hasPrefix("tell ") {
            let remainder = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if let toRange = remainder.range(of: " to ", options: .caseInsensitive) {
                let agent = String(remainder[..<toRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                let instruction = String(remainder[toRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                return .steer(agentHint: agent.isEmpty ? nil : agent, instruction: instruction)
            }
            return .steer(agentHint: nil, instruction: remainder)
        }
        return .unknown(transcript: trimmed)
    }
}

/// 100% Free, On-Device macOS Speech-to-Text listener using Apple's built-in `SFSpeechRecognizer`
/// (`requiresOnDeviceRecognition = true` — no cloud, no extra model download).
public final class LiveVoiceListener: @unchecked Sendable {
    public var onPartialTranscript: ((String) -> Void)?
    public var onFinalTranscript: ((String) -> Void)?
    public var onError: ((String) -> Void)?
    public private(set) var isListening = false

    private let audioEngine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var silenceTimer: Timer?
    private var latestTranscript = ""

    public init() {}

    public func startListening(maxDuration: TimeInterval = 6.0) {
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard let self else { return }
                guard status == .authorized else {
                    self.onError?("Speech recognition permission denied in System Settings.")
                    return
                }
                self.beginAudioSession(maxDuration: maxDuration)
            }
        }
    }

    public func stopListening() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isListening else { return }
            self.finishSession()
        }
    }

    private func beginAudioSession(maxDuration: TimeInterval) {
        stopIfNeeded()
        guard let recognizer, recognizer.isAvailable else {
            onError?("On-device speech recognizer unavailable.")
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        self.recognitionRequest = request
        self.latestTranscript = ""

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak request] buffer, _ in
            request?.append(buffer)
        }

        do {
            audioEngine.prepare()
            try audioEngine.start()
            isListening = true
        } catch {
            onError?("Microphone unavailable: \(error.localizedDescription)")
            return
        }

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            if let result {
                let text = result.bestTranscription.formattedString
                self.latestTranscript = text
                DispatchQueue.main.async {
                    self.onPartialTranscript?(text)
                }
                if result.isFinal {
                    DispatchQueue.main.async {
                        self.finishSession()
                    }
                }
            } else if error != nil {
                DispatchQueue.main.async {
                    self.finishSession()
                }
            }
        }

        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: maxDuration, repeats: false) { [weak self] _ in
            self?.finishSession()
        }
    }

    private func finishSession() {
        let final = latestTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        stopIfNeeded()
        if !final.isEmpty {
            onFinalTranscript?(final)
        }
    }

    private func stopIfNeeded() {
        silenceTimer?.invalidate()
        silenceTimer = nil
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        isListening = false
    }
}
