import CoreGraphics
import PianoRollModel
import XCTest
@testable import LogicBridge

/// Tests against the real Logic Pro 12.4 dump (focused main window, empty piano roll in the editor pane).
final class LogicLocatorTests: XCTestCase {
    static let dump: AXCaptureResult = {
        let url = Bundle.module.url(forResource: "logic-12.4-main-window-empty-pianoroll", withExtension: "json",
                                    subdirectory: "Resources")!
        return try! JSONDecoder().decode(AXCaptureResult.self, from: Data(contentsOf: url))
    }()
    var window: AXNode { Self.dump.root }

    // MARK: helpers

    func path(_ root: AXNode, where p: (AXNode) -> Bool) -> [Int] {
        root.firstMatch(limits: AXQueryLimits(maxDepth: 64, maxVisited: .max, maxChildrenPerNode: .max), where: p)!.indexPath
    }

    func mutate(_ root: inout AXNode, at path: [Int], _ f: (inout AXNode) -> Void) {
        if path.isEmpty { f(&root); return }
        mutate(&root.children[path[0]], at: Array(path.dropFirst()), f)
    }

    func mapAll(_ n: inout AXNode, _ f: (inout AXNode) -> Void) {
        f(&n)
        for i in n.children.indices { mapAll(&n.children[i], f) }
    }

    var keyboardPath: [Int] { path(window) { $0.role == "AXScrollArea" && $0.childCount == 129 } }
    var editorContainerPath: [Int] { Array(keyboardPath.dropLast()) }

    func locateAndRead(_ w: AXNode, file: StaticString = #filePath, line: UInt = #line) throws -> (LocatedPianoRoll<AXNode>, PianoRollReading) {
        let loc = LogicPianoRollLocator(clock: { 0 })
        let l = try XCTUnwrap(loc.locate(in: w), file: file, line: line)
        return (l, try loc.read(l))
    }

    // MARK: real fixture

    func testLocatesRealPianoRoll() throws {
        let (l, _) = try locateAndRead(window)
        XCTAssertEqual(l.grid.role, "AXLayoutArea")
        XCTAssertEqual(l.grid.frame, CGRect(x: 513, y: -220, width: 40978, height: 2048))
        XCTAssertEqual(l.viewport?.frame, CGRect(x: 513, y: 702, width: 1167, height: 348))
        XCTAssertEqual(l.keyboard?.frame, CGRect(x: 475, y: 702, width: 38, height: 348))
        XCTAssertEqual(l.metrics["keyCount"], 128)
        XCTAssertEqual(l.metrics["blackKeysAgreeing"], 53, "every black key sits exactly on its computed row")
        XCTAssertEqual(l.scrollBars.compactMap(\.frame), [CGRect(x: 512, y: 1033, width: 1161, height: 18),
                                                          CGRect(x: 1663, y: 701, width: 18, height: 342)])
        XCTAssertEqual(l.scaleQuantize?.rootControl?.value, "Off")
        XCTAssertEqual(l.scaleQuantize?.scaleControl?.value, "Major (Ionian)")
        XCTAssertEqual(l.anchors["ruler"]?.frame, CGRect(x: 513, y: 658, width: 40978, height: 44))
        XCTAssertTrue(l.notes.isEmpty)
        XCTAssertTrue(l.elementsToWatch.contains { $0.role == "AXScrollBar" })
    }

    func testReadsGeometryAndScale() throws {
        let (_, r) = try locateAndRead(window)
        let g = r.geometry
        // Viewport (513,702 1167x348) minus h-bar strip (top at y=1033) and v-bar strip (left at x=1663).
        XCTAssertEqual(g.gridFrame, CGRect(x: 513, y: 702, width: 1150, height: 331))
        XCTAssertEqual(g.pitch.rowHeight, 16)                 // 2048 / 128
        XCTAssertEqual(g.pitch.referencePitch, 127)
        XCTAssertEqual(g.pitch.rowTopY(forPitch: 127), -220)
        XCTAssertEqual(g.pitch.rowTopY(forPitch: 121), -124)  // "C♯8" key frame
        XCTAssertEqual(g.pitch.rowTopY(forPitch: 73), 644)    // "C♯4" key frame
        XCTAssertEqual(g.rowRect(forPitch: 60), CGRect(x: 513, y: 852, width: 1150, height: 16))
        XCTAssertEqual(g.visiblePitches, 49...70)
        XCTAssertEqual(g.keyboardFrame, CGRect(x: 475, y: 702, width: 38, height: 331))
        XCTAssertEqual(g.overlayFrame, CGRect(x: 475, y: 702, width: 1188, height: 331))
        XCTAssertNil(g.time)
        XCTAssertTrue(r.isVisible)
        XCTAssertTrue(r.notes.isEmpty)
        XCTAssertEqual(r.scale, LogicScaleSetting(isOn: false, rootPitchClass: nil, displayedScaleName: "Major (Ionian)"))
    }

    func testMixerIsNeverTheMatch() throws {
        // Remove the piano roll viewport: the dump still contains the Mixer AXLayoutArea and the Tracks areas.
        var w = window
        let vp = path(w) { $0.role == "AXScrollArea" && $0.children.contains { $0.role == "AXLayoutArea" && $0.frame?.height == 2048 } }
        mutate(&w, at: Array(vp.dropLast())) { $0.children.remove(at: vp.last!) }
        XCTAssertNotNil(w.firstDescendant(limits: AXQueryLimits(maxDepth: 64), where: { $0.axDescription == "Mixer" }))
        XCTAssertNil(LogicPianoRollLocator().locate(in: w))

        // Even if the mixer were inside a scroll area, it has no keyboard beside it.
        let mixerParent = Array(path(w) { $0.axDescription == "Mixer" }.dropLast())
        mutate(&w, at: mixerParent) { $0.role = "AXScrollArea" }
        XCTAssertNil(LogicPianoRollLocator().locate(in: w))
    }

    func testInspectorHiddenStillLocatesWithoutScale() throws {
        var w = window
        mutate(&w, at: editorContainerPath) { c in c.children.removeAll { $0.role == "AXUnknown" } }
        let (l, r) = try locateAndRead(w)
        XCTAssertNil(l.scaleQuantize)
        XCTAssertNil(r.scale)
        XCTAssertEqual(r.geometry.gridFrame, CGRect(x: 513, y: 702, width: 1150, height: 331))
    }

    func testScaleOnWithFlatRoot() throws {
        var w = window
        let p = path(w) { $0.role == "AXPopUpButton" && $0.value == "Off" && $0.frame?.minX == 256 }
        mutate(&w, at: p) { $0.value = "D♭" }
        let (_, r) = try locateAndRead(w)
        XCTAssertEqual(r.scale, LogicScaleSetting(isOn: true, rootPitchClass: 1, displayedScaleName: "Major (Ionian)"))
    }

    func testLocaleIndependent() throws {
        var w = window
        mapAll(&w) { n in
            if n.axDescription != nil { n.axDescription = "Bereich" }
            if n.title != nil { n.title = "Taste" }
            if n.roleDescription != nil { n.roleDescription = "Gruppe" }
            if n.role == "AXStaticText" { n.value = "Skalenquantisierung" }
        }
        let (l, r) = try locateAndRead(w)
        XCTAssertEqual(r.geometry.gridFrame, CGRect(x: 513, y: 702, width: 1150, height: 331))
        XCTAssertEqual(r.scale?.displayedScaleName, "Major (Ionian)")
        XCTAssertEqual(l.metrics["keyCount"], 128)
    }

    func testRoundTrippedFixtureStillLocates() throws {
        let data = try JSONEncoder().encode(window)
        XCTAssertNotNil(LogicPianoRollLocator().locate(in: try JSONDecoder().decode(AXNode.self, from: data)))
    }

    // MARK: keyboard validation

    func keyFrames(_ w: AXNode) -> [CGRect] { w[path: keyboardPath]!.children.filter { $0.role == "AXButton" }.compactMap(\.frame) }

    func testKeyboardValidation() {
        let keys = keyFrames(window)
        let layout = CGRect(x: 513, y: -220, width: 40978, height: 2048)
        let m = LogicPianoRollLocator.analyzeKeyboard(keyFrames: keys, layoutFrame: layout)
        XCTAssertEqual(m?.keyCount, 128)
        XCTAssertEqual(m?.blackKeysChecked, 53)
        // Misaligned content (vertical mapping would be wrong) → reject rather than draw wrong rows.
        XCTAssertNil(LogicPianoRollLocator.analyzeKeyboard(keyFrames: keys, layoutFrame: layout.offsetBy(dx: 0, dy: 5)))
        XCTAssertNil(LogicPianoRollLocator.analyzeKeyboard(keyFrames: keys, layoutFrame: CGRect(x: 513, y: -220, width: 40978, height: 2000)))
        // A missing key changes the black/white census → reject.
        XCTAssertNil(LogicPianoRollLocator.analyzeKeyboard(keyFrames: Array(keys.dropLast()), layoutFrame: layout))
        // Horizontally scattered buttons are not a keyboard.
        var scattered = keys; scattered[3].origin.x += 100
        XCTAssertNil(LogicPianoRollLocator.analyzeKeyboard(keyFrames: scattered, layoutFrame: layout))
    }

    func testKeyboardWithTooFewKeysIsRejectedInLocate() {
        var w = window
        mutate(&w, at: keyboardPath) { $0.children = Array($0.children.suffix(40)) }
        XCTAssertNil(LogicPianoRollLocator().locate(in: w))
    }

    // MARK: pure geometry

    func testGridFrameFromScrollBars() {
        let vp = CGRect(x: 0, y: 0, width: 100, height: 100)
        let content = CGRect(x: 0, y: -500, width: 1000, height: 2000)
        XCTAssertEqual(LogicPianoRollLocator.gridFrame(viewport: vp, scrollBars: [], layout: content), vp)
        XCTAssertEqual(LogicPianoRollLocator.gridFrame(viewport: vp, scrollBars: [CGRect(x: 0, y: 90, width: 100, height: 10),
                                                                                  CGRect(x: 90, y: 0, width: 10, height: 90)], layout: content),
                       CGRect(x: 0, y: 0, width: 90, height: 90))
        XCTAssertEqual(LogicPianoRollLocator.gridFrame(viewport: vp, scrollBars: [CGRect(x: 0, y: 0, width: 10, height: 100)], layout: content),
                       CGRect(x: 10, y: 0, width: 90, height: 100), "left-side vertical bar")
        XCTAssertEqual(LogicPianoRollLocator.gridFrame(viewport: vp, scrollBars: [CGRect(x: 0, y: 90, width: 0, height: 0)], layout: content), vp,
                       "zero-size (hidden) bars ignored")
        XCTAssertEqual(LogicPianoRollLocator.gridFrame(viewport: vp, scrollBars: [], layout: CGRect(x: 50, y: 0, width: 20, height: 100)),
                       CGRect(x: 50, y: 0, width: 20, height: 100), "content narrower than viewport")
    }

    func testReproject() {
        let old = CGRect(x: 0, y: -200, width: 1000, height: 2048)
        let f = CGRect(x: 100, y: 852, width: 40, height: 16)
        XCTAssertEqual(LogicPianoRollLocator.reproject(f, from: old, to: old.offsetBy(dx: -30, dy: 32)), f.offsetBy(dx: -30, dy: 32))
        let zoomed = CGRect(x: 0, y: -200, width: 2000, height: 4096)
        XCTAssertEqual(LogicPianoRollLocator.reproject(f, from: old, to: zoomed), CGRect(x: 200, y: 1904, width: 80, height: 32))
    }

    // MARK: notes

    /// Adds synthetic note elements to the layout area (real note shape unknown until the next dump).
    func windowWithNotes(_ frames: [CGRect]) -> AXNode {
        var w = window
        let p = path(w) { $0.role == "AXLayoutArea" && $0.frame?.height == 2048 }
        mutate(&w, at: p) { la in
            la.children = frames.map { AXNode(role: "AXLayoutItem", frame: $0) }
            la.childCount = frames.count
        }
        return w
    }

    func testNotesAreReadAndReprojectedBetweenRefreshes() throws {
        let w = windowWithNotes([CGRect(x: 600, y: 852, width: 40, height: 16),      // pitch 60, visible
                                 CGRect(x: 650, y: 820, width: 40, height: 16),      // pitch 62, visible
                                 CGRect(x: 600, y: -100, width: 40, height: 16),     // off-screen above
                                 CGRect(x: 700, y: 900, width: 0, height: 0)])       // empty frame: ignored
        var now: TimeInterval = 0
        let loc = LogicPianoRollLocator(clock: { now })
        var l = try XCTUnwrap(loc.locate(in: w))
        let r1 = try loc.read(l)
        XCTAssertEqual(r1.notes.map(\.pitch), [60, 62])
        XCTAssertEqual(r1.notes.first?.frame, CGRect(x: 600, y: 852, width: 40, height: 16))

        // Scroll down by two rows: within the refresh interval the cached notes move with the content.
        l.grid.frame = l.grid.frame!.offsetBy(dx: -10, dy: -32)
        now = 0.1
        let r2 = try loc.read(l)
        XCTAssertEqual(r2.notes.map(\.pitch), [60, 62], "pitches unchanged by scrolling")
        XCTAssertEqual(r2.notes.first?.frame, CGRect(x: 590, y: 820, width: 40, height: 16))
    }

    func testNoteCountIsCapped() throws {
        let frames = (0..<700).map { CGRect(x: 520 + CGFloat($0), y: 852, width: 1, height: 16) }
        var cfg = LogicPianoRollLocator.Configuration()
        cfg.maxNotes = 600
        let loc = LogicPianoRollLocator(configuration: cfg, clock: { 0 })
        let l = try XCTUnwrap(loc.locate(in: windowWithNotes(frames)))
        XCTAssertEqual(try loc.read(l).notes.count, 600)
    }

    // MARK: visibility / staleness

    func testCollapsedEditorIsNotVisible() throws {
        let loc = LogicPianoRollLocator(clock: { 0 })
        var l = try XCTUnwrap(loc.locate(in: window))
        l.viewport!.frame = CGRect(x: 513, y: 702, width: 1167, height: 4)
        XCTAssertFalse(try loc.read(l).isVisible)
        l.grid.frame = nil
        XCTAssertThrowsError(try loc.read(l)) { XCTAssertEqual($0 as? PianoRollReadError, .stale) }
    }

    // MARK: wiring

    func testTrackerEndToEndWithRealFixture() {
        let backend = FakeBackend()
        backend.hosts = [logicHost]
        let scheduler = ManualScheduler()
        let tracker = PianoRollTracker(backend: backend, locator: LogicPianoRollLocator(), scheduler: scheduler)
        tracker.start()
        XCTAssertEqual(tracker.status, .pianoRollNotFound)
        backend.current?.windows = [window]
        tracker.invalidateCache()            // throttled by minRelocateInterval (0.25 s)
        scheduler.advance(by: 0.25)
        XCTAssertEqual(tracker.status, .tracking)
        XCTAssertEqual(tracker.snapshot?.geometry.gridFrame, CGRect(x: 513, y: 702, width: 1150, height: 331))
        XCTAssertEqual(tracker.snapshot?.projectIdentifier, "Untitled - Tracks")
        XCTAssertTrue(backend.current!.watched.contains { $0.role == "AXScrollBar" })
    }

    func testProviderDefaultsToLogicLocator() {
        XCTAssertTrue(LogicPianoRollProvider().locator is LogicPianoRollLocator)
    }
}

final class FastPollTests: XCTestCase {
    func testPollIntervalFollowsPointerAndRecentChange() {
        let backend = FakeBackend(); backend.hosts = [logicHost]
        let locator = FakeLocator(); locator.finds = true
        let scheduler = ManualScheduler()
        var pointer: CGPoint? = CGPoint(x: 100, y: 500)       // inside grid (60,420 940x380)
        let tracker = PianoRollTracker(backend: backend, locator: locator, scheduler: scheduler, pointerLocation: { pointer })
        tracker.start()
        XCTAssertEqual(tracker.currentPollInterval, 1.0 / 30, accuracy: 1e-9, "just changed + pointer inside → fast")

        scheduler.advance(by: 1.5)
        XCTAssertEqual(tracker.currentPollInterval, 0.25, "inside but quiet → hover rate")
        let reads = locator.readCalls
        scheduler.advance(by: 1.0)
        XCTAssertEqual(locator.readCalls, reads + 4)

        locator.readResult = .success(FakeLocator.reading(rowTop: 480))   // e.g. a zoom with no notification
        scheduler.advance(by: 0.25)
        XCTAssertEqual(tracker.currentPollInterval, 1.0 / 30, accuracy: 1e-9)
        let r2 = locator.readCalls
        scheduler.advance(by: 0.5)
        XCTAssertGreaterThanOrEqual(locator.readCalls - r2, 14, "~30 Hz while changing")

        pointer = CGPoint(x: 5, y: 5)
        XCTAssertEqual(tracker.currentPollInterval, 1.0, "pointer outside → idle fallback")
        pointer = CGPoint(x: 100, y: 500)
        var bg = logicHost; bg.isActive = false
        backend.setHosts([bg])
        XCTAssertEqual(tracker.currentPollInterval, 3.0, "host in background → slow")
    }
}

/// Runs the locator on any axdump file: `LOGICBRIDGE_DUMP=/path/dump.json swift test --filter ExternalDumpTests`.
final class ExternalDumpTests: XCTestCase {
    func testLocatorOnExternalDump() throws {
        guard let p = ProcessInfo.processInfo.environment["LOGICBRIDGE_DUMP"] else { throw XCTSkip("LOGICBRIDGE_DUMP not set") }
        let dump = try JSONDecoder().decode(AXCaptureResult.self, from: Data(contentsOf: URL(fileURLWithPath: p)))
        let loc = LogicPianoRollLocator(clock: { 0 })
        let l = try XCTUnwrap(loc.locate(in: dump.root), "no piano roll found in \(p)")
        let r = try loc.read(l)
        print("EXTERNAL DUMP: grid=\(r.geometry.gridFrame) rowHeight=\(r.geometry.pitch.rowHeight) top127=\(r.geometry.pitch.rowTopY(forPitch: 127)) visible=\(String(describing: r.geometry.visiblePitches)) notes=\(r.notes.count) scale=\(String(describing: r.scale)) keys=\(l.metrics)")
        for n in r.notes { print("EXTERNAL NOTE: pitch=\(n.pitch) frame=\(n.frame)") }
        print("EXTERNAL EDITING: \(String(describing: r.editing)) content=\(String(describing: r.geometry.contentFrame))")
        if let t = LogicTracksReader(located: l) { print("EXTERNAL TRACKS: \(t.trackInfos())") }
    }
}
