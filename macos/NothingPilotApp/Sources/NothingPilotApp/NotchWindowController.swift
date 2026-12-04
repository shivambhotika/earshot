import AppKit
import SwiftUI

/// Borderless, floating NSPanel anchored flush to the MacBook notch (or top-center on external displays).
@MainActor
public final class NotchWindowController {
    private let panel: NSPanel
    private let store: PilotStore
    private let collapsedSize = NSSize(width: 248, height: 34)
    private let expandedSize = NSSize(width: 440, height: 360)

    public init(store: PilotStore) {
        self.store = store

        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: collapsedSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isMovable = false
        panel.hidesOnDeactivate = false

        self.panel = panel

        let rootView = NotchCockpitView(
            store: store,
            onExpandChanged: { [weak self] expanded in
                self?.resize(expanded: expanded)
            }
        )
        panel.contentView = NSHostingView(rootView: rootView)
        positionPanel(size: collapsedSize, animated: false)
    }

    public func show() {
        panel.orderFrontRegardless()
    }

    public func toggleExpanded() {
        store.isExpanded.toggle()
        resize(expanded: store.isExpanded)
    }

    public func resize(expanded: Bool) {
        let targetSize = expanded ? expandedSize : collapsedSize
        positionPanel(size: targetSize, animated: true)
    }

    private func positionPanel(size: NSSize, animated: Bool) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let frame = screen.frame
        let x = frame.midX - (size.width / 2.0)
        // Flush with the top edge of the screen so it merges seamlessly with the MacBook notch.
        let y = frame.maxY - size.height
        let targetRect = NSRect(x: x, y: y, width: size.width, height: size.height)

        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(targetRect, display: true)
            }
        } else {
            panel.setFrame(targetRect, display: true)
        }
    }
}
