import Foundation
import AVFoundation
import MediaPlayer

public enum AVRCPCommandKind: String, CaseIterable, Identifiable, Sendable {
    case nextTrack = "NEXT TRACK"
    case previousTrack = "PREV TRACK"
    case playPause = "PLAY / PAUSE"

    public var id: String { rawValue }
}

public enum GestureMappedAction: String, CaseIterable, Identifiable, Sendable, Codable {
    case approve = "APPROVE"
    case deny = "DENY"
    case readDetails = "READ DETAILS"
    case ignore = "OFF"

    public var id: String { rawValue }
}

public struct EarbudGestureMapping: Equatable, Sendable, Codable {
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
    /// First approve tap received — user must tap approve again within 1.5s to confirm.
    case approveFirstTap(approvalID: String)
    /// Second approve tap confirmed — holding approval for 3s undo window (deny cancels).
    case approvePendingUndo(approvalID: String)
    /// Deny received during the 3s undo window — approval cancelled safely.
    case approveUndone(approvalID: String)
    /// Final committed approval after 3s undo window elapsed.
    case approve(approvalID: String)
    case deny(approvalID: String)
    case readDetails(approvalID: String)
    case timedOut(approvalID: String)
    case calibrationDetected(command: AVRCPCommandKind, mappedAction: GestureMappedAction)
}

/// Captures universal Bluetooth earbud AVRCP gestures with:
/// - Music guard (`shouldOpenWindow` returns `false` when music is playing so a music skip never approves a command).
/// - Double-confirm approve gesture within 1.5s ("tap again to confirm").
/// - 3-second undo window (deny gesture inside 3s cancels the pending approval before releasing the hook).
public final class PinchApprovalController: @unchecked Sendable {
    public var onAction: ((PinchAction) -> Void)?
    public var mapping = EarbudGestureMapping()
    public var doubleConfirmWindow: TimeInterval = 1.5
    public var undoWindow: TimeInterval = 3.0
    public private(set) var activeApprovalID: String?
    public private(set) var isCalibrating = false

    private let queue = DispatchQueue(label: "com.nothingpilot.audio.pinch")
    private var timeoutWorkItem: DispatchWorkItem?
    private var confirmResetWorkItem: DispatchWorkItem?
    private var undoCommitWorkItem: DispatchWorkItem?
    private var awaitingSecondApproveTap = false
    private var pendingUndoApprovalID: String?

    private var nextTarget: Any?
    private var prevTarget: Any?
    private var playPauseTarget: Any?

    private let keepAliveEngine = AVAudioEngine()
    private let keepAlivePlayer = AVAudioPlayerNode()
    private var isKeepAliveWired = false

    public init() {}

    /// Pure decision helper: never open the media-remote hijack window while music is playing.
    public static func shouldOpenWindow(
        isMediaPlaying: Bool,
        allowsGesture: Bool,
        audioModeAllows: Bool,
        canPlayAudio: Bool
    ) -> Bool {
        guard !isMediaPlaying else { return false }
        return allowsGesture && audioModeAllows && canPlayAudio
    }

    public func beginWindow(for approvalID: String, title: String = "Nothing Pilot Approval", duration: TimeInterval = 30.0) {
        queue.async {
            self.endWindowLocked(emitTimeout: false)
            self.isCalibrating = false
            self.activeApprovalID = approvalID
            self.activateMediaSession(title: title, subtitle: "Tap earbud to respond", duration: duration)
        }
    }

    public func beginCalibration(duration: TimeInterval = 30.0) {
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

    /// Exposed for unit testing gesture confirmation & undo state machine without hardware AVRCP.
    public func simulateAVRCP(_ command: AVRCPCommandKind) {
        handleAVRCP(command)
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

            // If we are inside the 3-second undo window, a deny gesture cancels the approval!
            if let undoID = self.pendingUndoApprovalID {
                if mapped == .deny {
                    self.undoCommitWorkItem?.cancel()
                    self.undoCommitWorkItem = nil
                    self.pendingUndoApprovalID = nil
                    self.awaitingSecondApproveTap = false
                    self.onAction?(.approveUndone(approvalID: undoID))
                }
                return
            }

            switch mapped {
            case .approve:
                if !self.awaitingSecondApproveTap {
                    // First tap: require second approve tap within `doubleConfirmWindow` (1.5s)
                    self.awaitingSecondApproveTap = true
                    self.confirmResetWorkItem?.cancel()
                    let reset = DispatchWorkItem { [weak self] in
                        self?.awaitingSecondApproveTap = false
                    }
                    self.confirmResetWorkItem = reset
                    self.queue.asyncAfter(deadline: .now() + self.doubleConfirmWindow, execute: reset)
                    self.onAction?(.approveFirstTap(approvalID: id))
                } else {
                    // Second tap confirmed: hold for `undoWindow` (3s) before committing approval!
                    self.awaitingSecondApproveTap = false
                    self.confirmResetWorkItem?.cancel()
                    self.confirmResetWorkItem = nil
                    self.pendingUndoApprovalID = id
                    self.onAction?(.approvePendingUndo(approvalID: id))

                    let commit = DispatchWorkItem { [weak self] in
                        guard let self, self.pendingUndoApprovalID == id else { return }
                        self.pendingUndoApprovalID = nil
                        self.endWindowLocked(emitTimeout: false)
                        self.onAction?(.approve(approvalID: id))
                    }
                    self.undoCommitWorkItem = commit
                    self.queue.asyncAfter(deadline: .now() + self.undoWindow, execute: commit)
                }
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
        confirmResetWorkItem?.cancel()
        confirmResetWorkItem = nil
        undoCommitWorkItem?.cancel()
        undoCommitWorkItem = nil
        awaitingSecondApproveTap = false
        pendingUndoApprovalID = nil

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
