import AppKit
import ScaleHighlighterCore

/// The overlay's drawing view: fills a precomputed `RenderPlan` (local, top-left coordinates).
/// Redraws only when the plan actually changes.
@MainActor
final class OverlayView: NSView {
    var plan = RenderPlan() {
        didSet { if plan != oldValue { needsDisplay = true } }
    }
    /// Called when the backing scale changes (moved to a display with a different scale).
    var onBackingChange: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        onBackingChange?()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        plan.draw(in: ctx)
    }
}

/// Miniature piano roll for the settings window, drawn with the same `OverlayRenderer` +
/// `RenderPlan.draw` as the real overlay, over a static fake snapshot.
@MainActor
final class PreviewPianoRollView: NSView {
    var settings = HighlighterSettings() { didSet { if settings != oldValue { needsDisplay = true } } }
    /// nil = the overlay would be hidden.
    var effective: EffectiveScale? { didSet { if effective != oldValue { needsDisplay = true } } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let snapshot = PreviewScene.snapshot(frame: bounds, keyboardWidth: 42, rowHeight: 11, centerPitch: 63.5,
                                             pointsPerBeat: max(18, (bounds.width - 42) / 14), firstBeat: -0.25,
                                             scale: nil, windowID: nil)
        PreviewScene.drawBackdrop(snapshot, origin: .zero, in: ctx)
        guard let effective else { return }
        let input = RenderInput(geometry: snapshot.geometry, notes: snapshot.notes, viewOrigin: .zero,
                                backingScale: window?.backingScaleFactor ?? 2, root: effective.root,
                                scale: effective.scale, style: HighlightStyle(settings: settings))
        OverlayRenderer.plan(input).draw(in: ctx)
    }
}
