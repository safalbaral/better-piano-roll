import Foundation
import XCTest
@testable import UnderlayCore

final class StoreTests: XCTestCase {
    let project = "/Users/me/Music/Logic/My Song.logicx"

    func sampleCache() -> ProjectCache {
        var c = ProjectCache(projectID: project, timelineToken: "tok")
        var bass = makeRecord("Bass", 2, [note(40, 0.1, 0.2), note(43, 0.25, 0.5)], token: "tok")
        bass.regions.append(RegionBucket(id: "B@0.50000", name: "B", unitRange: 0.5...0.75, notes: [note(41, 0.5, 0.55)],
                                         lastSeen: Date(timeIntervalSinceReferenceDate: 2000)))
        c.tracks[bass.key.id] = bass
        let pad = makeRecord("Pad", nil, [note(70, 0.0, 0.9)])
        c.tracks[pad.key.id] = pad
        c.choices.mode = .pickedTracks
        c.choices.picked = ["-|Pad"]
        c.choices.hidden = ["2|Bass"]
        c.choices.solo = "-|Pad"
        c.choices.colorOverrides["2|Bass"] = RGBAColor(hex: 0x336699)
        c.choices.colorSlots = ["2|Bass": 4, "-|Pad": 1]
        return c
    }

    func testRoundTrip() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = UnderlayFileStore(directory: dir)
        let c = sampleCache()
        try store.save(c)
        let loaded = try XCTUnwrap(store.load(projectID: project))
        XCTAssertEqual(loaded.timelineToken, "tok")
        XCTAssertEqual(loaded.choices, c.choices)
        XCTAssertEqual(Set(loaded.tracks.keys), Set(c.tracks.keys))
        for (id, t) in c.tracks {
            let l = try XCTUnwrap(loaded.tracks[id])
            XCTAssertEqual(l.key, t.key)
            XCTAssertEqual(l.timelineToken, t.timelineToken)
            XCTAssertEqual(l.lastSeen, t.lastSeen)
            XCTAssertEqual(l.regions.map(\.notes), t.regions.map(\.notes))
            XCTAssertEqual(l.regions.map(\.unitRange), t.regions.map(\.unitRange))
            XCTAssertEqual(l.regions.map(\.name), t.regions.map(\.name))
        }
        // No temp files left behind (atomic write).
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(files, [UnderlayFileStore.fileName(for: project)])
    }

    func testFileNameStableReadableAndDistinct() {
        let a = UnderlayFileStore.fileName(for: project)
        XCTAssertEqual(a, UnderlayFileStore.fileName(for: project))
        XCTAssertTrue(a.hasPrefix("My_Songlogicx-"))
        XCTAssertTrue(a.hasSuffix(".json"))
        XCTAssertNotEqual(a, UnderlayFileStore.fileName(for: "/Other/My Song.logicx"))
        XCTAssertFalse(UnderlayFileStore.fileName(for: "../../etc/passwd").contains("/"))
    }

    func testMissingAndCorruptFilesReadAsEmpty() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = UnderlayFileStore(directory: dir)
        XCTAssertNil(store.load(projectID: project))
        for garbage in [Data("not json".utf8), Data(), Data(#"{"version":1}"#.utf8), Data([0xFF, 0x00, 0x13])] {
            try garbage.write(to: store.fileURL(for: project))
            XCTAssertNil(store.load(projectID: project))
            // The library starts empty and keeps working.
            let lib = UnderlayLibrary(store: store)
            XCTAssertTrue(lib.cache(for: project).tracks.isEmpty)
        }
    }

    func testForeignProjectInFileIsIgnored() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = UnderlayFileStore(directory: dir)
        var other = sampleCache()
        other.projectID = "/elsewhere.logicx"
        try store.save(other)
        try FileManager.default.moveItem(at: store.fileURL(for: other.projectID), to: store.fileURL(for: project))
        XCTAssertNil(store.load(projectID: project))
    }

    func testBadTracksAndNotesSkippedLeniently() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = UnderlayFileStore(directory: dir)
        let json = """
        {"version":1,"projectID":"\(project)","choices":{"mode":"bogus"},
         "tracks":[{"name":"Bass","number":2,"lastSeen":0,"regions":[{"id":"r","lastSeen":0,"notes":[40,0.1,0.2, 300,0.1,0.2, 41,0.3]}]},
                   {"name":5},
                   {"name":"  ","lastSeen":0,"regions":[]}]}
        """
        try Data(json.utf8).write(to: store.fileURL(for: project))
        let c = try XCTUnwrap(store.load(projectID: project))
        XCTAssertEqual(c.choices.mode, .allTracks)
        XCTAssertEqual(c.tracks.count, 1)
        XCTAssertEqual(c.tracks["2|Bass"]?.regions.first?.notes, [note(40, 0.1, 0.2)])
    }

    func testCapsAppliedOnSaveAndLoad() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let limits = UnderlayLimits(maxNotesPerTrack: 10, maxTracks: 3)
        var c = ProjectCache(projectID: project)
        for i in 0..<5 {
            let notes = (0..<25).map { note(40, Double($0) / 100, Double($0) / 100 + 0.005) }
            c.tracks["\(i)|T\(i)"] = makeRecord("T\(i)", i, notes, seen: Date(timeIntervalSinceReferenceDate: Double(i)))
        }
        c.choices.hidden = ["0|T0", "4|T4"]
        let store = UnderlayFileStore(directory: dir, limits: limits)
        try store.save(c)
        let loaded = try XCTUnwrap(store.load(projectID: project))
        XCTAssertEqual(Set(loaded.tracks.keys), ["2|T2", "3|T3", "4|T4"])   // most recently seen
        XCTAssertTrue(loaded.tracks.values.allSatisfy { $0.noteCount == 10 })
        XCTAssertEqual(loaded.choices.hidden, ["4|T4"])                      // choices for dropped tracks pruned
    }

    func testPerTrackCapPrefersRecentRegions() {
        var c = ProjectCache(projectID: project)
        var t = makeRecord("A", 1, [])
        t.regions = [
            RegionBucket(id: "old", name: nil, unitRange: nil, notes: (0..<6).map { note(40, Double($0) / 10, 1) },
                         lastSeen: Date(timeIntervalSinceReferenceDate: 1)),
            RegionBucket(id: "new", name: nil, unitRange: nil, notes: (0..<6).map { note(50, Double($0) / 10, 1) },
                         lastSeen: Date(timeIntervalSinceReferenceDate: 2)),
        ]
        c.tracks[t.key.id] = t
        c.enforce(UnderlayLimits(maxNotesPerTrack: 8, maxTracks: 10))
        let r = c.tracks[t.key.id]!.regions
        XCTAssertEqual(r.map(\.id), ["new", "old"])
        XCTAssertEqual(r.map(\.notes.count), [6, 2])
    }
}

final class SettingsTests: XCTestCase {
    private final class MemoryStorage: SettingsStorage {
        var values: [String: Any] = [:]
        func data(forKey key: String) -> Data? { values[key] as? Data }
        func set(_ value: Any?, forKey key: String) { values[key] = value }
    }

    func testDefaults() {
        let d = UnderlaySettings.defaults
        XCTAssertTrue(d.underlayEnabled)
        XCTAssertEqual(d.style, .filled)
        XCTAssertEqual(d.colorMode, .perTrack)
        XCTAssertEqual(d.toggleShortcut, ShortcutSetting(keyCode: 0x20, modifiers: 0b1011))   // ⌃⌥⌘U
        XCTAssertEqual(d.pickShortcut, ShortcutSetting(keyCode: 0x23, modifiers: 0b1011))     // ⌃⌥⌘P
        XCTAssertFalse(d.showStaleTracks)
        XCTAssertTrue(d.hoverTooltips)
        XCTAssertFalse(d.clickUnderlayNoteOpensRegion)    // clicks pass through by default
        XCTAssertEqual(d, d.sanitized())
    }

    func testRoundTripAndClearedShortcuts() throws {
        var s = UnderlaySettings()
        s.style = .outline
        s.colorMode = .single
        s.singleColor = RGBAColor(hex: 0x102030)
        s.strength = 0.9
        s.toggleShortcut = nil
        s.pickShortcut = ShortcutSetting(keyCode: 0x22, modifiers: 8)
        s.clickUnderlayNoteOpensRegion = true
        let store = SettingsStore(storage: MemoryStorage())
        store.save(s)
        XCTAssertEqual(store.load(), s)
    }

    func testLenientDecoding() throws {
        let json = #"{"style":"framed","strength":7,"colorMode":"rainbow","pickShortcutCleared":true}"#
        let s = try JSONDecoder().decode(UnderlaySettings.self, from: Data(json.utf8))
        XCTAssertEqual(s.style, .framed)
        XCTAssertEqual(s.strength, UnderlaySettings.strengthRange.upperBound)
        XCTAssertEqual(s.colorMode, .perTrack)
        XCTAssertNil(s.pickShortcut)
        XCTAssertEqual(s.toggleShortcut, .defaultToggle)
        XCTAssertEqual(s.version, UnderlaySettings.currentVersion)
    }

    func testGarbageLoadsDefaults() {
        let storage = MemoryStorage()
        storage.values[SettingsStore.defaultsKey] = Data("{".utf8)
        XCTAssertEqual(SettingsStore(storage: storage).load(), .defaults)
    }
}
