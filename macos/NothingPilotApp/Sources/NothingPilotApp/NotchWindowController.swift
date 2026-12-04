import AppKit
import SwiftUI

/// Measured hardware geometry of the MacBook camera notch (or 0 on external/non-notch screens).
public struct NotchGeometry: Equatable, Sendable {
    public let hasHardwareNotch: Bool
    public let notchHeight: CGFloat
    public let cutoutWidth: CGFloat

    public static func current(for screen: NSScreen? = NSScreen.main ?? NSScreen.screens.first) -> NotchGeometry {
        guard let screen else {
            return NotchGeometry(hasHardwareNotch: false, notchHeight: 0, cutoutWidth: 0)
        }
        let topInset = screen.safeAreaInsets.top
        guard topInset > 0 else {
            return NotchGeometry(hasHardwareNotch: false, notchHeight: 0, cutoutWidth: 0)
        }
        let leftWidth = screen.auxiliaryTopLeftArea?.width ?? 0
        let rightWidth = screen.auxiliaryTopRightArea?.width ?? 0
        let cutout = max(160, screen.frame.width - leftWidth - rightWidth)
        return NotchGeometry(hasHardwareNotch: true, notchHeight: topInset, cutoutWidth: cutout)
    }
}

/// Borderless, flat NSPanel anchored flush to the MacBook notch.
/// Leaves exact clearance around the hardware camera cutout in both Dormant Pill and Expanded Cockpit states.
@MainActor
public final class NotchWindowController {
    private let panel: NSPanel
    private let store: PilotStore
    private let geometry: NotchGeometry

    private var collapsedSize: NSSize {
        if geometry.hasHardwareNotch {
            // Left wing (82pt) + hardware camera cutout + Right wing (82pt)
            return NSSize(width: geometry.cutoutWidth + 164, height: max(32, geometry.notchHeight))
        }
        return NSSize(width: 260, height: 34)
    }

    private var expandedSize: NSSize {
        NSSize(width: 460, height: 430 + (geometry.hasHardwareNotch ? geometry.notchHeight : 0))
    }

    public init(store: PilotStore) {
        self.store = store
        self.geometry = NotchGeometry.current()

        let initialSize = geometry.hasHardwareNotch
            ? NSSize(width: geometry.cutoutWidth + 164, height: max(32, geometry.notchHeight))
            : NSSize(width: 260, height: 34)

        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: initialSize),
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
            geometry: geometry,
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
