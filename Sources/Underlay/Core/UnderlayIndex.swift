import Foundation

/// A track's notes flattened across regions and sorted by start, so the notes in a visible
/// unit-x range are found with one binary search instead of a scan over the whole track.
public struct UnderlayIndex: Equatable, Sendable {
    public struct Note: Equatable, Sendable {
        public var pitch: Int
        public var start: Double
        public var end: Double
        /// Index into `regionNames`.
        public var region: Int
    }

    public private(set) var notes: [Note]
    /// Longest note, so a query can start early enough to catch notes that began before the range.
    public private(set) var maxLength: Double
    public private(set) var regionNames: [String?]

    public init(record: TrackRecord) {
        var notes: [Note] = []
        notes.reserveCapacity(record.noteCount)
        var names: [String?] = []
        var maxLength = 0.0
        for (i, r) in record.regions.enumerated() {
            names.append(r.name)
            for n in r.notes {
                notes.append(Note(pitch: n.pitch, start: n.start, end: n.end, region: i))
                maxLength = max(maxLength, n.end - n.start)
            }
        }
        notes.sort { $0.start != $1.start ? $0.start < $1.start : $0.pitch < $1.pitch }
        self.notes = notes; self.maxLength = maxLength; self.regionNames = names
    }

    public var count: Int { notes.count }

    /// First index whose start is >= `x`.
    func lowerBound(_ x: Double) -> Int {
        var lo = 0, hi = notes.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if notes[mid].start < x { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// Calls `body` for every note that overlaps `range` horizontally and lies in `pitches`.
    /// Visits only notes starting in [range.lower - maxLength, range.upper].
    public func forEach(in range: ClosedRange<Double>, pitches: ClosedRange<Int>, _ body: (Note) -> Void) {
        var i = lowerBound(range.lowerBound - maxLength)
        while i < notes.count {
            let n = notes[i]
            if n.start > range.upperBound { break }
            if n.end >= range.lowerBound, pitches.contains(n.pitch) { body(n) }
            i += 1
        }
    }

    /// Notes that overlap `range` and lie in `pitches`.
    public func notes(in range: ClosedRange<Double>, pitches: ClosedRange<Int>) -> [Note] {
        var out: [Note] = []
        forEach(in: range, pitches: pitches) { out.append($0) }
        return out
    }

    /// Number of notes a query would visit (for performance tests).
    public func visitedCount(in range: ClosedRange<Double>) -> Int {
        let start = lowerBound(range.lowerBound - maxLength)
        var i = start
        while i < notes.count, notes[i].start <= range.upperBound { i += 1 }
        return i - start
    }
}
