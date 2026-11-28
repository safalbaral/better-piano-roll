// The learning cache: what Underlay remembers about each project's tracks.
//
// Logic exposes notes only for the region open in the piano roll, so every time a region is
// shown, Underlay records its notes here. Horizontal positions are stored as fractions of the
// piano roll's full content width (`PianoRollGeometry.unitX`), which do not change with scroll or
// zoom; vertical positions are MIDI pitches.

import Foundation
import PianoRollModel

/// Identity of a track within a project: its name plus (if known) its number.
public struct TrackKey: Hashable, Codable, Comparable, Sendable {
    public var name: String
    public var number: Int?

    public init(name: String, number: Int?) {
        self.name = name; self.number = number
    }

    /// The track open in the editor, or nil when the host did not say (then nothing is captured).
    public init?(editing: EditingContext?) {
        guard let raw = editing?.trackName else { return nil }
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        self.init(name: name, number: editing?.trackNumber)
    }

    /// Stable string identifier used as dictionary key and in the stored file.
    public var id: String { "\(number.map(String.init) ?? "-")|\(name)" }

    public var displayName: String { name }

    /// By number (unknown numbers last), then name.
    public static func < (a: TrackKey, b: TrackKey) -> Bool {
        switch (a.number, b.number) {
        case let (x?, y?) where x != y: return x < y
        case (_?, nil): return true
        case (nil, _?): return false
        default: return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
}

/// One remembered note: pitch plus horizontal extent as fractions of the content width.
public struct StoredNote: Hashable, Sendable {
    public var pitch: Int
    public var start: Double
    public var end: Double

    public init(pitch: Int, start: Double, end: Double) {
        self.pitch = pitch; self.start = start; self.end = max(start, end)
    }

    public var length: Double { end - start }

    /// Same pitch and overlapping in time (touching ends do not count).
    public func overlaps(_ o: StoredNote, epsilon: Double = 1e-9) -> Bool {
        pitch == o.pitch && start < o.end - epsilon && o.start < end - epsilon
    }

    static func ordered(_ a: StoredNote, _ b: StoredNote) -> Bool {
        a.start != b.start ? a.start < b.start : a.pitch != b.pitch ? a.pitch < b.pitch : a.end < b.end
    }
}

/// Notes captured while one particular region was open. Keeping regions apart means opening
/// region B of a track never erases what was learned from region A of the same track.
public struct RegionBucket: Equatable, Sendable {
    public var id: String
    public var name: String?
    public var unitRange: ClosedRange<Double>?
    /// Sorted by start (then pitch).
    public var notes: [StoredNote]
    public var lastSeen: Date

    public init(id: String, name: String?, unitRange: ClosedRange<Double>?, notes: [StoredNote], lastSeen: Date) {
        self.id = id; self.name = name; self.unitRange = unitRange
        self.notes = notes.sorted(by: StoredNote.ordered); self.lastSeen = lastSeen
    }

    /// Bucket identity for a region: its name plus (when known) where it starts.
    public static func bucketID(regionName: String?, unitRange: ClosedRange<Double>?) -> String {
        let name = regionName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let r = unitRange else { return name }
        return name + "@" + String(format: "%.5f", r.lowerBound)
    }

    /// Start positions closer than this (fraction of the project) are the same region seen at another zoom.
    public static let startTolerance = 0.001

    public static func isSameRegion(_ bucket: RegionBucket, name: String?, unitRange: ClosedRange<Double>?) -> Bool {
        let a = bucket.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let b = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard a == b else { return false }
        switch (bucket.unitRange, unitRange) {
        case (nil, nil): return true
        case let (x?, y?): return abs(x.lowerBound - y.lowerBound) < startTolerance
        default: return false
        }
    }
}

/// Everything learned about one track.
public struct TrackRecord: Equatable, Sendable {
    public var key: TrackKey
    public var regions: [RegionBucket]
    /// Project timeline token when this track was last captured (nil = unknown).
    public var timelineToken: String?
    public var lastSeen: Date
    /// Changes on every mutation (process-local, not persisted); lets callers cache derived indexes.
    public var revision: Int = 0

    public init(key: TrackKey, regions: [RegionBucket] = [], timelineToken: String? = nil, lastSeen: Date) {
        self.key = key; self.regions = regions; self.timelineToken = timelineToken; self.lastSeen = lastSeen
    }

    public var noteCount: Int { regions.reduce(0) { $0 + $1.notes.count } }
}

public enum SelectionMode: String, Codable, CaseIterable, Sendable {
    /// Every cached track except the one being edited.
    case allTracks
    /// Only the tracks the user picked.
    case pickedTracks
}

/// Per-project choices about which tracks to show in the underlay and how to colour them. Track references are
/// `TrackKey.id` strings.
public struct ProjectChoices: Codable, Equatable, Sendable {
    public var mode: SelectionMode = .allTracks
    /// Picked tracks, in the order they were added.
    public var picked: [String] = []
    public var hidden: Set<String> = []
    /// When set, only this track is shown in the underlay.
    public var solo: String?
    /// User colour per track (overrides the palette in per-track colour mode).
    public var colorOverrides: [String: RGBAColor] = [:]
    /// Palette slot assigned to each track the first time it was seen.
    public var colorSlots: [String: Int] = [:]

    public init() {}

    public func isPicked(_ id: String) -> Bool { picked.contains(id) }

    public mutating func togglePicked(_ id: String) {
        if let i = picked.firstIndex(of: id) { picked.remove(at: i) } else { picked.append(id) }
    }

    public mutating func toggleHidden(_ id: String) {
        if hidden.contains(id) { hidden.remove(id) } else { hidden.insert(id) }
    }

    public mutating func toggleSolo(_ id: String) {
        solo = solo == id ? nil : id
    }

    /// Drops references to tracks that no longer exist (keeps choices for `keep`).
    public mutating func prune(keeping ids: Set<String>) {
        picked.removeAll { !ids.contains($0) }
        hidden = hidden.intersection(ids)
        if let s = solo, !ids.contains(s) { solo = nil }
        colorOverrides = colorOverrides.filter { ids.contains($0.key) }
        colorSlots = colorSlots.filter { ids.contains($0.key) }
    }

    enum CodingKeys: String, CodingKey { case mode, picked, hidden, solo, colorOverrides, colorSlots }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var s = ProjectChoices()
        if let v = try? c.decodeIfPresent(SelectionMode.self, forKey: .mode) { s.mode = v }
        if let v = try? c.decodeIfPresent([String].self, forKey: .picked) { s.picked = v }
        if let v = try? c.decodeIfPresent([String].self, forKey: .hidden) { s.hidden = Set(v) }
        if let v = try? c.decodeIfPresent(String.self, forKey: .solo) { s.solo = v }
        if let v = try? c.decodeIfPresent([String: RGBAColor].self, forKey: .colorOverrides) { s.colorOverrides = v }
        if let v = try? c.decodeIfPresent([String: Int].self, forKey: .colorSlots) { s.colorSlots = v }
        self = s
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mode, forKey: .mode)
        try c.encode(picked, forKey: .picked)
        try c.encode(hidden.sorted(), forKey: .hidden)
        try c.encodeIfPresent(solo, forKey: .solo)
        try c.encode(colorOverrides, forKey: .colorOverrides)
        try c.encode(colorSlots, forKey: .colorSlots)
    }
}

/// Size limits for one project's cache.
public struct UnderlayLimits: Equatable, Sendable {
    public var maxNotesPerTrack: Int
    public var maxTracks: Int
    public init(maxNotesPerTrack: Int = 20_000, maxTracks: Int = 200) {
        self.maxNotesPerTrack = max(1, maxNotesPerTrack); self.maxTracks = max(1, maxTracks)
    }
    public static let standard = UnderlayLimits()
}

/// Everything remembered for one project.
public struct ProjectCache: Equatable, Sendable {
    public var projectID: String
    /// Latest timeline token seen for the project (nil = never exposed by the host).
    public var timelineToken: String?
    /// Keyed by `TrackKey.id`.
    public var tracks: [String: TrackRecord]
    public var choices: ProjectChoices

    public init(projectID: String, timelineToken: String? = nil, tracks: [String: TrackRecord] = [:],
                choices: ProjectChoices = ProjectChoices()) {
        self.projectID = projectID; self.timelineToken = timelineToken; self.tracks = tracks; self.choices = choices
    }

    /// A track is stale when it was captured under a different timeline token than the current one,
    /// so its stored fractions no longer line up. Unknown tokens never make a track stale.
    public func isStale(_ record: TrackRecord) -> Bool {
        guard let current = timelineToken, let t = record.timelineToken else { return false }
        return current != t
    }

    public var staleTrackIDs: Set<String> {
        Set(tracks.values.filter(isStale).map(\.key.id))
    }

    /// Tracks sorted for display (number, then name).
    public var sortedTracks: [TrackRecord] { tracks.values.sorted { $0.key < $1.key } }

    public var noteCount: Int { tracks.values.reduce(0) { $0 + $1.noteCount } }

    /// Applies `limits`: drops least-recently-seen tracks beyond `maxTracks`, and within a track
    /// drops least-recently-seen regions (then trailing notes) beyond `maxNotesPerTrack`.
    public mutating func enforce(_ limits: UnderlayLimits) {
        if tracks.count > limits.maxTracks {
            let keep = tracks.values.sorted { $0.lastSeen > $1.lastSeen }.prefix(limits.maxTracks).map(\.key.id)
            tracks = tracks.filter { keep.contains($0.key) }
        }
        for (id, var record) in tracks where record.noteCount > limits.maxNotesPerTrack {
            record.regions.sort { $0.lastSeen > $1.lastSeen }
            var budget = limits.maxNotesPerTrack
            var kept: [RegionBucket] = []
            for var r in record.regions where budget > 0 {
                if r.notes.count > budget { r.notes = Array(r.notes.prefix(budget)) }
                budget -= r.notes.count
                kept.append(r)
            }
            record.regions = kept
            tracks[id] = record
        }
        choices.prune(keeping: Set(tracks.keys))
    }
}
