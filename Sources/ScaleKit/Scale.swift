import Foundation

/// A musical scale described by semitone offsets from its root.
public struct Scale: Sendable, Hashable, Codable, Identifiable {
    /// Stable slug used for persistence (e.g. "harmonic-minor"). Never localised, never renamed.
    public let id: String
    /// English display name, matching Logic Pro's English UI as closely as known.
    public let name: String
    /// Sorted, unique semitone offsets from the root, each in 0...11, always containing 0.
    public let intervals: [Int]
    /// Alternative names (other spellings, localisations) accepted by `ScaleCatalog.match(displayedName:)`.
    public let aliases: [String]

    /// Creates a scale; intervals are reduced mod 12, de-duplicated, sorted, and 0 is always included.
    public init(id: String, name: String, intervals: [Int], aliases: [String] = []) {
        self.id = id
        self.name = name
        self.intervals = Array(Set(intervals.map(PitchClass.normalize) + [0])).sorted()
        self.aliases = aliases
    }

    /// The set of pitch classes (0 = C ... 11 = B) in this scale for the given root pitch class.
    public func pitchClasses(root: Int) -> Set<Int> {
        let r = PitchClass.normalize(root)
        return Set(intervals.map { PitchClass.normalize(r + $0) })
    }

    /// Whether MIDI pitch (0...127) belongs to this scale on `root`; false for out-of-range pitches.
    public func contains(pitch: Int, root: Int) -> Bool {
        guard PitchClass.midiRange.contains(pitch) else { return false }
        let offset = PitchClass.normalize(pitch - root)
        return intervals.contains(offset)
    }

    /// Whether MIDI pitch (0...127) has the root's pitch class; false for out-of-range pitches.
    public func isRoot(pitch: Int, root: Int) -> Bool {
        PitchClass.midiRange.contains(pitch) && PitchClass.normalize(pitch) == PitchClass.normalize(root)
    }

    /// Rendering classification of a MIDI pitch row against this scale on `root`.
    public func rowKind(pitch: Int, root: Int) -> RowKind {
        RowKind.classify(pitch: pitch, root: root, scale: self)
    }
}

/// How a piano-roll row should be drawn relative to the active scale.
public enum RowKind: String, Sendable, Hashable, Codable, CaseIterable {
    /// The pitch class of the scale root.
    case root
    /// A non-root pitch class that belongs to the scale.
    case inScale
    /// A pitch class outside the scale (or a pitch outside 0...127).
    case outOfScale

    /// Classifies `pitch` against `scale` on `root`.
    public static func classify(pitch: Int, root: Int, scale: Scale) -> RowKind {
        if scale.isRoot(pitch: pitch, root: root) { return .root }
        if scale.contains(pitch: pitch, root: root) { return .inScale }
        return .outOfScale
    }
}

/// Whether a MIDI pitch falls on a black key of a piano keyboard (C#, D#, F#, G#, A#).
public func isBlackKey(pitch: Int) -> Bool {
    PitchClass.isBlackKey(pitch: pitch)
}
