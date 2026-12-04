import AppKit
import SwiftUI

/// Borderless, flat NSPanel anchored flush to the MacBook notch (Nothing Design System v3.0: no shadows, ease-out only).
@MainActor
public final class NotchWindowController {
    private let panel: NSPanel
    private let store: PilotStore
    private let collapsedSize = NSSize(width: 256, height: 34)
    private let expandedSize = NSSize(width: 460, height: 420)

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
        panel.hasShadow = false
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
        let y = frame.maxY - size.height
        let targetRect = NSRect(x: x, y: y, width: size.width, height: size.height)

        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.20
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1.0)
                panel.animator().setFrame(targetRect, display: true)
            }
        } else {
            panel.setFrame(targetRect, display: true)
        }
    }
}
