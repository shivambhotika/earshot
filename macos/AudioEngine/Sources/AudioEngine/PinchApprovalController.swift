import Foundation
import AVFoundation
import MediaPlayer

public enum PinchAction: Equatable, Sendable {
    case approve(approvalID: String)
    case deny(approvalID: String)
    case readDetails(approvalID: String)
    case timedOut(approvalID: String)
}

/// Captures universal Bluetooth earbud AVRCP gestures (CMF Buds: Double-tap = Next Track, Triple-tap = Previous Track;
/// Nothing Ear: Double-pinch = Next Track, Triple-pinch = Previous Track) strictly during an active approval window.
///
/// Key macOS requirement: To receive AVRCP media remote events instead of Spotify/Chrome stealing them,
/// the app MUST claim `MPNowPlayingInfoCenter` + play a silent audio keep-alive buffer during the window,
/// then release both immediately when resolved or timed out.
public final class PinchApprovalController: @unchecked Sendable {
    public var onAction: ((PinchAction) -> Void)?
    public private(set) var activeApprovalID: String?

    private let queue = DispatchQueue(label: "com.nothingpilot.audio.pinch")
    private var timeoutWorkItem: DispatchWorkItem?
    private var nextTarget: Any?
    private var prevTarget: Any?
    private var playPauseTarget: Any?

    // Silent keep-alive audio engine so macOS routes Bluetooth AVRCP taps directly to Nothing Pilot
    private let keepAliveEngine = AVAudioEngine()
    private let keepAlivePlayer = AVAudioPlayerNode()
    private var isKeepAliveWired = false

    public init() {}

    public func beginWindow(for approvalID: String, title: String = "Nothing Pilot Approval", duration: TimeInterval = 15.0) {
        queue.async {
            self.endWindowLocked(emitTimeout: false)
            self.activeApprovalID = approvalID
            self.startSilentKeepAlive()

            DispatchQueue.main.async {
                let infoCenter = MPNowPlayingInfoCenter.default()
                infoCenter.nowPlayingInfo = [
                    MPMediaItemPropertyTitle: title,
                    MPMediaItemPropertyArtist: "Double-tap Approve • Triple-tap Deny",
                    MPNowPlayingInfoPropertyPlaybackRate: 1.0,
                    MPMediaItemPropertyPlaybackDuration: duration
                ]
                infoCenter.playbackState = .playing

                let center = MPRemoteCommandCenter.shared()
                center.nextTrackCommand.isEnabled = true
                center.previousTrackCommand.isEnabled = true
                center.togglePlayPauseCommand.isEnabled = true

                self.nextTarget = center.nextTrackCommand.addTarget { [weak self] _ in
                    self?.handleGesture(.approve)
                    return .success
                }
                self.prevTarget = center.previousTrackCommand.addTarget { [weak self] _ in
                    self?.handleGesture(.deny)
                    return .success
                }
                self.playPauseTarget = center.togglePlayPauseCommand.addTarget { [weak self] _ in
                    self?.handleGesture(.readDetails)
                    return .success
                }
            }

            let timeout = DispatchWorkItem { [weak self] in
                self?.endWindowLocked(emitTimeout: true)
            }
            self.timeoutWorkItem = timeout
            self.queue.asyncAfter(deadline: .now() + duration, execute: timeout)
        }
    }

    public func cancelWindow() {
        queue.async {
            self.endWindowLocked(emitTimeout: false)
        }
    }

    private enum GestureKind { case approve, deny, readDetails }

    private func handleGesture(_ kind: GestureKind) {
        queue.async {
            guard let id = self.activeApprovalID else { return }
            switch kind {
            case .approve:
                self.endWindowLocked(emitTimeout: false)
                self.onAction?(.approve(approvalID: id))
            case .deny:
                self.endWindowLocked(emitTimeout: false)
                self.onAction?(.deny(approvalID: id))
            case .readDetails:
                self.onAction?(.readDetails(approvalID: id))
            }
        }
    }

    private func startSilentKeepAlive() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        if !isKeepAliveWired {
            keepAliveEngine.attach(keepAlivePlayer)
            keepAliveEngine.connect(keepAlivePlayer, to: keepAliveEngine.mainMixerNode, format: format)
            isKeepAliveWired = true
        }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100) else { return }
        buffer.frameLength = 44100
        if let ch0 = buffer.floatChannelData?[0], let ch1 = buffer.floatChannelData?[1] {
            memset(ch0, 0, 44100 * MemoryLayout<Float>.size)
            memset(ch1, 0, 44100 * MemoryLayout<Float>.size)
        }
        do {
            if !keepAliveEngine.isRunning { try keepAliveEngine.start() }
            keepAlivePlayer.stop()
            keepAlivePlayer.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
            keepAlivePlayer.play()
        } catch {
            // Headless environment without audio hardware
        }
    }

    private func stopSilentKeepAlive() {
        keepAlivePlayer.stop()
        if keepAliveEngine.isRunning {
            keepAliveEngine.stop()
        }
    }

    private func endWindowLocked(emitTimeout: Bool) {
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        let previousID = activeApprovalID
        activeApprovalID = nil
        stopSilentKeepAlive()

        DispatchQueue.main.async {
            let center = MPRemoteCommandCenter.shared()
            if let t = self.nextTarget { center.nextTrackCommand.removeTarget(t); self.nextTarget = nil }
            if let t = self.prevTarget { center.previousTrackCommand.removeTarget(t); self.prevTarget = nil }
            if let t = self.playPauseTarget { center.togglePlayPauseCommand.removeTarget(t); self.playPauseTarget = nil }
            center.nextTrackCommand.isEnabled = false
            center.previousTrackCommand.isEnabled = false
            center.togglePlayPauseCommand.isEnabled = false

            let infoCenter = MPNowPlayingInfoCenter.default()
            infoCenter.playbackState = .stopped
            infoCenter.nowPlayingInfo = nil
        }

        if emitTimeout, let previousID {
            onAction?(.timedOut(approvalID: previousID))
        }
    }
}
