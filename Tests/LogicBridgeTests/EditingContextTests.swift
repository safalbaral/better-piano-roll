import CoreGraphics
import PianoRollModel
import XCTest
@testable import LogicBridge

/// Notes, content frame, editing context, track list and HostActions on the real Logic 12.4 dumps.
final class EditingContextTests: XCTestCase {
    static func load(_ name: String) -> AXNode {
        let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Resources")!
        return try! JSONDecoder().decode(AXCaptureResult.self, from: Data(contentsOf: url)).root
    }
    static let fourNotes = load("logic-12.4-main-window-four-notes")
    static let empty = load("logic-12.4-main-window-empty-pianoroll")

    // helpers
    func path(_ root: AXNode, where p: (AXNode) -> Bool) -> [Int] {
        root.firstMatch(limits: AXQueryLimits(maxDepth: 64, maxVisited: .max, maxChildrenPerNode: .max), where: p)!.indexPath
    }
    func mutate(_ root: inout AXNode, at path: [Int], _ f: (inout AXNode) -> Void) {
        if path.isEmpty { f(&root); return }
        mutate(&root.children[path[0]], at: Array(path.dropFirst()), f)
    }
    func read(_ w: AXNode) throws -> (LocatedPianoRoll<AXNode>, PianoRollReading) {
        let loc = LogicPianoRollLocator(clock: { 0 })
        let l = try XCTUnwrap(loc.locate(in: w))
        return (l, try loc.read(l))
    }
    var lanePath: [Int] { path(Self.fourNotes) { $0.role == "AXLayoutArea" && $0.roleDescription == "Track Background" && $0.axDescription != "" } }
    var regionPath: [Int] { path(Self.fourNotes) { $0.roleDescription == "Region" } }

    // MARK: notes + content frame

    func testFourRealNotes() throws {
        let (_, r) = try read(Self.fourNotes)
        let g = r.geometry
        // Rows: top of pitch p = -220 + (127 - p) * 16.
        XCTAssertEqual(g.pitch.rowTopY(forPitch: 56), 916)   // G♯2 (Logic C3 = MIDI 60)
        XCTAssertEqual(g.pitch.rowTopY(forPitch: 59), 868)   // B2
        XCTAssertEqual(g.pitch.rowTopY(forPitch: 54), 948)   // F♯2
        XCTAssertEqual(g.pitch.rowTopY(forPitch: 60), 852)   // C3
        XCTAssertEqual(r.notes, [
            NoteRect(pitch: 56, frame: CGRect(x: 665, y: 916, width: 72, height: 16)),
            NoteRect(pitch: 59, frame: CGRect(x: 880, y: 868, width: 72, height: 16)),
            NoteRect(pitch: 54, frame: CGRect(x: 1096, y: 948, width: 71, height: 16)),
            NoteRect(pitch: 60, frame: CGRect(x: 1383, y: 852, width: 72, height: 16)),
        ])
        XCTAssertEqual(g.gridFrame, CGRect(x: 513, y: 702, width: 1150, height: 331))
        // Timeline span: the layout area (-923, 147015 wide) minus Logic's fixed 9 pt pad on each side.
        XCTAssertEqual(g.contentFrame, CGRect(x: -914, y: -220, width: 146997, height: 2048))
        XCTAssertEqual(g.unitX(forGlobalX: 665)!, 1579.0 / 146997.0, accuracy: 1e-12)
    }

    func testContentFrameOnEmptyFixture() throws {
        let (_, r) = try read(Self.empty)
        XCTAssertEqual(r.geometry.contentFrame, CGRect(x: 522, y: -220, width: 40960, height: 2048))
        XCTAssertTrue(r.notes.isEmpty)
    }

    func testNonNoteChildrenAreIgnored() throws {
        var w = Self.fourNotes
        let la = path(w) { $0.role == "AXLayoutArea" && $0.axDescription == "Piano Roll" }
        mutate(&w, at: la) { $0.children.append(AXNode(role: "AXGroup", frame: CGRect(x: 600, y: 852, width: 50, height: 16))) }
        XCTAssertEqual(try read(w).1.notes.count, 4)
    }

    // MARK: editing context

    func testEditingContextFourNotes() throws {
        let (_, r) = try read(Self.fourNotes)
        let e = try XCTUnwrap(r.editing)
        XCTAssertEqual(e.trackName, "Inst 1")
        XCTAssertEqual(e.trackNumber, 1)
        XCTAssertEqual(e.regionName, "Inst 1")
        XCTAssertEqual(e.timelineToken, "2111062325329920.00")
        // Region (631..679) in tracks ruler [571 = Start Marker right edge, 6715 = End Marker left edge],
        // mapped onto the piano-roll ruler [-914, 146083], expressed in content units (-923, w 147015).
        let f0 = 60.0 / 6144.0, f1 = 108.0 / 6144.0
        let u0 = f0, u1 = f1   // 5/512 and 9/512 of the project: beat 5 to beat 9
        let range = try XCTUnwrap(e.regionUnitRange)
        XCTAssertEqual(range.lowerBound, u0, accuracy: 1e-12)   // = 0.009765625
        XCTAssertEqual(range.upperBound, u1, accuracy: 1e-12)   // = 0.017578125
        // Sanity: the region (2|2 … 3|2) contains all four notes.
        let x0 = r.geometry.globalX(forUnitX: range.lowerBound)!, x1 = r.geometry.globalX(forUnitX: range.upperBound)!
        for n in r.notes { XCTAssertTrue(n.frame.minX >= x0 && n.frame.maxX <= x1, "\(n) in \(x0)…\(x1)") }
    }

    func testNoSelectedRegionFallsBackToSelectedHeader() throws {
        // Empty fixture: no attributes captured → focus radio button ("Has Focus" = 1) identifies the header.
        let e = try XCTUnwrap(try read(Self.empty).1.editing)
        XCTAssertEqual(e, EditingContext(trackName: "Inst 1", trackNumber: 1, regionName: nil, regionUnitRange: nil,
                                         timelineToken: "2111062325329920.00"))
        // Four-notes fixture with the region deselected → header's AXSelected.
        var w = Self.fourNotes
        mutate(&w, at: regionPath) { $0.attributes?["AXSelected"] = "false" }
        let e2 = try XCTUnwrap(try read(w).1.editing)
        XCTAssertEqual(e2.trackName, "Inst 1")
        XCTAssertNil(e2.regionName)
        XCTAssertNil(e2.regionUnitRange)
    }

    func testTwoSelectedRegionsOnOneLane() throws {
        var w = Self.fourNotes
        mutate(&w, at: lanePath) { lane in
            var second = lane.children[0]
            second.frame = CGRect(x: 700, y: 193, width: 48, height: 64)
            second.axDescription = "Inst 1.1"
            lane.children.append(second)
        }
        let e = try XCTUnwrap(try read(w).1.editing)
        XCTAssertEqual(e.trackName, "Inst 1")
        XCTAssertEqual(e.trackNumber, 1)
        XCTAssertNil(e.regionName)
        XCTAssertNil(e.regionUnitRange)
    }

    func testSelectedRegionsAcrossLanes() throws {
        var w = Self.fourNotes
        let lanes = Array(lanePath.dropLast())
        mutate(&w, at: lanes) { group in
            var lane2 = group.children[0]
            lane2.axDescription = "Track 2 “Bass”"
            lane2.frame = CGRect(x: 562, y: 257, width: 1118, height: 65)
            lane2.children[0].axDescription = "Bass"
            lane2.children[0].frame = CGRect(x: 631, y: 258, width: 48, height: 64)
            group.children.insert(lane2, at: 1)
        }
        let e = try XCTUnwrap(try read(w).1.editing)
        XCTAssertNil(e.trackName)
        XCTAssertNil(e.trackNumber)
        XCTAssertNil(e.regionName)
        XCTAssertEqual(e.timelineToken, "2111062325329920.00")
    }

    func testTracksAreaAbsentGivesTokenOnly() throws {
        var w = Self.fourNotes
        let tracksGroupPath = Array(lanePath.dropLast(6))   // window child AXGroup "Tracks"
        XCTAssertEqual(w[path: tracksGroupPath]?.axDescription, "Tracks")
        mutate(&w, at: Array(tracksGroupPath.dropLast())) { $0.children.remove(at: tracksGroupPath.last!) }
        let (l, r) = try read(w)
        XCTAssertNil(l.anchors["tracksLanes"])
        XCTAssertEqual(r.editing, EditingContext(timelineToken: "2111062325329920.00"))
        XCTAssertEqual(r.notes.count, 4)
    }

    func testStructureChangeRefreshesSlowStateImmediately() throws {
        let loc = LogicPianoRollLocator(clock: { 0 })
        var l = try XCTUnwrap(loc.locate(in: Self.fourNotes))
        XCTAssertEqual(try loc.read(l).notes.count, 4)
        l.noteContainer!.children.removeLast()
        XCTAssertEqual(try loc.read(l).notes.count, 4, "within the refresh interval: cached")
        loc.hostStructureDidChange()
        XCTAssertEqual(try loc.read(l).notes.count, 3)
    }

    // MARK: description parsing

    func testTrackDescriptionParsing() {
        let cases: [(String?, Int?, String?)] = [
            ("Track 1 “Inst 1”", 1, "Inst 1"),
            ("Track 12 “My 7 Song”", 12, "My 7 Song"),
            ("Spur 3 „Bass“", 3, "Bass"),
            ("Piste 4 « Lead »", 4, "Lead"),
            ("トラック 5「ドラム」", 5, "ドラム"),
            ("Track 6 \"Pad\"", 6, "Pad"),
            ("Track 7 “say “hi””", 7, "say “hi”"),
            ("Track 10 “”", 10, nil),
            ("Track “Inst 1”", nil, "Inst 1"),
            ("Track 8 Bass", 8, "Bass"),
            ("Track 9", 9, nil),
            ("Drums", nil, "Drums"),
            ("", nil, nil),
            (nil, nil, nil),
        ]
        for (text, number, name) in cases {
            let p = TrackDescription.parse(text)
            XCTAssertEqual(p.number, number, "number of \(String(describing: text))")
            XCTAssertEqual(p.name, name, "name of \(String(describing: text))")
        }
    }

    // MARK: track list

    func testListTracks() throws {
        let (l, _) = try read(Self.fourNotes)
        XCTAssertEqual(LogicTracksReader(located: l)?.trackInfos(), [TrackInfo(number: 1, name: "Inst 1", isSelected: true)])
        let (l0, _) = try read(Self.empty)
        XCTAssertEqual(LogicTracksReader(located: l0)?.trackInfos(), [TrackInfo(number: 1, name: "Inst 1", isSelected: true)])

        var w = Self.fourNotes
        let headerPath = path(w) { $0.role == "AXLayoutItem" && $0.roleDescription == "group" && $0.axDescription == "Track 1 “Inst 1”" }
        mutate(&w, at: Array(headerPath.dropLast())) { g in
            var h2 = g.children[0]
            h2.axDescription = "Track 2 “Bass”"; h2.attributes?["AXSelected"] = "false"
            g.children.append(h2)
        }
        let (l2, _) = try read(w)
        XCTAssertEqual(LogicTracksReader(located: l2)?.trackInfos(), [TrackInfo(number: 1, name: "Inst 1", isSelected: true),
                                                                      TrackInfo(number: 2, name: "Bass", isSelected: false)])
    }

    func testTrackScanCaps() throws {
        let (l, _) = try read(Self.fourNotes)
        var limits = TracksScanLimits(); limits.maxRegionsPerLane = 0
        let reader = try XCTUnwrap(LogicTracksReader(located: l, limits: limits))
        let e = reader.editingContext(pianoContent: l.grid.frame)
        XCTAssertNil(e.regionName, "regions past the cap are not seen")
        XCTAssertEqual(e.trackName, "Inst 1", "falls back to the selected header")
    }

    // MARK: HostActions

    func testHostActionsDisabledDoesNothing() throws {
        let (l, _) = try read(Self.fourNotes)
        HostActions.isEnabled = false
        var pressed: [AXNode] = []
        XCTAssertFalse(HostActions.selectRegionCore(in: l, trackNumber: 1, regionName: "Inst 1", nearUnitX: nil) { r, _ in pressed.append(r); return true })
        XCTAssertTrue(pressed.isEmpty)
    }

    func testHostActionsEnabledPressesOnlyAnUnambiguousRegion() throws {
        HostActions.isEnabled = true
        defer { HostActions.isEnabled = false }
        let (l, r) = try read(Self.fourNotes)
        var pressed: [AXNode] = []
        var others: [[AXNode]] = []
        let rec: (AXNode, [AXNode]) -> Bool = { pressed.append($0); others.append($1); return true }
        XCTAssertTrue(HostActions.selectRegionCore(in: l, trackNumber: 1, regionName: "Inst 1", nearUnitX: nil, press: rec))
        XCTAssertEqual(pressed.map(\.roleDescription), ["Region"])
        XCTAssertFalse(HostActions.selectRegionCore(in: l, trackNumber: 2, regionName: nil, nearUnitX: nil, press: rec), "no such track")
        XCTAssertFalse(HostActions.selectRegionCore(in: l, trackNumber: 1, regionName: "Nope", nearUnitX: nil, press: rec))
        XCTAssertEqual(pressed.count, 1)

        // Two same-named regions: ambiguous without a position; nearUnitX picks the one containing it.
        var w = Self.fourNotes
        mutate(&w, at: lanePath) { lane in
            var second = lane.children[0]
            second.frame = CGRect(x: 727, y: 193, width: 48, height: 64)   // 2 bars later in the tracks area
            lane.children.append(second)
        }
        let (l2, _) = try read(w)
        pressed.removeAll()
        XCTAssertFalse(HostActions.selectRegionCore(in: l2, trackNumber: 1, regionName: "Inst 1", nearUnitX: nil, press: rec))
        let inFirst = r.geometry.unitX(forGlobalX: 700)!
        XCTAssertTrue(HostActions.selectRegionCore(in: l2, trackNumber: 1, regionName: "Inst 1", nearUnitX: inFirst, press: rec))
        XCTAssertEqual(pressed.first?.frame?.minX, 631)
        // The other selected region (the fixture's regions are selected) is handed over to be deselected.
        XCTAssertEqual(others.last?.compactMap { $0.frame?.minX }, [727])
    }
}
