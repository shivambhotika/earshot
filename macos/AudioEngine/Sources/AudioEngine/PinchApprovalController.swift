import Foundation
import AVFoundation
import MediaPlayer

public enum AVRCPCommandKind: String, CaseIterable, Identifiable, Sendable {
    case nextTrack = "NEXT TRACK"
    case previousTrack = "PREV TRACK"
    case playPause = "PLAY / PAUSE"

    public var id: String { rawValue }
}

public enum GestureMappedAction: String, CaseIterable, Identifiable, Sendable {
    case approve = "APPROVE"
    case deny = "DENY"
    case readDetails = "READ DETAILS"
    case ignore = "OFF"

    public var id: String { rawValue }
}

public struct EarbudGestureMapping: Equatable, Sendable {
    public var nextTrack: GestureMappedAction
    public var previousTrack: GestureMappedAction
    public var playPause: GestureMappedAction

    public init(
        nextTrack: GestureMappedAction = .approve,
        previousTrack: GestureMappedAction = .deny,
        playPause: GestureMappedAction = .readDetails
    ) {
        self.nextTrack = nextTrack
        self.previousTrack = previousTrack
        self.playPause = playPause
    }

    public func action(for command: AVRCPCommandKind) -> GestureMappedAction {
        switch command {
        case .nextTrack: return nextTrack
        case .previousTrack: return previousTrack
        case .playPause: return playPause
        }
    }
}

public enum PinchAction: Equatable, Sendable {
    case approve(approvalID: String)
    case deny(approvalID: String)
    case readDetails(approvalID: String)
    case timedOut(approvalID: String)
    case calibrationDetected(command: AVRCPCommandKind, mappedAction: GestureMappedAction)
}

/// Captures universal Bluetooth earbud AVRCP gestures (Next Track / Previous Track / Play-Pause)
/// with user-customizable mapping AND a live Tap Calibration Test mode.
public final class PinchApprovalController: @unchecked Sendable {
    public var onAction: ((PinchAction) -> Void)?
    public var mapping = EarbudGestureMapping()
    public private(set) var activeApprovalID: String?
    public private(set) var isCalibrating = false

    private let queue = DispatchQueue(label: "com.nothingpilot.audio.pinch")
    private var timeoutWorkItem: DispatchWorkItem?
    private var nextTarget: Any?
    private var prevTarget: Any?
    private var playPauseTarget: Any?

    private let keepAliveEngine = AVAudioEngine()
    private let keepAlivePlayer = AVAudioPlayerNode()
    private var isKeepAliveWired = false

    public init() {}

    public func beginWindow(for approvalID: String, title: String = "Nothing Pilot Approval", duration: TimeInterval = 15.0) {
        queue.async {
            self.endWindowLocked(emitTimeout: false)
            self.isCalibrating = false
            self.activeApprovalID = approvalID
            self.activateMediaSession(title: title, subtitle: "Tap earbud to respond", duration: duration)
        }
    }

    /// Opens a 12-second live Tap Calibration window so users can tap Left or Right bud
    /// and immediately see which AVRCP signal that bud sends to macOS!
    public func beginCalibration(duration: TimeInterval = 12.0) {
        queue.async {
            self.endWindowLocked(emitTimeout: false)
            self.isCalibrating = true
            self.activeApprovalID = "calibration"
            self.activateMediaSession(title: "Nothing Pilot Tap Test", subtitle: "Tap Left or Right bud now", duration: duration)
        }
    }

    public func cancelWindow() {
        queue.async {
            self.endWindowLocked(emitTimeout: false)
        }
    }

    private func activateMediaSession(title: String, subtitle: String, duration: TimeInterval) {
        startSilentKeepAlive()

        DispatchQueue.main.async {
            let infoCenter = MPNowPlayingInfoCenter.default()
            infoCenter.nowPlayingInfo = [
                MPMediaItemPropertyTitle: title,
                MPMediaItemPropertyArtist: subtitle,
                MPNowPlayingInfoPropertyPlaybackRate: 1.0,
                MPMediaItemPropertyPlaybackDuration: duration
            ]
            infoCenter.playbackState = .playing

            let center = MPRemoteCommandCenter.shared()
            center.nextTrackCommand.isEnabled = true
            center.previousTrackCommand.isEnabled = true
            center.togglePlayPauseCommand.isEnabled = true

            self.nextTarget = center.nextTrackCommand.addTarget { [weak self] _ in
                self?.handleAVRCP(.nextTrack)
                return .success
            }
            self.prevTarget = center.previousTrackCommand.addTarget { [weak self] _ in
                self?.handleAVRCP(.previousTrack)
                return .success
            }
            self.playPauseTarget = center.togglePlayPauseCommand.addTarget { [weak self] _ in
                self?.handleAVRCP(.playPause)
                return .success
            }
        }

        let timeout = DispatchWorkItem { [weak self] in
            self?.endWindowLocked(emitTimeout: true)
        }
        self.timeoutWorkItem = timeout
        self.queue.asyncAfter(deadline: .now() + duration, execute: timeout)
    }

    private func handleAVRCP(_ command: AVRCPCommandKind) {
        queue.async {
            guard let id = self.activeApprovalID else { return }
            let mapped = self.mapping.action(for: command)

            if self.isCalibrating {
                self.onAction?(.calibrationDetected(command: command, mappedAction: mapped))
                return
            }

            switch mapped {
            case .approve:
                self.endWindowLocked(emitTimeout: false)
                self.onAction?(.approve(approvalID: id))
            case .deny:
                self.endWindowLocked(emitTimeout: false)
                self.onAction?(.deny(approvalID: id))
            case .readDetails:
                self.onAction?(.readDetails(approvalID: id))
            case .ignore:
                break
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
        } catch {}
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
        let wasCalibrating = isCalibrating
        activeApprovalID = nil
        isCalibrating = false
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

        if emitTimeout, let previousID, !wasCalibrating {
            onAction?(.timedOut(approvalID: previousID))
        }
    }
}
