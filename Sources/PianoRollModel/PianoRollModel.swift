// Types shared by LogicBridge (produces snapshots), OverlayKit (positions windows)
// and the apps (draw into them).
//
// Coordinate convention: every CGRect/CGFloat here is in GLOBAL SCREEN POINTS with a
// TOP-LEFT origin (the Accessibility / CoreGraphics convention, y grows downward).
// OverlayKit is responsible for converting to AppKit's bottom-left convention.

import CoreGraphics
import Foundation

/// Vertical mapping from MIDI pitch (0...127) to screen rows.
public struct PitchMapping: Equatable, Sendable {
    /// Height of one semitone row in points.
    public var rowHeight: CGFloat
    /// A pitch whose row position is known.
    public var referencePitch: Int
    /// Global y of the TOP edge of `referencePitch`'s row. May lie outside the visible area.
    public var referenceRowTopY: CGFloat

    public init(rowHeight: CGFloat, referencePitch: Int, referenceRowTopY: CGFloat) {
        self.rowHeight = rowHeight
        self.referencePitch = referencePitch
        self.referenceRowTopY = referenceRowTopY
    }

    /// Top edge of the row for `pitch`. Higher pitches are higher on screen (smaller y).
    public func rowTopY(forPitch pitch: Int) -> CGFloat {
        referenceRowTopY - CGFloat(pitch - referencePitch) * rowHeight
    }

    /// Pitch whose row contains global y, unclamped.
    public func pitch(atY y: CGFloat) -> Int {
        referencePitch - Int(((y - referenceRowTopY) / rowHeight).rounded(.down))
    }
}

/// Horizontal mapping from musical time (beats, quarter notes from project start) to screen x.
public struct TimeMapping: Equatable, Sendable {
    public var pointsPerBeat: CGFloat
    public var referenceBeat: Double
    public var referenceBeatX: CGFloat

    public init(pointsPerBeat: CGFloat, referenceBeat: Double, referenceBeatX: CGFloat) {
        self.pointsPerBeat = pointsPerBeat
        self.referenceBeat = referenceBeat
        self.referenceBeatX = referenceBeatX
    }

    public func x(forBeat beat: Double) -> CGFloat {
        referenceBeatX + CGFloat(beat - referenceBeat) * pointsPerBeat
    }
}

/// Where the piano roll is on screen right now.
public struct PianoRollGeometry: Equatable, Sendable {
    /// Visible note grid (excluding the piano keyboard, ruler, scrollbars and inspector).
    public var gridFrame: CGRect
    /// Visible piano keyboard strip at the left of the grid, if found.
    public var keyboardFrame: CGRect?
    public var pitch: PitchMapping
    /// nil when the horizontal mapping could not be determined (Scale app doesn't need it).
    public var time: TimeMapping?
    /// Frame of the FULL scrollable piano-roll content (all 128 rows, whole project length); mostly off-screen.
    /// Its origin moves with scrolling and its size changes with zoom, so a position expressed as a fraction of
    /// this frame (see `unitPoint`) is stable across scroll and zoom while the project length is unchanged.
    public var contentFrame: CGRect?

    public init(gridFrame: CGRect, keyboardFrame: CGRect?, pitch: PitchMapping, time: TimeMapping?,
                contentFrame: CGRect? = nil) {
        self.gridFrame = gridFrame
        self.keyboardFrame = keyboardFrame
        self.pitch = pitch
        self.time = time
        self.contentFrame = contentFrame
    }

    /// Horizontal position of global x as a fraction (0...1) of the content width; nil without `contentFrame`.
    public func unitX(forGlobalX x: CGFloat) -> Double? {
        guard let c = contentFrame, c.width > 0 else { return nil }
        return Double((x - c.minX) / c.width)
    }

    /// Inverse of `unitX(forGlobalX:)`.
    public func globalX(forUnitX u: Double) -> CGFloat? {
        guard let c = contentFrame, c.width > 0 else { return nil }
        return c.minX + CGFloat(u) * c.width
    }

    /// Frame both apps size their overlay window to: keyboard strip plus grid.
    public var overlayFrame: CGRect { keyboardFrame.map { $0.union(gridFrame) } ?? gridFrame }

    /// Pitches with any part of their row inside `gridFrame`, low to high.
    public var visiblePitches: ClosedRange<Int>? {
        guard pitch.rowHeight > 0, gridFrame.height > 0 else { return nil }
        let top = pitch.pitch(atY: gridFrame.minY)
        let bottom = pitch.pitch(atY: gridFrame.maxY - 0.01)
        let lo = max(0, min(top, bottom)), hi = min(127, max(top, bottom))
        return lo <= hi ? lo...hi : nil
    }

    /// Row rect for a pitch, clipped to the grid; nil if not visible.
    public func rowRect(forPitch p: Int) -> CGRect? {
        let r = CGRect(x: gridFrame.minX, y: pitch.rowTopY(forPitch: p), width: gridFrame.width, height: pitch.rowHeight)
            .intersection(gridFrame)
        return r.isNull || r.isEmpty ? nil : r
    }
}

/// A note as displayed in the piano roll (the region being edited, or an underlay note).
public struct NoteRect: Equatable, Sendable {
    public var pitch: Int
    /// Global frame of the note bar.
    public var frame: CGRect
    public init(pitch: Int, frame: CGRect) { self.pitch = pitch; self.frame = frame }
}

/// What Logic's own Scale Quantize control currently says.
public struct LogicScaleSetting: Equatable, Sendable {
    /// false when Scale Quantize is set to Off.
    public var isOn: Bool
    /// 0 = C ... 11 = B. nil if unreadable.
    public var rootPitchClass: Int?
    /// Scale name exactly as Logic displays it (may be localised).
    public var displayedScaleName: String?
    public init(isOn: Bool, rootPitchClass: Int?, displayedScaleName: String?) {
        self.isOn = isOn; self.rootPitchClass = rootPitchClass; self.displayedScaleName = displayedScaleName
    }
}

/// Which region/track the piano roll is currently showing, as far as the host exposes it.
public struct EditingContext: Equatable, Sendable {
    /// Name of the track that owns the open region (e.g. "Inst 1"); nil if unknown.
    public var trackName: String?
    /// 1-based track number as shown in the tracks area; nil if unknown.
    public var trackNumber: Int?
    /// Name of the open region; nil if none or several.
    public var regionName: String?
    /// Horizontal extent of the open region as fractions of the piano-roll content width; nil if unknown.
    public var regionUnitRange: ClosedRange<Double>?
    /// Opaque value that changes when the project's timeline length changes (invalidates stored unit positions).
    public var timelineToken: String?

    public init(trackName: String? = nil, trackNumber: Int? = nil, regionName: String? = nil,
                regionUnitRange: ClosedRange<Double>? = nil, timelineToken: String? = nil) {
        self.trackName = trackName; self.trackNumber = trackNumber; self.regionName = regionName
        self.regionUnitRange = regionUnitRange; self.timelineToken = timelineToken
    }
}

public enum HostApp: String, Sendable, CaseIterable { case logicPro, garageBand }

/// Everything the apps need for one frame.
public struct PianoRollSnapshot: Equatable, Sendable {
    public var host: HostApp
    /// true when the host is frontmost and the piano roll is actually visible and unobstructed enough to draw on.
    public var isDrawable: Bool
    public var geometry: PianoRollGeometry
    /// Notes of the region(s) open in the editor, so overlays can avoid painting over them.
    public var notes: [NoteRect]
    public var scale: LogicScaleSetting?
    /// CGWindowID of the host window containing the piano roll (for window ordering).
    public var windowID: UInt32?
    /// Stable-ish identifier for the open project (document path or window title).
    public var projectIdentifier: String?
    /// What is open in the editor (track, region); nil if the host did not expose it.
    public var editing: EditingContext?

    public init(host: HostApp, isDrawable: Bool, geometry: PianoRollGeometry, notes: [NoteRect],
                scale: LogicScaleSetting?, windowID: UInt32?, projectIdentifier: String?,
                editing: EditingContext? = nil) {
        self.host = host; self.isDrawable = isDrawable; self.geometry = geometry; self.notes = notes
        self.scale = scale; self.windowID = windowID; self.projectIdentifier = projectIdentifier
        self.editing = editing
    }
}

public enum ProviderStatus: Equatable, Sendable {
    case accessibilityPermissionMissing
    case hostNotRunning
    case pianoRollNotFound
    case tracking
}

/// Implemented by LogicBridge (live) and by fakes (previews, tests). Main-thread only.
/// When `snapshot?.isDrawable` is false (or snapshot is nil) clients MUST hide their overlay.
public protocol PianoRollProvider: AnyObject {
    var status: ProviderStatus { get }
    var snapshot: PianoRollSnapshot? { get }
    /// Called on the main thread whenever `status` or `snapshot` changes.
    var onChange: (() -> Void)? { get set }
    func start()
    func stop()
}
