import AppKit
import SwiftUI

/// Measured hardware geometry of the MacBook camera notch (or 0 on external/non-notch screens).
public struct NotchGeometry: Equatable, Sendable {
    public let hasHardwareNotch: Bool
    public let notchHeight: CGFloat
    public let cutoutWidth: CGFloat

    /// Bugs 0.7, 0.8 & Part 3.13:
    /// Deterministic screen selection:
    /// (1) Built-in display with hardware notch (`safeAreaInsets.top > 0`), else
    /// (2) Menu-bar screen (`NSScreen.screens.first`), else
    /// (3) `NSScreen.main`.
    public static func preferredScreen() -> NSScreen? {
        if let notchScreen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) {
            return notchScreen
        }
        return NSScreen.screens.first ?? NSScreen.main
    }

    public static func current(for screen: NSScreen? = NotchGeometry.preferredScreen()) -> NotchGeometry {
        guard let screen else {
            return NotchGeometry(hasHardwareNotch: false, notchHeight: 34, cutoutWidth: 0)
        }
        let topInset = screen.safeAreaInsets.top
        guard topInset > 0 else {
            return NotchGeometry(hasHardwareNotch: false, notchHeight: 34, cutoutWidth: 0)
        }
        let leftWidth = screen.auxiliaryTopLeftArea?.width ?? 0
        let rightWidth = screen.auxiliaryTopRightArea?.width ?? 0
        let cutout = max(172, screen.frame.width - leftWidth - rightWidth)
        return NotchGeometry(hasHardwareNotch: true, notchHeight: topInset, cutoutWidth: cutout)
    }
}

/// Borderless non-activating panel that can become key ONLY when explicitly clicked by the user.
/// Auto-expanding on an incoming approval NEVER steals keyboard focus from Terminal/IDE.
final class NotchPanel: NSPanel {
    var onUserClickInside: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            onUserClickInside?()
            if !isKeyWindow {
                makeKey()
            }
        }
        super.sendEvent(event)
    }
}

/// Borderless, flat NSPanel anchored flush to the MacBook hardware notch.
/// Uses a fixed-width top canvas during expansion for fluid, zero-jitter animation + click-outside collapse.
@MainActor
public final class NotchWindowController {
    private let panel: NotchPanel
    private let store: PilotStore
    private var geometry: NotchGeometry
    private var outsideClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var lastExpandedAt: Date = .distantPast

    private var collapsedSize: NSSize {
        if geometry.hasHardwareNotch {
            return NSSize(width: geometry.cutoutWidth + 196, height: max(34, geometry.notchHeight))
        }
        return NSSize(width: 280, height: 32)
    }

    private var expandedSize: NSSize {
        // Sleek wide proportions matching hardware notch bezel
        let width: CGFloat = geometry.hasHardwareNotch ? max(580, geometry.cutoutWidth + 380) : 520
        return NSSize(width: width, height: 376)
    }

    public init(store: PilotStore) {
        self.store = store
        self.geometry = NotchGeometry.current()

        let startSize = geometry.hasHardwareNotch
            ? NSSize(width: geometry.cutoutWidth + 196, height: max(34, geometry.notchHeight))
            : NSSize(width: 280, height: 34)

        let panel = NotchPanel(
            contentRect: NSRect(origin: .zero, size: startSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.onUserClickInside = { [weak store] in
            Task { @MainActor in
                store?.hasUserClickedNotchSinceExpand = true
            }
        }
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
            expandedWidth: expandedSize.width,
            onExpandChanged: { [weak self] expanded in
                self?.setExpanded(expanded)
            }
        )
        panel.contentView = NSHostingView(rootView: rootView)
        positionPanel(size: collapsedSize, animated: false)

        store.onAutoExpandRequested = { [weak self] in
            self?.setExpanded(true)
        }
        store.onPairingVisibilityChanged = { [weak self] _ in
            self?.updateScreenCaptureProtection()
        }

        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.store.activeScreen == .pairing || self.store.activePairingURL != nil {
                    self.store.closePairingView()
                    self.updateScreenCaptureProtection()
                }
            }
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let nextGeo = NotchGeometry.current()
                if nextGeo != self.geometry {
                    self.geometry = nextGeo
                    let rebuilt = NotchCockpitView(
                        store: self.store,
                        geometry: nextGeo,
                        expandedWidth: self.expandedSize.width,
                        onExpandChanged: { [weak self] expanded in
                            self?.setExpanded(expanded)
                        }
                    )
                    self.panel.contentView = NSHostingView(rootView: rebuilt)
                }
                let size = self.store.isExpanded ? self.expandedSize : self.collapsedSize
                self.positionPanel(size: size, animated: false)
            }
        }
    }

    public func show() {
        panel.orderFrontRegardless()
    }

    public func toggleExpanded() {
        setExpanded(!store.isExpanded)
    }

    public func openPairing() {
        store.openPairingView()
        updateScreenCaptureProtection()
        setExpanded(true)
    }

    /// Part B1: hide the notch panel from screen recording and screen sharing while the pairing QR is visible.
    public func updateScreenCaptureProtection() {
        panel.sharingType = (store.activeScreen == .pairing && store.isExpanded) ? .none : .readOnly
    }

    public func setExpanded(_ expanded: Bool) {
        store.isExpanded = expanded
        if !expanded && store.activeScreen == .pairing {
            store.closePairingView()
        }
        updateScreenCaptureProtection()
        if expanded {
            lastExpandedAt = Date()
            positionPanel(size: expandedSize, animated: false)
            installOutsideClickMonitor()
            installLocalKeyMonitor()
        } else {
            removeOutsideClickMonitor()
            removeLocalKeyMonitor()
            // Let SwiftUI collapse animation finish smoothly before shrinking the hit-test window
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self] in
                guard let self, !self.store.isExpanded else { return }
                self.positionPanel(size: self.collapsedSize, animated: false)
            }
        }
    }

    private func installLocalKeyMonitor() {
        removeLocalKeyMonitor()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self, self.store.isExpanded else { return event }

            // Release Return cancels any in-progress Elevated/Critical keyboard hold
            if event.type == .keyUp {
                if event.keyCode == 36 && self.store.isHoldingKeyboardApprove {
                    Task { @MainActor [weak self] in
                        self?.store.cancelKeyboardApproveHold()
                    }
                    return nil
                }
                return event
            }

            // Only handle shortcuts when this panel is actually key (user clicked inside notch)
            guard self.panel.isKeyWindow else { return event }

            // Esc always closes pairing view or collapses notch
            if event.keyCode == 53 {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.store.activeScreen == .pairing {
                        self.store.closePairingView()
                    } else {
                        self.setExpanded(false)
                    }
                }
                return nil
            }

            // Don't hijack typing when user is focused inside a TextField
            if NSApp.keyWindow?.firstResponder is NSTextView {
                return event
            }

            guard self.store.activeScreen == .main,
                  let pinned = self.store.currentApproval else {
                return event
            }

            if event.keyCode == 36 { // Return (requires click inside notch + 600ms guard)
                guard self.store.canAcceptKeyboardApprove else { return nil }
                let isHighRisk = pinned.riskTier == .elevated || pinned.riskTier == .critical
                if isHighRisk {
                    if !event.isARepeat {
                        Task { @MainActor [weak self] in
                            self?.store.startKeyboardApproveHold(for: pinned)
                        }
                    }
                } else if !event.isARepeat {
                    Task { @MainActor [weak self] in
                        self?.store.approve(pinned.id, by: "keyboard")
                    }
                }
                return nil
            } else if event.keyCode == 51 && !event.isARepeat { // Backspace/Delete
                Task { @MainActor [weak self] in
                    self?.store.deny(pinned.id, by: "keyboard")
                }
                return nil
            } else if event.charactersIgnoringModifiers?.lowercased() == "s" && !event.isARepeat {
                Task { @MainActor [weak self] in
                    self?.store.focusPinnedSteerTrigger += 1
                }
                return nil
            }
            return event
        }
    }

    private func removeLocalKeyMonitor() {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
    }

    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.store.isExpanded else { return }
                // Grace period so clicking the menu bar item or launching never immediately closes the notch
                if Date().timeIntervalSince(self.lastExpandedAt) < 0.65 {
                    return
                }
                // Never auto-collapse while pairing QR or settings are open inside the notch
                if self.store.activeScreen == .pairing || self.store.activeScreen == .settings {
                    return
                }
                // Never auto-collapse when the user is clicking a macOS system permission dialog
                let frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
                let systemPermissionAgents: Set<String> = [
                    "com.apple.UserNotificationCenter",
                    "com.apple.CoreServicesUIAgent",
                    "com.apple.SecurityAgent",
                    "com.apple.universalaccessAuthWarn",
                ]
                if systemPermissionAgents.contains(frontBundle) {
                    return
                }
                let mouseLoc = NSEvent.mouseLocation
                if !self.panel.frame.contains(mouseLoc) {
                    self.setExpanded(false)
                }
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }

    private func positionPanel(size: NSSize, animated: Bool) {
        guard let screen = NotchGeometry.preferredScreen() else { return }
        let frame = screen.frame
        let x = frame.midX - (size.width / 2.0)
        // Part 3.13: On a non-notch screen (clamshell / external), sit 8 pt below the menu bar.
        let y: CGFloat
        if geometry.hasHardwareNotch {
            y = frame.maxY - size.height
        } else {
            let menuBarBottom = screen.visibleFrame.maxY
            y = menuBarBottom - size.height - 8.0
        }
        let targetRect = NSRect(x: x, y: y, width: size.width, height: size.height)
        panel.setFrame(targetRect, display: true, animate: animated)
    }
}
