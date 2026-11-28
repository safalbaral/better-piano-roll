import AppKit
import OverlayKit
import UnderlayCore

/// Tooltips for underlay notes, and the opt-in click-to-open.
///
/// Hover never captures clicks. OverlayKit's interactive regions make the panel accept mouse
/// events whenever the pointer is over a region (so a click there would go to the overlay, not
/// Logic). So in the default mode Underlay uses no interactive regions at all: it installs a
/// passive global mouse-moved monitor (event-driven, needs no permission, never consumes events)
/// only while the underlay is drawn and the host is frontmost, hit-tests the pointer against the
/// current plan, and shows an `OverlayTooltip` after the pointer rests ~350 ms on an underlay note.
///
/// Only when "Click an underlay note to open its region" is on (and the host supports it) are interactive
/// regions used, via `interactiveHitTest`, limited to `maxInteractiveUnderlayNotes` visible underlay notes.
@MainActor
final class UnderlayHoverController {
    enum Mode: Equatable {
        case off
        /// Passive monitor; clicks always pass through to the host.
        case hoverOnly
        /// Overlay captures clicks on underlay notes (opt-in).
        case clickable
    }

    static let dwell: TimeInterval = 0.35
    static let maxInteractiveUnderlayNotes = 400

    private let overlay: OverlayWindowController
    private let tooltip = OverlayTooltip()
    private(set) var mode: Mode = .off
    private var monitor: Any?
    private var dwellWork: DispatchWorkItem?
    private var shownHit: UnderlayHit?
    /// Global top-left grid frame and plan origin for hit testing.
    private var grid: CGRect = .zero
    private var origin: CGPoint = .zero
    private var plan = UnderlayPlan()
    /// Called for a click on an underlay note in `.clickable` mode.
    var onClick: ((UnderlayHit) -> Void)?

    init(overlay: OverlayWindowController) {
        self.overlay = overlay
        overlay.onPointerEvent = { [weak self] event in self?.handleOverlayEvent(event) }
    }

    /// Updates what is drawn and the wanted mode. Cheap; call on every refresh.
    func update(plan: UnderlayPlan, grid: CGRect, origin: CGPoint, mode wanted: Mode) {
        self.plan = plan
        self.grid = grid
        self.origin = origin
        var m = wanted
        if m == .clickable, plan.underlayNoteCount > Self.maxInteractiveUnderlayNotes { m = .hoverOnly }
        if plan.isEmpty { m = .off }
        setMode(m)
        // The underlay note under a visible tooltip may have moved away (scroll/zoom).
        if let shown = shownHit, hit(at: ScreenCoordinates.mouseLocationTopLeft)?.trackID != shown.trackID {
            hideTooltip()
        }
    }

    func stop() {
        setMode(.off)
    }

    private func setMode(_ m: Mode) {
        guard m != mode else { return }
        mode = m
        if m == .hoverOnly, monitor == nil {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown,
                                                                    .leftMouseDragged, .scrollWheel]) { [weak self] e in
                let type = e.type
                MainActor.assumeIsolated { self?.handleGlobal(type) }
            }
        } else if m != .hoverOnly, let mon = monitor {
            NSEvent.removeMonitor(mon)
            monitor = nil
        }
        overlay.interactiveHitTest = m == .clickable ? { [weak self] p in self?.hit(at: p)?.item } : nil
        if m == .off { hideTooltip() }
    }

    private func hit(at global: CGPoint) -> UnderlayHit? {
        guard grid.contains(global) else { return nil }
        return plan.hit(at: CGPoint(x: global.x - origin.x, y: global.y - origin.y))
    }

    private func handleGlobal(_ type: NSEvent.EventType) {
        switch type {
        case .mouseMoved:
            pointerMoved()
        default:
            // Clicks, drags and scrolls belong to the host: get out of the way.
            dwellWork?.cancel()
            hideTooltip()
        }
    }

    private func pointerMoved() {
        let p = ScreenCoordinates.mouseLocationTopLeft
        guard grid.contains(p) else {
            dwellWork?.cancel()
            hideTooltip()
            return
        }
        let h = hit(at: p)
        if let shown = shownHit, h?.trackID == shown.trackID, h?.regionName == shown.regionName { return }
        hideTooltip()
        dwellWork?.cancel()
        guard h != nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.dwellElapsed() }
        }
        dwellWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.dwell, execute: work)
    }

    private func dwellElapsed() {
        let p = ScreenCoordinates.mouseLocationTopLeft
        guard mode != .off, NSEvent.pressedMouseButtons == 0, let h = hit(at: p) else { return }
        shownHit = h
        tooltip.show(h.label, near: p)
    }

    private func hideTooltip() {
        if shownHit != nil || tooltip.isVisible {
            tooltip.hide()
            shownHit = nil
        }
    }

    private func handleOverlayEvent(_ event: OverlayPointerEvent) {
        guard mode == .clickable else { return }
        switch event.kind {
        case .entered, .moved:
            pointerMoved()
        case .exited:
            dwellWork?.cancel()
            hideTooltip()
        case .mouseUp:
            dwellWork?.cancel()
            hideTooltip()
            if let h = hit(at: event.location) { onClick?(h) }
        default:
            break
        }
    }
}
