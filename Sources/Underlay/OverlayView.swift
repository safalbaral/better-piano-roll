import AppKit
import PianoRollModel
import UnderlayCore

/// The overlay's drawing view: draws a precomputed `UnderlayPlan` (local, top-left coordinates).
/// Redraws only when the plan actually changes.
@MainActor
final class UnderlayOverlayView: NSView {
    var plan = UnderlayPlan() {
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

/// Miniature piano roll for the settings window: the demo song's Lead as real notes plus underlay notes of
/// Bass, Chords and Arp, laid out and drawn by the same `UnderlayLayout` + `UnderlayPlan.draw` as the
/// real overlay.
@MainActor
final class PreviewUnderlayView: NSView {
    var settings = UnderlaySettings() { didSet { if settings != oldValue { needsDisplay = true } } }
    /// Colour overrides etc. (the preview's own track ids are the demo song's).
    var choices = ProjectChoices() { didSet { if choices != oldValue { needsDisplay = true } } }

    private static let cache = PreviewScene.seededCache(arpBeats: PreviewScene.totalBeats, now: Date(timeIntervalSinceReferenceDate: 0))
    private static let indexes: [(TrackKey, UnderlayIndex)] = cache.sortedTracks.map { ($0.key, UnderlayIndex(record: $0)) }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let ppb = max(18, (bounds.width - 42) / 8.5)
        let snapshot = PreviewScene.snapshot(frame: bounds, keyboardWidth: 42, rowHeight: 7, centerPitch: 62,
                                             pointsPerBeat: ppb, firstBeat: -0.25, windowID: nil)
        PreviewScene.drawBackdrop(snapshot, origin: .zero, in: ctx)
        guard settings.underlayEnabled else { return }
        var choices = Self.cache.choices
        choices.colorOverrides = self.choices.colorOverrides
        let tracks = Self.indexes.map { key, index in
            UnderlayTrackInput(id: key.id, name: key.name,
                            color: UnderlayPalette.color(for: key.id, settings: settings, choices: choices), index: index)
        }
        let input = UnderlayLayoutInput(geometry: snapshot.geometry, realNotes: snapshot.notes, viewOrigin: .zero,
                                     backingScale: window?.backingScaleFactor ?? 2, tracks: tracks,
                                     appearance: UnderlayAppearance(settings: settings))
        UnderlayLayout.plan(input).draw(in: ctx)
    }
}
