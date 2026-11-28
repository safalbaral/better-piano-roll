import CoreGraphics
import Foundation
import PianoRollModel

// Phase-2 seam. A concrete locator supplies the Logic/GarageBand-specific heuristics:
//  1. `locate(in:)`  — EXPENSIVE, run rarely: walk a window and pick out the elements that matter.
//  2. `read(_:)`     — CHEAP, run on every scroll/zoom notification: re-read frames/values of the
//                      cached elements and turn them into geometry/notes/scale.
// Both are generic over `AXTreeReadable`, so the same heuristics run on live `AXElement`s and on
// `AXNode` JSON fixtures captured with `axdump` (that is how they should be unit-tested).

/// Scale Quantize controls found in the piano roll's local inspector / toolbar.
public struct ScaleQuantizeControls<Element: AXTreeReadable> {
    /// On/Off control, or the single popup whose value is "Off" when disabled.
    public var enabledControl: Element?
    /// Root note popup (C, C#, …).
    public var rootControl: Element?
    /// Scale type popup (Major, Minor, …).
    public var scaleControl: Element?

    public init(enabledControl: Element? = nil, rootControl: Element? = nil, scaleControl: Element? = nil) {
        self.enabledControl = enabledControl; self.rootControl = rootControl; self.scaleControl = scaleControl
    }

    public var all: [Element] { [enabledControl, rootControl, scaleControl].compactMap { $0 } }
}

/// The cached result of a (costly) locate pass: element references, not values.
public struct LocatedPianoRoll<Element: AXTreeReadable> {
    /// The host window that contains the piano roll.
    public var window: Element
    /// The element whose frame (possibly clipped by `viewport`) is the visible note grid.
    public var grid: Element
    /// Enclosing scroll area / clip view, if the grid is larger than what is visible.
    public var viewport: Element?
    /// The piano keyboard strip at the left of the grid.
    public var keyboard: Element?
    /// Parent of the note elements; re-reading its children yields the current notes.
    public var noteContainer: Element?
    /// Note elements visible at locate time.
    public var notes: [Element]
    /// Scale Quantize controls, if found.
    public var scaleQuantize: ScaleQuantizeControls<Element>?
    /// Scroll bars whose AXValue changes on scroll (subscribed for AXValueChanged).
    public var scrollBars: [Element]
    /// Free-form named elements for the locator's own use in `read` (e.g. "ruler", "zoomSlider").
    public var anchors: [String: Element]
    /// Elements to additionally observe for moved/resized/value-changed/destroyed.
    public var extraWatched: [Element]
    /// Frames as seen at locate time (keyed like `anchors`, plus "grid", "viewport", "keyboard", "window").
    public var framesAtLocate: [String: CGRect]
    /// Numbers measured at locate time for the locator's own use in `read` (e.g. "keyCount").
    public var metrics: [String: Double]

    public init(window: Element, grid: Element, viewport: Element? = nil, keyboard: Element? = nil,
                noteContainer: Element? = nil, notes: [Element] = [], scaleQuantize: ScaleQuantizeControls<Element>? = nil,
                scrollBars: [Element] = [], anchors: [String: Element] = [:], extraWatched: [Element] = [],
                framesAtLocate: [String: CGRect] = [:], metrics: [String: Double] = [:]) {
        self.window = window; self.grid = grid; self.viewport = viewport; self.keyboard = keyboard
        self.noteContainer = noteContainer; self.notes = notes; self.scaleQuantize = scaleQuantize
        self.scrollBars = scrollBars; self.anchors = anchors; self.extraWatched = extraWatched
        self.framesAtLocate = framesAtLocate
        self.metrics = metrics
    }

    /// Everything the provider subscribes to for element-level notifications.
    public var elementsToWatch: [Element] {
        [grid] + [viewport, keyboard, noteContainer].compactMap { $0 } + scrollBars
            + (scaleQuantize?.all ?? []) + extraWatched
    }

    /// The elements whose disappearance invalidates the cache.
    public var essentialElements: [Element] { [window, grid] }
}

/// Values produced by a cheap `read` pass.
public struct PianoRollReading: Equatable, Sendable {
    public var geometry: PianoRollGeometry
    public var notes: [NoteRect]
    public var scale: LogicScaleSetting?
    /// The locator's own judgement (e.g. editor collapsed, grid zero-sized, sheet on top).
    /// The provider ANDs this with "host is frontmost".
    public var isVisible: Bool
    /// Which track/region is open (copied to `PianoRollSnapshot.editing`).
    public var editing: EditingContext?

    public init(geometry: PianoRollGeometry, notes: [NoteRect], scale: LogicScaleSetting?, isVisible: Bool = true,
                editing: EditingContext? = nil) {
        self.geometry = geometry; self.notes = notes; self.scale = scale; self.isVisible = isVisible
        self.editing = editing
    }
}

public enum PianoRollReadError: Error, Equatable, Sendable {
    /// The cached elements no longer describe the piano roll: relocate.
    case stale
    /// Transient failure (host busy): keep the cache, try again later.
    case transient
}

public protocol PianoRollLocator {
    /// Expensive. Find the piano roll inside `window`, or nil if this window doesn't show one.
    /// Must bound its own traversal (use `AXQueryLimits`); it runs on the main thread.
    func locate<E: AXTreeReadable>(in window: E) -> LocatedPianoRoll<E>?

    /// Cheap. Re-read the cached elements (frames, a few values, note container children) and
    /// derive the reading. Throw `PianoRollReadError.stale` if the cache is no longer valid.
    func read<E: AXTreeReadable>(_ located: LocatedPianoRoll<E>) throws -> PianoRollReading

    /// Called by the provider on structural notifications (selection/focus/layout changed) before the
    /// next `read`, so slow-cadence state (notes, editing context) is refreshed immediately. Default: no-op.
    func hostStructureDidChange()
}

extension PianoRollLocator {
    public func hostStructureDidChange() {}
}

/// Phase-1 stub: never finds anything. Replaced by the phase-2 heuristics.
public struct UnimplementedPianoRollLocator: PianoRollLocator {
    public init() {}
    public func locate<E: AXTreeReadable>(in window: E) -> LocatedPianoRoll<E>? { nil }
    public func read<E: AXTreeReadable>(_ located: LocatedPianoRoll<E>) throws -> PianoRollReading {
        throw PianoRollReadError.stale
    }
}
