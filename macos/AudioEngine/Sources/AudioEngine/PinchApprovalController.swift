import Foundation
import MediaPlayer

public enum PinchAction: Equatable, Sendable {
    case approve(approvalID: String)
    case deny(approvalID: String)
    case readDetails(approvalID: String)
    case timedOut(approvalID: String)
}

/// Captures universal earbud media gestures (Double-pinch = Next Track, Triple-pinch = Previous Track,
/// Single-pinch = Play/Pause) strictly during an active 15-second approval window.
public final class PinchApprovalController: @unchecked Sendable {
    public var onAction: ((PinchAction) -> Void)?
    public private(set) var activeApprovalID: String?

    private let queue = DispatchQueue(label: "com.nothingpilot.audio.pinch")
    private var timeoutWorkItem: DispatchWorkItem?
    private var nextTarget: Any?
    private var prevTarget: Any?
    private var playPauseTarget: Any?

    public init() {}

    public func beginWindow(for approvalID: String, duration: TimeInterval = 15.0) {
        queue.async {
            self.endWindowLocked(emitTimeout: false)
            self.activeApprovalID = approvalID

            DispatchQueue.main.async {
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

    private func endWindowLocked(emitTimeout: Bool) {
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        let previousID = activeApprovalID
        activeApprovalID = nil

        DispatchQueue.main.async {
            let center = MPRemoteCommandCenter.shared()
            if let t = self.nextTarget { center.nextTrackCommand.removeTarget(t); self.nextTarget = nil }
            if let t = self.prevTarget { center.previousTrackCommand.removeTarget(t); self.prevTarget = nil }
            if let t = self.playPauseTarget { center.togglePlayPauseCommand.removeTarget(t); self.playPauseTarget = nil }
        }

        if emitTimeout, let previousID {
            onAction?(.timedOut(approvalID: previousID))
        }
    }
}
