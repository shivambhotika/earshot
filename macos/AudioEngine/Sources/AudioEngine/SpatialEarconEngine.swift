import Foundation
import AVFoundation

public enum EarconCue: String, Sendable {
    /// Left ear soft blip — agent completed a task.
    case agentDoneLeft
    /// Right ear rising double-tone — agent waiting for approval.
    case approvalRight
    /// Center low pulse — error or elevated/critical risk.
    case riskCenter
    /// Crisp mechanical confirmation click.
    case approvedClick
    /// Soft descending dismiss tick.
    case deniedTick
}

/// A1 Spatial Earcons: Pure Swift stereo-panned percussive tones (Nothing OS sound aesthetic, 0 external audio files).
public final class SpatialEarconEngine: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let sampleRate: Double = 44100
    private let queue = DispatchQueue(label: "com.nothingpilot.audio.earcons")
    private var isStarted = false

    public init() {
        engine.attach(player)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        engine.connect(player, to: engine.mainMixerNode, format: format)
    }

    public func play(_ cue: EarconCue) {
        queue.async {
            self.ensureStarted()
            let buffer = self.synthesize(cue)
            self.player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
            if !self.player.isPlaying {
                self.player.play()
            }
        }
    }

    private func ensureStarted() {
        guard !isStarted else { return }
        do {
            try engine.start()
            isStarted = true
        } catch {
            // Headless / CI environment without audio hardware — fail silently
        }
    }

    private func synthesize(_ cue: EarconCue) -> AVAudioPCMBuffer {
        switch cue {
        case .agentDoneLeft:
            return makeTone(notes: [(660, 0.09, 0.0)], pan: -0.85, volume: 0.22)
        case .approvalRight:
            return makeTone(notes: [(740, 0.08, 0.0), (988, 0.11, 0.11)], pan: 0.85, volume: 0.26)
        case .riskCenter:
            return makeTone(notes: [(240, 0.16, 0.0), (190, 0.18, 0.18)], pan: 0.0, volume: 0.28)
        case .approvedClick:
            return makeTone(notes: [(1175, 0.05, 0.0), (1568, 0.07, 0.06)], pan: 0.0, volume: 0.20)
        case .deniedTick:
            return makeTone(notes: [(440, 0.07, 0.0), (311, 0.09, 0.08)], pan: 0.0, volume: 0.20)
        }
    }

    private func makeTone(
        notes: [(freq: Double, duration: Double, start: Double)],
        pan: Float,
        volume: Float
    ) -> AVAudioPCMBuffer {
        let totalDuration = notes.map { $0.start + $0.duration }.max() ?? 0.15
        let frameCount = AVAudioFrameCount(totalDuration * sampleRate)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
        buffer.frameLength = frameCount

        guard let left = buffer.floatChannelData?[0], let right = buffer.floatChannelData?[1] else {
            return buffer
        }
        memset(left, 0, Int(frameCount) * MemoryLayout<Float>.size)
        memset(right, 0, Int(frameCount) * MemoryLayout<Float>.size)

        // Equal-power stereo panning (-1.0 left ... +1.0 right)
        let angle = Double(pan + 1.0) * (.pi / 4.0)
        let leftGain = Float(cos(angle)) * volume
        let rightGain = Float(sin(angle)) * volume

        for note in notes {
            let startSample = Int(note.start * sampleRate)
            let count = Int(note.duration * sampleRate)
            for i in 0..<count {
                let idx = startSample + i
                guard idx < Int(frameCount) else { break }
                let t = Double(i) / sampleRate
                // Crisp percussive envelope (fast 4ms attack, smooth exponential decay)
                let attack = min(1.0, t / 0.004)
                let decay = exp(-t / max(0.03, note.duration * 0.45))
                let env = Float(attack * decay)
                let sample = Float(sin(2.0 * .pi * note.freq * t)) * env
                left[idx] += sample * leftGain
                right[idx] += sample * rightGain
            }
        }
        return buffer
    }
}
