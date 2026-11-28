import Foundation

/// What one capture did, for `--diagnose`.
public struct CaptureEvent: Equatable, Sendable {
    public var projectID: String
    public var track: TrackKey
    public var regionBucketID: String
    public var window: ObservationWindow?
    public var observed: Int
    public var removed: Int
    public var inserted: Int
    /// Notes stored for the track afterwards.
    public var trackTotal: Int
    /// The track was stale (timeline changed) and its old notes were dropped.
    public var droppedStaleNotes: Bool
}

/// All learned notes, per project, with lazy loading, debounced-save bookkeeping and cached
/// per-track indexes. Pure logic: persistence is injected. Main-thread use only.
public final class UnderlayLibrary {
    public let store: UnderlayPersisting?
    public var limits: UnderlayLimits
    public private(set) var dirtyProjects: Set<String> = []
    private var caches: [String: ProjectCache] = [:]
    private var revisionCounter = 0
    private var indexes: [String: (revision: Int, index: UnderlayIndex)] = [:]

    public init(store: UnderlayPersisting?, limits: UnderlayLimits = .standard) {
        self.store = store; self.limits = limits
    }

    /// The cache for a project (loaded from the store the first time; empty if none).
    public func cache(for projectID: String) -> ProjectCache {
        if let c = caches[projectID] { return c }
        var c = store?.load(projectID: projectID) ?? ProjectCache(projectID: projectID)
        c.projectID = projectID
        for id in c.tracks.keys { c.tracks[id]?.revision = nextRevision() }
        caches[projectID] = c
        return c
    }

    public var loadedProjectIDs: [String] { Array(caches.keys) }

    private func nextRevision() -> Int {
        revisionCounter += 1
        return revisionCounter
    }

    private func mutate(_ projectID: String, _ body: (inout ProjectCache) -> Void) {
        var c = cache(for: projectID)
        let before = c
        body(&c)
        guard c != before else { return }
        caches[projectID] = c
        dirtyProjects.insert(projectID)
    }

    /// Records the project's current timeline token. nil means "unknown": nothing changes.
    /// Returns true when it changed (tracks captured under the old token are now stale).
    @discardableResult
    public func noteTimelineToken(_ token: String?, projectID: String) -> Bool {
        guard let token, cache(for: projectID).timelineToken != token else { return false }
        mutate(projectID) { $0.timelineToken = token }
        return true
    }

    /// Merges one observation into the cache.
    @discardableResult
    public func apply(_ o: Observation, now: Date = Date()) -> CaptureEvent {
        noteTimelineToken(o.timelineToken, projectID: o.projectID)
        let id = o.track.id
        // A region's start is read off the tracks ruler, so it jitters with zoom: reuse the bucket of the same
        // name whose start is within ~half a beat instead of minting a new one (which would duplicate its notes).
        let known = cache(for: o.projectID).tracks[id]?.regions.first { RegionBucket.isSameRegion($0, name: o.regionName, unitRange: o.regionUnitRange) }
        let bucketID = known?.id ?? RegionBucket.bucketID(regionName: o.regionName, unitRange: o.regionUnitRange)
        var event = CaptureEvent(projectID: o.projectID, track: o.track, regionBucketID: bucketID, window: o.window,
                                 observed: o.notes.count, removed: 0, inserted: 0, trackTotal: 0,
                                 droppedStaleNotes: false)
        let rev = nextRevision()
        mutate(o.projectID) { c in
            var record = c.tracks[id] ?? TrackRecord(key: o.track, lastSeen: now)
            if c.tracks[id] == nil {
                let slot = UnderlayPalette.assignSlot(for: id, taken: c.choices.colorSlots.values)
                c.choices.colorSlots[id] = c.choices.colorSlots[id] ?? slot
            }
            if c.isStale(record) {
                // Old fractions are no longer comparable with what we see now.
                record.regions = []
                event.droppedStaleNotes = true
            }
            record.key = o.track
            record.timelineToken = c.timelineToken
            record.lastSeen = now
            var bucket = record.regions.first { $0.id == bucketID }
                ?? RegionBucket(id: bucketID, name: o.regionName, unitRange: o.regionUnitRange, notes: [], lastSeen: now)
            let merged = Capture.merge(existing: bucket.notes, observed: o.notes, window: o.window)
            bucket.notes = merged.notes
            bucket.name = o.regionName
            bucket.unitRange = o.regionUnitRange
            bucket.lastSeen = now
            if let i = record.regions.firstIndex(where: { $0.id == bucketID }) {
                record.regions[i] = bucket
            } else {
                record.regions.append(bucket)
            }
            // The same note seen through another view of this track (one region vs several open together)
            // must live in one bucket only, or it would be drawn twice.
            for i in record.regions.indices where record.regions[i].id != bucketID {
                record.regions[i].notes.removeAll { n in o.notes.contains { $0.overlaps(n) } }
            }
            record.regions.removeAll { $0.notes.isEmpty && $0.id != bucketID }
            // Keep the revision (and so the cached index) when the notes did not actually change.
            if c.tracks[id].map({ $0.regions.map(\.notes) != record.regions.map(\.notes) }) ?? true {
                record.revision = rev
            }
            c.tracks[id] = record
            c.enforce(limits)
            event.removed = merged.removed
            event.inserted = merged.inserted
            event.trackTotal = c.tracks[id]?.noteCount ?? 0
        }
        return event
    }

    public func updateChoices(projectID: String, _ body: (inout ProjectChoices) -> Void) {
        mutate(projectID) { body(&$0.choices) }
    }

    /// Replaces a project's cache wholesale (demo seeding, tests).
    public func replace(_ cache: ProjectCache) {
        var c = cache
        c.enforce(limits)
        for id in c.tracks.keys { c.tracks[id]?.revision = nextRevision() }
        caches[c.projectID] = c
        dirtyProjects.insert(c.projectID)
        indexes = indexes.filter { !$0.key.hasPrefix(c.projectID + "\u{1}") }
    }

    /// Deletes everything learned for a project, in memory and on disk.
    public func forget(projectID: String) throws {
        caches[projectID] = ProjectCache(projectID: projectID)
        dirtyProjects.remove(projectID)
        indexes = indexes.filter { !$0.key.hasPrefix(projectID + "\u{1}") }
        try store?.delete(projectID: projectID)
    }

    /// Index of a track's notes, rebuilt only when the track changed.
    public func index(projectID: String, trackID: String) -> UnderlayIndex? {
        guard let record = cache(for: projectID).tracks[trackID] else { return nil }
        let key = projectID + "\u{1}" + trackID
        if let hit = indexes[key], hit.revision == record.revision { return hit.index }
        let index = UnderlayIndex(record: record)
        indexes[key] = (record.revision, index)
        return index
    }

    /// Writes every dirty project. Returns the errors (the projects stay dirty).
    @discardableResult
    public func flush() -> [Error] {
        guard let store else { dirtyProjects.removeAll(); return [] }
        var errors: [Error] = []
        for id in dirtyProjects.sorted() {
            guard let c = caches[id] else { dirtyProjects.remove(id); continue }
            do {
                try store.save(c)
                dirtyProjects.remove(id)
            } catch {
                errors.append(error)
            }
        }
        return errors
    }
}
