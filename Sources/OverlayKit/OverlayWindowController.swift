import AppKit
import CoreGraphics

/// How the overlay is stacked relative to other windows.
public enum OverlayOrderingMode: Equatable, Sendable {
    /// Normal window level, ordered directly above the host window (`order(.above, relativeTo:)`).
    /// Used whenever a host window ID is known.
    case aboveHostWindow(UInt32)
    /// No host window ID: `fallbackLevel` (default `.floating`) + `orderFrontRegardless`.
    /// Floats above every normal window of every app, so the client must hide the overlay
    /// whenever the host is not frontmost.
    case fallbackLevel
}

/// A pointer event delivered for an interactive region. Locations are global, TOP-LEFT origin.
public struct OverlayPointerEvent: Sendable {
    public enum Kind: Sendable, Equatable {
        case entered, moved, exited
        case mouseDown, mouseUp, rightMouseDown, rightMouseUp
    }
    public var kind: Kind
    public var location: CGPoint
    /// Index into the array passed to `setInteractiveRegions`, or the value returned by
    /// `interactiveHitTest`. nil only for `.exited`.
    public var region: Int?
    public var clickCount: Int
    public var modifierFlags: NSEvent.ModifierFlags
}

/// Owns one click-through overlay panel positioned in global top-left coordinates.
///
/// Ordering: with a host window ID the panel sits at `.normal` level directly above that window,
/// so Logic's menus, popovers, floating plug-in windows and other apps' windows that come forward
/// all stay above it. Because any click in the host can re-raise the host window above us, the
/// ordering is re-asserted (only when actually wrong — checked via `CGWindowListCreate`) on
/// `update`, after mouse-up anywhere, and after app activation changes.
@MainActor
public final class OverlayWindowController {
    public let panel: OverlayPanel
    private let rootView = OverlayRootView()
    private weak var clientView: NSView?

    public private(set) var isShown = false
    /// Last frame passed to `update`, global top-left.
    public private(set) var frame: CGRect = .zero
    public private(set) var hostWindowID: UInt32?
    /// Level used when no host window ID is known.
    public var fallbackLevel: NSWindow.Level = .floating {
        didSet { if hostWindowID == nil { panel.level = fallbackLevel } }
    }
    public var orderingMode: OverlayOrderingMode {
        hostWindowID.map { .aboveHostWindow($0) } ?? .fallbackLevel
    }

    /// Minimum interval between ordering checks triggered from `update`.
    public var orderingCheckInterval: TimeInterval = 0.1
    private var lastOrderingCheck: TimeInterval = 0
    private var lastAppKitFrame: CGRect = .null
    private var orderingMonitor: Any?
    private var orderingWatchdog: Timer?
    /// Interval of the ordering watchdog that runs only while shown with a host window ID.
    public var orderingWatchdogInterval: TimeInterval = 0.5
    private var activationObservers: [NSObjectProtocol] = []

    // Interactive state
    private var interactiveRegions: [CGRect] = []
    /// Optional custom hit test (global top-left point -> region id). Takes precedence over regions.
    public var interactiveHitTest: ((CGPoint) -> Int?)? {
        didSet { interactivityConfigurationChanged() }
    }
    /// Receives hover/click events for interactive regions. Main thread.
    public var onPointerEvent: ((OverlayPointerEvent) -> Void)?
    /// When true (default), scroll-wheel events that land on an interactive region are re-posted to
    /// the window underneath so scrolling the host never "sticks". Re-posting needs the
    /// Accessibility permission (the apps have it); without it the scroll is dropped.
    public var forwardsScrollWheel = true
    /// true while the panel is currently accepting mouse events.
    public var isCapturingMouse: Bool { !panel.ignoresMouseEvents }
    private var hoveredRegion: Int?
    private var globalPointerMonitor: Any?
    private var localPointerMonitor: Any?
    private var safetyTimer: Timer?
    private var suppressInteractivityUntil: TimeInterval = 0

    public init() {
        panel = OverlayPanel()
        rootView.controller = self
        rootView.frame = NSRect(origin: .zero, size: panel.frame.size)
        rootView.autoresizingMask = [.width, .height]
        panel.contentView = rootView
        panel.level = fallbackLevel
    }

    // MARK: Content

    /// Installs the client's drawing view; it is resized with the panel. Use `localRect(fromGlobal:)`
    /// to place drawing (returns top-left-origin coordinates — make the view `isFlipped`).
    public func setContentView(_ view: NSView) {
        clientView?.removeFromSuperview()
        view.frame = rootView.bounds
        view.autoresizingMask = [.width, .height]
        rootView.addSubview(view)
        clientView = view
    }

    /// Converts a global top-left rect into the overlay's local top-left space (for a flipped view).
    public func localRect(fromGlobal rect: CGRect) -> CGRect {
        rect.offsetBy(dx: -currentTopLeftOrigin.x, dy: -currentTopLeftOrigin.y)
    }

    public func localPoint(fromGlobal p: CGPoint) -> CGPoint {
        CGPoint(x: p.x - currentTopLeftOrigin.x, y: p.y - currentTopLeftOrigin.y)
    }

    /// Top-left of the panel as actually placed (AppKit may round to the backing grid).
    private var currentTopLeftOrigin: CGPoint {
        ScreenCoordinates.topLeftRect(fromAppKit: panel.frame).origin
    }

    // MARK: Geometry & ordering

    /// Moves/resizes the overlay. Cheap: no-ops when nothing changed, never animates or redraws
    /// synchronously. Safe to call at display rate.
    public func update(frame newFrame: CGRect, hostWindowID newHost: UInt32?) {
        let standardized = newFrame.standardized
        frame = standardized
        if !standardized.isEmpty, !standardized.isNull, !standardized.isInfinite {
            let appKit = ScreenCoordinates.appKitRect(fromTopLeft: standardized)
            if !Self.approximatelyEqual(appKit, lastAppKitFrame) {
                lastAppKitFrame = appKit
                panel.setFrame(appKit, display: false, animate: false)
            }
        }
        if newHost != hostWindowID {
            hostWindowID = newHost
            if isShown { applyOrdering() }
            updateOrderingMonitors()
        } else if isShown, newHost != nil {
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastOrderingCheck >= orderingCheckInterval {
                lastOrderingCheck = now
                ensureAboveHost()
            }
        }
        if hasInteractivity { evaluatePointer(ScreenCoordinates.mouseLocationTopLeft) }
    }

    public func show() {
        guard !isShown else { return }
        isShown = true
        applyOrdering()
        updateOrderingMonitors()
        interactivityConfigurationChanged()
    }

    public func hide() {
        guard isShown else { return }
        isShown = false
        isSuspendedForMissingHost = false
        panel.orderOut(nil)
        updateOrderingMonitors()
        interactivityConfigurationChanged()
    }

    /// true while shown but parked off-screen because the host window is not on screen
    /// (minimised, on another Space, mid full-screen transition, or a stale window ID). Prevents
    /// the overlay from floating over unrelated apps; it comes back automatically on the next
    /// ordering check once the host window is on screen again.
    public private(set) var isSuspendedForMissingHost = false

    /// Forces the overlay back above the host window (or to the front of its fallback level).
    public func reassertOrdering() {
        guard isShown else { return }
        applyOrdering()
    }

    /// Tears down monitors and closes the panel. The controller must not be used afterwards.
    public func invalidate() {
        hide()
        removePointerMonitors()
        panel.close()
    }

    private func applyOrdering() {
        lastOrderingCheck = ProcessInfo.processInfo.systemUptime
        if hostWindowID != nil {
            ensureAboveHost(force: true)
        } else {
            isSuspendedForMissingHost = false
            panel.level = fallbackLevel
            panel.orderFrontRegardless()
        }
    }

    /// Re-orders only when needed, so calling it at display rate causes no WindowServer churn.
    private func ensureAboveHost(force: Bool = false) {
        guard let host = hostWindowID else { return }
        let status = Self.orderingStatus(of: panel.windowNumber, overlayFrame: frame, host: host)
        switch status {
        case .hostNotOnScreen:
            if !isSuspendedForMissingHost || panel.isVisible {
                panel.orderOut(nil)
                isSuspendedForMissingHost = true
            }
        case .ok where !force:
            isSuspendedForMissingHost = false
        case .ok, .needsReorder:
            panel.level = .normal
            panel.order(.above, relativeTo: Int(host))
            isSuspendedForMissingHost = false
        }
    }

    enum OrderingStatus: Equatable { case ok, needsReorder, hostNotOnScreen }

    /// Where `window` sits relative to `host`. `.ok` when it is above the host and no other app's
    /// normal-level window that overlaps `overlayFrame` (global top-left) lies in between.
    /// Non-overlapping windows in between (e.g. the full-screen title-bar strip at y < 0) are
    /// ignored, as are this process's own windows and higher layers (menus, popovers, floating).
    /// Reads only window numbers/owners/bounds/layers: no Screen Recording permission needed.
    nonisolated static func orderingStatus(of window: Int, overlayFrame: CGRect, host: UInt32) -> OrderingStatus {
        guard let hostInfo = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(host))
                                as? [[String: Any]])?.first,
              (hostInfo[kCGWindowIsOnscreen as String] as? Bool) == true else { return .hostNotOnScreen }
        guard let above = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow], CGWindowID(host))
                as? [[String: Any]] else { return .needsReorder }
        let myPID = Int(getpid())
        // The list is front-to-back; walk from the window immediately above `host` upwards.
        for entry in above.reversed() {
            if (entry[kCGWindowNumber as String] as? Int) == window { return .ok }
            let pid = entry[kCGWindowOwnerPID as String] as? Int ?? -1
            let layer = entry[kCGWindowLayer as String] as? Int ?? 0
            if pid == myPID || layer != 0 { continue }
            guard let dict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: dict) else { return .needsReorder }
            if b.intersects(overlayFrame) { return .needsReorder }
        }
        return .needsReorder
    }

    private func updateOrderingMonitors() {
        let wanted = isShown && hostWindowID != nil
        if wanted, orderingMonitor == nil {
            // A click in the host may raise the host window above us. Re-check after it lands.
            orderingMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .rightMouseUp]) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleOrderingCheck() }
            }
            let center = NSWorkspace.shared.notificationCenter
            activationObservers = [NSWorkspace.didActivateApplicationNotification,
                                   NSWorkspace.didTerminateApplicationNotification,
                                   NSWorkspace.activeSpaceDidChangeNotification].map { name in
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.scheduleOrderingCheck() }
                }
            }
            // Watchdog for when no `update` arrives (e.g. provider paused while the host window is
            // mid full-screen transition or gone). Only runs while shown with a host window.
            let t = Timer(timeInterval: orderingWatchdogInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isShown else { return }
                    self.lastOrderingCheck = ProcessInfo.processInfo.systemUptime
                    self.ensureAboveHost()
                }
            }
            t.tolerance = orderingWatchdogInterval * 0.5
            RunLoop.main.add(t, forMode: .common)
            orderingWatchdog = t
        } else if !wanted, let m = orderingMonitor {
            NSEvent.removeMonitor(m)
            orderingMonitor = nil
            orderingWatchdog?.invalidate()
            orderingWatchdog = nil
            activationObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
            activationObservers = []
        }
    }

    private func scheduleOrderingCheck() {
        // The host raises its window asynchronously; check soon and once more a little later.
        for delay in [0.03, 0.25, 1.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.isShown else { return }
                    self.ensureAboveHost()
                }
            }
        }
    }

    nonisolated static func approximatelyEqual(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 0.001) -> Bool {
        if a.isNull || b.isNull { return a.isNull && b.isNull }
        return abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }

    // MARK: Interactive regions

    /// Rects (global, top-left) that receive hover/click events. Everything else stays
    /// click-through. Pass [] to make the overlay fully click-through again.
    public func setInteractiveRegions(_ rects: [CGRect]) {
        interactiveRegions = rects.map(\.standardized)
        interactivityConfigurationChanged()
    }

    private var hasInteractivity: Bool {
        isShown && (interactiveHitTest != nil || !interactiveRegions.isEmpty)
    }

    /// Region id under a global top-left point, or nil.
    public func region(at p: CGPoint) -> Int? {
        guard frame.contains(p) else { return nil }
        if let test = interactiveHitTest { return test(p) }
        // Last rect wins, matching drawing order (later drawn on top).
        for i in interactiveRegions.indices.reversed() where interactiveRegions[i].contains(p) {
            return i
        }
        return nil
    }

    private func interactivityConfigurationChanged() {
        if hasInteractivity {
            installPointerMonitors()
            evaluatePointer(ScreenCoordinates.mouseLocationTopLeft)
        } else {
            removePointerMonitors()
            setCapturing(false)
            if hoveredRegion != nil { endHover(at: ScreenCoordinates.mouseLocationTopLeft) }
        }
    }

    private func installPointerMonitors() {
        guard globalPointerMonitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged,
                                           .leftMouseUp, .rightMouseUp, .scrollWheel]
        // Events going to other apps (the host): this is how we notice the pointer entering a region
        // while the panel is still click-through. Mouse events need no permission to monitor.
        globalPointerMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated { self?.handleMonitoredEvent(event) }
        }
        // Events coming to us (once the panel captures the mouse).
        localPointerMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated { self?.handleMonitoredEvent(event) }
            return event
        }
    }

    private func removePointerMonitors() {
        if let m = globalPointerMonitor { NSEvent.removeMonitor(m) }
        if let m = localPointerMonitor { NSEvent.removeMonitor(m) }
        globalPointerMonitor = nil
        localPointerMonitor = nil
        safetyTimer?.invalidate()
        safetyTimer = nil
    }

    private func handleMonitoredEvent(_ event: NSEvent) {
        if event.type == .scrollWheel {
            // Never become interactive in the middle of a scroll gesture over the host.
            suppressInteractivityUntil = ProcessInfo.processInfo.systemUptime + 0.35
        }
        evaluatePointer(ScreenCoordinates.mouseLocationTopLeft)
    }

    /// Core state machine: decides whether the panel captures the mouse and emits hover events.
    func evaluatePointer(_ p: CGPoint) {
        guard hasInteractivity else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var region = region(at: p)
        if now < suppressInteractivityUntil { region = nil }
        // Don't steal the pointer while a drag that started in the host passes over a region.
        if region != nil, !isCapturingMouse, NSEvent.pressedMouseButtons != 0 { region = nil }

        if let region {
            setCapturing(true)
            if hoveredRegion != region {
                if hoveredRegion != nil { emit(.exited, at: p, region: nil) }
                hoveredRegion = region
                emit(.entered, at: p, region: region)
            } else {
                emit(.moved, at: p, region: region)
            }
        } else {
            // Keep capturing while a button is held after a mouseDown in a region, so mouseUp arrives.
            if isCapturingMouse, NSEvent.pressedMouseButtons != 0, hoveredRegion != nil { return }
            setCapturing(false)
            if hoveredRegion != nil { endHover(at: p) }
        }
    }

    private func endHover(at p: CGPoint) {
        hoveredRegion = nil
        emit(.exited, at: p, region: nil)
    }

    private func setCapturing(_ capture: Bool) {
        if panel.ignoresMouseEvents == !capture { return }
        panel.ignoresMouseEvents = !capture
        if capture {
            // Belt and braces: guarantees we stop swallowing clicks within 50 ms of the pointer
            // leaving, even if no mouse-moved event reaches either monitor (e.g. pointer warped,
            // Space switched, display reconfigured). Runs only while capturing.
            if safetyTimer == nil {
                let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.evaluatePointer(ScreenCoordinates.mouseLocationTopLeft)
                    }
                }
                RunLoop.main.add(t, forMode: .common)
                safetyTimer = t
            }
        } else {
            safetyTimer?.invalidate()
            safetyTimer = nil
        }
    }

    private func emit(_ kind: OverlayPointerEvent.Kind, at p: CGPoint, region: Int?,
                      clickCount: Int = 0, modifiers: NSEvent.ModifierFlags = NSEvent.modifierFlags) {
        onPointerEvent?(OverlayPointerEvent(kind: kind, location: p, region: region,
                                            clickCount: clickCount, modifierFlags: modifiers))
    }

    // Called by the root view for events delivered to the panel while capturing.
    func handlePanelEvent(_ event: NSEvent) {
        let p = ScreenCoordinates.mouseLocationTopLeft
        switch event.type {
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp:
            let kind: OverlayPointerEvent.Kind
            switch event.type {
            case .leftMouseDown: kind = .mouseDown
            case .leftMouseUp: kind = .mouseUp
            case .rightMouseDown: kind = .rightMouseDown
            default: kind = .rightMouseUp
            }
            let region = region(at: p) ?? hoveredRegion
            emit(kind, at: p, region: region, clickCount: event.clickCount, modifiers: event.modifierFlags)
            if kind == .mouseUp || kind == .rightMouseUp { evaluatePointer(p) }
        case .scrollWheel:
            suppressInteractivityUntil = ProcessInfo.processInfo.systemUptime + 0.35
            setCapturing(false)
            if hoveredRegion != nil { endHover(at: p) }
            if forwardsScrollWheel, let cg = event.cgEvent?.copy() {
                // Panel now ignores the mouse, so the re-posted event lands in the window underneath.
                DispatchQueue.main.async { cg.post(tap: .cgSessionEventTap) }
            }
        default:
            evaluatePointer(p)
        }
    }
}

/// Root content view: routes hits in interactive regions to the controller, returns nil elsewhere.
@MainActor
final class OverlayRootView: NSView {
    weak var controller: OverlayWindowController?
    private var trackingArea: NSTrackingArea?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let controller, controller.isCapturingMouse,
              controller.region(at: ScreenCoordinates.mouseLocationTopLeft) != nil else { return nil }
        return self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseDown(with event: NSEvent) { controller?.handlePanelEvent(event) }
    override func mouseUp(with event: NSEvent) { controller?.handlePanelEvent(event) }
    override func rightMouseDown(with event: NSEvent) { controller?.handlePanelEvent(event) }
    override func rightMouseUp(with event: NSEvent) { controller?.handlePanelEvent(event) }
    override func mouseMoved(with event: NSEvent) { controller?.handlePanelEvent(event) }
    override func mouseDragged(with event: NSEvent) { controller?.handlePanelEvent(event) }
    override func mouseExited(with event: NSEvent) { controller?.handlePanelEvent(event) }
    override func scrollWheel(with event: NSEvent) { controller?.handlePanelEvent(event) }
}
