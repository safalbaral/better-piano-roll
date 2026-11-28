// Persistence: one JSON file per project, written atomically. A missing, corrupt or foreign file
// reads as an empty cache; nothing here ever throws on load.

import Foundation

public protocol UnderlayPersisting: AnyObject {
    /// The stored cache for a project, or nil when there is none (or it is unreadable).
    func load(projectID: String) -> ProjectCache?
    func save(_ cache: ProjectCache) throws
    func delete(projectID: String) throws
}

/// On-disk format. Notes are stored as a flat `[pitch, start, end, pitch, start, end, …]` array to
/// keep files small.
struct ProjectFile: Codable {
    static let currentVersion = 1

    var version: Int
    var projectID: String
    var timelineToken: String?
    var choices: ProjectChoices
    var tracks: [TrackFile]

    struct TrackFile: Codable {
        var name: String
        var number: Int?
        var timelineToken: String?
        var lastSeen: Double
        var regions: [RegionFile]
    }

    struct RegionFile: Codable {
        var id: String
        var name: String?
        var range: [Double]?
        var lastSeen: Double
        var notes: [Double]
    }

    init(cache: ProjectCache) {
        version = Self.currentVersion
        projectID = cache.projectID
        timelineToken = cache.timelineToken
        choices = cache.choices
        tracks = cache.sortedTracks.map { t in
            TrackFile(name: t.key.name, number: t.key.number, timelineToken: t.timelineToken,
                      lastSeen: t.lastSeen.timeIntervalSinceReferenceDate,
                      regions: t.regions.map { r in
                          var flat: [Double] = []
                          flat.reserveCapacity(r.notes.count * 3)
                          for n in r.notes { flat.append(Double(n.pitch)); flat.append(n.start); flat.append(n.end) }
                          return RegionFile(id: r.id, name: r.name, range: r.unitRange.map { [$0.lowerBound, $0.upperBound] },
                                            lastSeen: r.lastSeen.timeIntervalSinceReferenceDate, notes: flat)
                      })
        }
    }

    // Lenient decoding: a bad track or region is skipped, not fatal.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 0
        projectID = try c.decode(String.self, forKey: .projectID)
        timelineToken = try? c.decodeIfPresent(String.self, forKey: .timelineToken)
        choices = (try? c.decodeIfPresent(ProjectChoices.self, forKey: .choices)) ?? ProjectChoices()
        let lossy = (try? c.decodeIfPresent([Lossy<TrackFile>].self, forKey: .tracks)) ?? []
        tracks = lossy.compactMap(\.value)
    }

    func cache(limits: UnderlayLimits) -> ProjectCache {
        var out = ProjectCache(projectID: projectID, timelineToken: timelineToken, choices: choices)
        for t in tracks {
            let name = t.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            let key = TrackKey(name: name, number: t.number)
            var regions: [RegionBucket] = []
            for r in t.regions {
                var notes: [StoredNote] = []
                notes.reserveCapacity(r.notes.count / 3)
                var i = 0
                while i + 2 < r.notes.count {
                    let p = r.notes[i], s = r.notes[i + 1], e = r.notes[i + 2]
                    i += 3
                    guard p.isFinite, s.isFinite, e.isFinite, p >= 0, p <= 127 else { continue }
                    notes.append(StoredNote(pitch: Int(p), start: s, end: e))
                }
                var range: ClosedRange<Double>?
                if let rr = r.range, rr.count == 2, rr[0].isFinite, rr[1].isFinite, rr[0] <= rr[1] { range = rr[0]...rr[1] }
                regions.append(RegionBucket(id: r.id, name: r.name, unitRange: range, notes: notes,
                                            lastSeen: Date(timeIntervalSinceReferenceDate: r.lastSeen)))
            }
            out.tracks[key.id] = TrackRecord(key: key, regions: regions, timelineToken: t.timelineToken,
                                             lastSeen: Date(timeIntervalSinceReferenceDate: t.lastSeen))
        }
        out.enforce(limits)
        return out
    }

    struct Lossy<T: Decodable>: Decodable {
        var value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }
}

/// Files under a directory (normally `~/Library/Application Support/BetterPianoRoll/`).
public final class UnderlayFileStore: UnderlayPersisting {
    public let directory: URL
    public var limits: UnderlayLimits

    public init(directory: URL, limits: UnderlayLimits = .standard) {
        self.directory = directory; self.limits = limits
    }

    /// `~/Library/Application Support/<folder>/`.
    public static func applicationSupportDirectory(folder: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent(folder, isDirectory: true)
    }

    /// File name: a short readable prefix plus a stable hash of the full identifier.
    public static func fileName(for projectID: String) -> String {
        let last = (projectID as NSString).lastPathComponent
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ "))
        let readable = String(String.UnicodeScalarView(last.unicodeScalars.filter { allowed.contains($0) }).prefix(40))
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: " ", with: "_")
        let hash = String(format: "%016llx", UnderlayPalette.stableHash(projectID))
        return (readable.isEmpty ? "" : readable + "-") + hash + ".json"
    }

    public func fileURL(for projectID: String) -> URL {
        directory.appendingPathComponent(Self.fileName(for: projectID))
    }

    public func load(projectID: String) -> ProjectCache? {
        guard let data = try? Data(contentsOf: fileURL(for: projectID)),
              let file = try? JSONDecoder().decode(ProjectFile.self, from: data),
              file.projectID == projectID else { return nil }
        return file.cache(limits: limits)
    }

    public func save(_ cache: ProjectCache) throws {
        var capped = cache
        capped.enforce(limits)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(ProjectFile(cache: capped))
        try data.write(to: fileURL(for: cache.projectID), options: [.atomic])
    }

    public func delete(projectID: String) throws {
        let url = fileURL(for: projectID)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}
