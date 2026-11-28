// Turning a piano-roll snapshot into stored notes, and merging them into what was learned before.

import CoreGraphics
import Foundation
import PianoRollModel

/// The part of the piano roll a capture pass could see completely: a unit-x range (the visible
/// grid shrunk by a small edge margin, and limited to the open region when its extent is known)
/// and the pitches whose rows are fully visible.
public struct ObservationWindow: Equatable, Sendable {
    public var unitRange: ClosedRange<Double>
    public var pitches: ClosedRange<Int>

    public init(unitRange: ClosedRange<Double>, pitches: ClosedRange<Int>) {
        self.unitRange = unitRange; self.pitches = pitches
    }

    /// A note "belongs" to the window when its start lies inside it (start-anchored): such a note
    /// was certainly visible, so if it is not observed it no longer exists.
    public func contains(_ n: StoredNote) -> Bool {
        pitches.contains(n.pitch) && unitRange.contains(n.start)
    }
}

/// Why a snapshot was not captured.
public enum CaptureSkip: Equatable, Sendable {
    case notDrawable
    case noProject
    case unknownTrack
    case noContentFrame

    public var explanation: String {
        switch self {
        case .notDrawable: return "piano roll not drawable"
        case .noProject: return "project not identified"
        case .unknownTrack: return "can't tell which track is open"
        case .noContentFrame: return "piano-roll scroll position unknown"
        }
    }
}

/// What one capture pass saw.
public struct Observation: Equatable, Sendable {
    public var projectID: String
    public var track: TrackKey
    public var regionName: String?
    public var regionUnitRange: ClosedRange<Double>?
    public var timelineToken: String?
    /// nil when no row/column was completely visible: observed notes are then only added, nothing replaced.
    public var window: ObservationWindow?
    public var notes: [StoredNote]

    public init(projectID: String, track: TrackKey, regionName: String?, regionUnitRange: ClosedRange<Double>?,
                timelineToken: String?, window: ObservationWindow?, notes: [StoredNote]) {
        self.projectID = projectID; self.track = track; self.regionName = regionName
        self.regionUnitRange = regionUnitRange; self.timelineToken = timelineToken
        self.window = window; self.notes = notes
    }
}

public enum Capture {
    /// Points trimmed from each horizontal edge of the grid before it counts as "observed".
    public static let edgeMarginPoints: CGFloat = 6

    /// Converts on-screen notes to stored notes. nil without `contentFrame`.
    public static func storedNotes(from notes: [NoteRect], geometry: PianoRollGeometry) -> [StoredNote]? {
        guard geometry.contentFrame != nil else { return nil }
        var out: [StoredNote] = []
        out.reserveCapacity(notes.count)
        for n in notes {
            let f = n.frame.standardized
            guard (0...127).contains(n.pitch), let s = geometry.unitX(forGlobalX: f.minX),
                  let e = geometry.unitX(forGlobalX: f.maxX), s.isFinite, e.isFinite else { continue }
            out.append(StoredNote(pitch: n.pitch, start: s, end: e))
        }
        return out
    }

    /// The observation window for the current geometry; nil when nothing is fully visible.
    public static func window(for geometry: PianoRollGeometry, regionUnitRange: ClosedRange<Double>?,
                              marginPoints: CGFloat = edgeMarginPoints) -> ObservationWindow? {
        let grid = geometry.gridFrame.standardized
        let x0 = grid.minX + marginPoints, x1 = grid.maxX - marginPoints
        guard x1 > x0, let u0 = geometry.unitX(forGlobalX: x0), let u1 = geometry.unitX(forGlobalX: x1),
              u0.isFinite, u1.isFinite else { return nil }
        var lo = min(u0, u1), hi = max(u0, u1)
        if let r = regionUnitRange {
            lo = max(lo, r.lowerBound); hi = min(hi, r.upperBound)
        }
        guard hi > lo, let pitches = fullyVisiblePitches(geometry) else { return nil }
        return ObservationWindow(unitRange: lo...hi, pitches: pitches)
    }

    /// Pitches whose whole row lies inside the grid (half-visible edge rows are excluded).
    public static func fullyVisiblePitches(_ geometry: PianoRollGeometry) -> ClosedRange<Int>? {
        guard let visible = geometry.visiblePitches else { return nil }
        let grid = geometry.gridFrame.standardized
        let h = geometry.pitch.rowHeight
        let tolerance: CGFloat = 0.5
        let full = visible.filter { p in
            let top = geometry.pitch.rowTopY(forPitch: p)
            return top >= grid.minY - tolerance && top + h <= grid.maxY + tolerance
        }
        guard let lo = full.min(), let hi = full.max() else { return nil }
        return lo...hi
    }

    /// Builds an observation from a snapshot, or says why it can't.
    public static func observe(_ snapshot: PianoRollSnapshot) -> Result<Observation, CaptureSkipError> {
        guard snapshot.isDrawable else { return .failure(.init(.notDrawable)) }
        guard let project = snapshot.projectIdentifier, !project.isEmpty else { return .failure(.init(.noProject)) }
        guard let track = TrackKey(editing: snapshot.editing) else { return .failure(.init(.unknownTrack)) }
        guard let notes = storedNotes(from: snapshot.notes, geometry: snapshot.geometry) else {
            return .failure(.init(.noContentFrame))
        }
        let editing = snapshot.editing
        let w = window(for: snapshot.geometry, regionUnitRange: editing?.regionUnitRange)
        return .success(Observation(projectID: project, track: track, regionName: editing?.regionName,
                                    regionUnitRange: editing?.regionUnitRange, timelineToken: editing?.timelineToken,
                                    window: w, notes: notes))
    }

    /// Statistics of one merge.
    public struct MergeResult: Equatable, Sendable {
        public var notes: [StoredNote]
        /// Stored notes removed because they lay inside the window.
        public var removed: Int
        /// Observed notes inserted (inside the window, or new ones outside it).
        public var inserted: Int
    }

    /// Incremental merge. Inside `window` the observation is authoritative: stored notes there are
    /// replaced by the observed ones. Outside it everything stored is kept, and observed notes there
    /// (partly visible at an edge) are only added when they don't overlap a stored note of the same
    /// pitch. With no window, observed notes are only added.
    public static func merge(existing: [StoredNote], observed: [StoredNote], window: ObservationWindow?) -> MergeResult {
        var result: [StoredNote]
        var removed = 0, inserted = 0
        var outside: [StoredNote] = []
        if let window {
            result = existing.filter { !window.contains($0) }
            removed = existing.count - result.count
            for o in observed {
                if window.contains(o) { result.append(o); inserted += 1 } else { outside.append(o) }
            }
        } else {
            result = existing
            outside = observed
        }
        if !outside.isEmpty {
            var byPitch: [Int: [StoredNote]] = [:]
            let pitches = Set(outside.map(\.pitch))
            for n in result where pitches.contains(n.pitch) { byPitch[n.pitch, default: []].append(n) }
            for o in outside where !(byPitch[o.pitch] ?? []).contains(where: { $0.overlaps(o) }) {
                result.append(o)
                byPitch[o.pitch, default: []].append(o)
                inserted += 1
            }
        }
        result.sort(by: StoredNote.ordered)
        return MergeResult(notes: result, removed: removed, inserted: inserted)
    }
}

public struct CaptureSkipError: Error, Equatable, Sendable {
    public var skip: CaptureSkip
    public init(_ skip: CaptureSkip) { self.skip = skip }
}

/// Debounces capture: an input is captured only after it has stayed unchanged for
/// `settleInterval` (so mid-scroll/zoom frames are never recorded), and never twice in a row.
public struct CaptureScheduler<Input: Equatable> {
    public var settleInterval: TimeInterval
    public private(set) var pending: Input?
    public private(set) var changedAt: TimeInterval = 0
    public private(set) var lastCaptured: Input?

    public init(settleInterval: TimeInterval = 0.3) { self.settleInterval = settleInterval }

    /// Feeds the current input (nil = nothing capturable). Returns the time at which `fire` should
    /// be called, or nil when nothing is pending.
    public mutating func update(_ input: Input?, now: TimeInterval) -> TimeInterval? {
        if input != pending {
            pending = input
            changedAt = now
        }
        guard pending != nil, pending != lastCaptured else { return nil }
        return changedAt + settleInterval
    }

    /// Returns the input to capture if it has settled, marking it captured.
    public mutating func fire(now: TimeInterval) -> Input? {
        guard let p = pending, p != lastCaptured, now + 0.001 >= changedAt + settleInterval else { return nil }
        lastCaptured = p
        return p
    }

    /// Forgets what was captured last so the current input is captured again.
    public mutating func reset() { lastCaptured = nil }
}
