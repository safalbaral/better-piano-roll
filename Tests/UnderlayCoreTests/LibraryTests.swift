import Foundation
import PianoRollModel
import XCTest
@testable import UnderlayCore

final class SelectionTests: XCTestCase {
    let keys = [TrackKey(name: "Lead", number: 1), TrackKey(name: "Bass", number: 2),
                TrackKey(name: "Chords", number: 3), TrackKey(name: "Pad", number: nil)]
    var ids: [String] { keys.map(\.id) }

    func visible(_ c: ProjectChoices, editing: String? = nil, stale: Set<String> = [], showStale: Bool = false) -> [String] {
        UnderlaySelection.visibleTrackIDs(tracks: keys.shuffled(), choices: c, editingID: editing, staleIDs: stale, showStale: showStale)
    }

    func testAllTracksExceptEditedInTrackOrder() {
        XCTAssertEqual(visible(ProjectChoices(), editing: ids[0]), [ids[1], ids[2], ids[3]])
        XCTAssertEqual(visible(ProjectChoices()), ids)
    }

    func testNeverUnderlaysEditedTrackInAnyMode() {
        var c = ProjectChoices()
        c.mode = .pickedTracks
        c.picked = ids
        XCTAssertFalse(visible(c, editing: ids[1]).contains(ids[1]))
        c.solo = ids[1]
        XCTAssertEqual(visible(c, editing: ids[1]), [])
        c.mode = .allTracks
        XCTAssertEqual(visible(c, editing: ids[1]), [])
    }

    func testHidden() {
        var c = ProjectChoices()
        c.hidden = [ids[2]]
        XCTAssertEqual(visible(c, editing: ids[0]), [ids[1], ids[3]])
    }

    func testPicked() {
        var c = ProjectChoices()
        c.mode = .pickedTracks
        XCTAssertEqual(visible(c), [])
        c.togglePicked(ids[2]); c.togglePicked(ids[1])
        XCTAssertEqual(visible(c, editing: ids[0]), [ids[1], ids[2]])
        c.hidden = [ids[1]]
        XCTAssertEqual(visible(c, editing: ids[0]), [ids[2]])
        c.togglePicked(ids[2])
        XCTAssertEqual(visible(c, editing: ids[0]), [])
    }

    func testSoloOverridesModeAndHidden() {
        var c = ProjectChoices()
        c.mode = .pickedTracks
        c.hidden = [ids[3]]
        c.toggleSolo(ids[3])
        XCTAssertEqual(visible(c, editing: ids[0]), [ids[3]])
        c.toggleSolo(ids[3])
        XCTAssertNil(c.solo)
        // A solo on a track that no longer exists is ignored.
        c.mode = .allTracks
        c.solo = "9|Gone"
        XCTAssertEqual(visible(c, editing: ids[0]), [ids[1], ids[2]])
    }

    func testStaleHiddenUnlessEnabled() {
        XCTAssertEqual(visible(ProjectChoices(), editing: ids[0], stale: [ids[2]]), [ids[1], ids[3]])
        XCTAssertEqual(visible(ProjectChoices(), editing: ids[0], stale: [ids[2]], showStale: true), [ids[1], ids[2], ids[3]])
    }

    func testIsSelected() {
        var c = ProjectChoices()
        XCTAssertTrue(UnderlaySelection.isSelected(ids[1], choices: c))
        c.mode = .pickedTracks
        XCTAssertFalse(UnderlaySelection.isSelected(ids[1], choices: c))
        c.solo = ids[2]
        XCTAssertTrue(UnderlaySelection.isSelected(ids[2], choices: c))
    }

    func testTrackKey() {
        XCTAssertNil(TrackKey(editing: nil))
        XCTAssertNil(TrackKey(editing: EditingContext(trackName: nil, trackNumber: 3)))
        XCTAssertEqual(TrackKey(editing: EditingContext(trackName: " Bass ", trackNumber: 2))?.id, "2|Bass")
        XCTAssertEqual(TrackKey(name: "Bass", number: nil).id, "-|Bass")
        XCTAssertNotEqual(TrackKey(name: "Inst 1", number: 1).id, TrackKey(name: "Inst 1", number: 2).id)
        XCTAssertEqual(keys.shuffled().sorted().map(\.name), ["Lead", "Bass", "Chords", "Pad"])
    }
}

final class PaletteTests: XCTestCase {
    func testStableHashIsFixed() {
        // FNV-1a 64 of "a": a known constant, so colours never change between launches/versions.
        XCTAssertEqual(UnderlayPalette.stableHash("a"), 0xAF63_DC4C_8601_EC8C)
        XCTAssertEqual(UnderlayPalette.preferredSlot(for: "2|Bass"), UnderlayPalette.preferredSlot(for: "2|Bass"))
    }

    func testAssignmentIsDistinctWhilePaletteLasts() {
        var slots: [String: Int] = [:]
        for i in 1...UnderlayPalette.colors.count {
            let id = "\(i)|Track \(i)"
            slots[id] = UnderlayPalette.assignSlot(for: id, taken: slots.values)
        }
        XCTAssertEqual(Set(slots.values).count, UnderlayPalette.colors.count)
        // Beyond the palette: still deterministic.
        XCTAssertEqual(UnderlayPalette.assignSlot(for: "x|X", taken: slots.values), UnderlayPalette.preferredSlot(for: "x|X"))
    }

    func testColorResolution() {
        var c = ProjectChoices()
        c.colorSlots["1|A"] = 3
        var s = UnderlaySettings()
        XCTAssertEqual(UnderlayPalette.color(for: "1|A", settings: s, choices: c), UnderlayPalette.colors[3])
        c.colorOverrides["1|A"] = RGBAColor(hex: 0x123456)
        XCTAssertEqual(UnderlayPalette.color(for: "1|A", settings: s, choices: c), RGBAColor(hex: 0x123456))
        s.colorMode = .single
        XCTAssertEqual(UnderlayPalette.color(for: "1|A", settings: s, choices: c), s.singleColor)
        // Unassigned track: falls back to its preferred slot, stably.
        XCTAssertEqual(UnderlayPalette.automaticColor(for: "9|Z", choices: ProjectChoices()),
                       UnderlayPalette.colors[UnderlayPalette.preferredSlot(for: "9|Z")])
    }
}

final class LibraryTests: XCTestCase {
    let project = "/Songs/Test.logicx"

    func observation(_ track: String, _ number: Int, notes: [StoredNote], token: String? = "t1",
                     window: ObservationWindow? = ObservationWindow(unitRange: 0...1, pitches: 0...127),
                     region: String? = "R", range: ClosedRange<Double>? = nil) -> Observation {
        Observation(projectID: project, track: TrackKey(name: track, number: number), regionName: region,
                    regionUnitRange: range, timelineToken: token, window: window, notes: notes)
    }

    func testApplyCreatesTrackAssignsColourAndMarksDirty() {
        let store = MemoryUnderlayStore()
        let lib = UnderlayLibrary(store: store)
        let e = lib.apply(observation("Bass", 2, notes: [note(40, 0.1, 0.2)]))
        XCTAssertEqual(e.trackTotal, 1)
        XCTAssertEqual(e.inserted, 1)
        let c = lib.cache(for: project)
        XCTAssertEqual(c.tracks["2|Bass"]?.noteCount, 1)
        XCTAssertNotNil(c.choices.colorSlots["2|Bass"])
        XCTAssertEqual(lib.dirtyProjects, [project])
        XCTAssertTrue(lib.flush().isEmpty)
        XCTAssertEqual(store.saves, 1)
        XCTAssertTrue(lib.dirtyProjects.isEmpty)
    }

    func testRegionsAreSeparateBuckets() {
        let lib = UnderlayLibrary(store: nil)
        lib.apply(observation("Bass", 2, notes: [note(40, 0.1, 0.2)], region: "A", range: 0...0.3))
        // Region B open: only its range is authoritative, A's notes survive.
        let w = ObservationWindow(unitRange: 0...1, pitches: 0...127)
        lib.apply(observation("Bass", 2, notes: [note(41, 0.5, 0.6)], window: w, region: "B", range: 0.4...0.8))
        let t = lib.cache(for: project).tracks["2|Bass"]!
        XCTAssertEqual(t.regions.count, 2)
        XCTAssertEqual(t.noteCount, 2)
    }

    func testTimelineTokenChangeMarksStaleUntilReobserved() {
        let lib = UnderlayLibrary(store: nil)
        lib.apply(observation("Bass", 2, notes: [note(40, 0.1, 0.2)], token: "t1"))
        lib.apply(observation("Lead", 1, notes: [note(70, 0.1, 0.2)], token: "t1"))
        XCTAssertTrue(lib.cache(for: project).staleTrackIDs.isEmpty)

        XCTAssertTrue(lib.noteTimelineToken("t2", projectID: project))
        var c = lib.cache(for: project)
        XCTAssertEqual(c.staleTrackIDs, ["2|Bass", "1|Lead"])
        XCTAssertEqual(c.tracks["2|Bass"]?.noteCount, 1)   // kept, just stale

        // nil token = unknown = unchanged.
        XCTAssertFalse(lib.noteTimelineToken(nil, projectID: project))
        XCTAssertEqual(lib.cache(for: project).timelineToken, "t2")

        // Re-observing Bass under t2: old fractions dropped, fresh notes stored, not stale any more.
        let e = lib.apply(observation("Bass", 2, notes: [note(41, 0.3, 0.4)], token: "t2",
                                      window: ObservationWindow(unitRange: 0.25...0.5, pitches: 30...50)))
        XCTAssertTrue(e.droppedStaleNotes)
        c = lib.cache(for: project)
        XCTAssertEqual(c.tracks["2|Bass"]?.regions.flatMap(\.notes), [note(41, 0.3, 0.4)])
        XCTAssertEqual(c.staleTrackIDs, ["1|Lead"])
    }

    func testCaptureWithNilTokenKeepsTracksFresh() {
        let lib = UnderlayLibrary(store: nil)
        lib.apply(observation("Bass", 2, notes: [note(40, 0.1, 0.2)], token: nil))
        lib.apply(observation("Lead", 1, notes: [note(70, 0.1, 0.2)], token: nil))
        XCTAssertTrue(lib.cache(for: project).staleTrackIDs.isEmpty)
    }

    func testIndexCachedUntilNotesChange() {
        let lib = UnderlayLibrary(store: nil)
        lib.apply(observation("Bass", 2, notes: [note(40, 0.1, 0.2)]))
        let r1 = lib.cache(for: project).tracks["2|Bass"]!.revision
        XCTAssertEqual(lib.index(projectID: project, trackID: "2|Bass")?.count, 1)
        lib.apply(observation("Bass", 2, notes: [note(40, 0.1, 0.2)]))   // same notes
        XCTAssertEqual(lib.cache(for: project).tracks["2|Bass"]!.revision, r1)
        lib.apply(observation("Bass", 2, notes: [note(40, 0.1, 0.2), note(43, 0.3, 0.4)]))
        XCTAssertNotEqual(lib.cache(for: project).tracks["2|Bass"]!.revision, r1)
        XCTAssertEqual(lib.index(projectID: project, trackID: "2|Bass")?.count, 2)
    }

    func testChoicesAndForget() throws {
        let store = MemoryUnderlayStore()
        let lib = UnderlayLibrary(store: store)
        lib.apply(observation("Bass", 2, notes: [note(40, 0.1, 0.2)]))
        lib.updateChoices(projectID: project) { $0.toggleHidden("2|Bass") }
        lib.flush()
        XCTAssertEqual(store.saved[project]?.choices.hidden, ["2|Bass"])
        try lib.forget(projectID: project)
        XCTAssertNil(store.saved[project])
        XCTAssertTrue(lib.cache(for: project).tracks.isEmpty)
        XCTAssertEqual(lib.cache(for: project).choices, ProjectChoices())
    }

    func testLoadsLazilyFromStore() {
        let store = MemoryUnderlayStore()
        store.saved[project] = ProjectCache(projectID: project, tracks: ["2|Bass": makeRecord("Bass", 2, [note(40, 0.1, 0.2)])])
        let lib = UnderlayLibrary(store: store)
        XCTAssertEqual(lib.cache(for: project).tracks.count, 1)
        XCTAssertEqual(lib.index(projectID: project, trackID: "2|Bass")?.count, 1)
        XCTAssertTrue(lib.dirtyProjects.isEmpty)
    }

    func testTrackLimitDropsLeastRecentlySeen() {
        let lib = UnderlayLibrary(store: nil, limits: UnderlayLimits(maxNotesPerTrack: 3, maxTracks: 2))
        let t0 = Date(timeIntervalSinceReferenceDate: 0)
        lib.apply(observation("A", 1, notes: [note(40, 0.1, 0.2)]), now: t0)
        lib.apply(observation("B", 2, notes: [note(40, 0.1, 0.2)]), now: t0.addingTimeInterval(1))
        lib.apply(observation("C", 3, notes: (0..<5).map { note(40 + $0, 0.1, 0.2) }), now: t0.addingTimeInterval(2))
        let c = lib.cache(for: project)
        XCTAssertEqual(Set(c.tracks.keys), ["2|B", "3|C"])
        XCTAssertEqual(c.tracks["3|C"]?.noteCount, 3)
    }
}
