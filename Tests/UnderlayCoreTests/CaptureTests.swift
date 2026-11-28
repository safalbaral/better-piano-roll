import CoreGraphics
import PianoRollModel
import XCTest
@testable import UnderlayCore

final class UnitMappingTests: XCTestCase {
    func testSameNoteSameFractionsUnderScrollAndZoom() throws {
        let views = [makeGeometry(), makeGeometry(ppb: 40, firstBeat: 7.25), makeGeometry(ppb: 95, firstBeat: 3),
                     makeGeometry(ppb: 12.5, firstBeat: 30, rowHeight: 18, c4Top: 140)]
        var results: [StoredNote] = []
        for g in views {
            let n = noteRect(64, beat: 8, length: 1.5, in: g)
            let stored = try XCTUnwrap(Capture.storedNotes(from: [n], geometry: g)).first!
            results.append(stored)
        }
        for r in results {
            XCTAssertEqual(r.pitch, 64)
            XCTAssertEqual(r.start, 8.0 / 64, accuracy: 1e-9)
            XCTAssertEqual(r.end, 9.5 / 64, accuracy: 1e-9)
        }
    }

    func testRedrawLandsOnSamePixelsAfterZoomChange() throws {
        let before = makeGeometry(ppb: 40, firstBeat: 2)
        let stored = try XCTUnwrap(Capture.storedNotes(from: [noteRect(62, beat: 5, length: 2, in: before)], geometry: before))[0]
        let after = makeGeometry(ppb: 73, firstBeat: 4.5, rowHeight: 14, c4Top: 300)
        let real = noteRect(62, beat: 5, length: 2, in: after).frame
        let underlayNote = try XCTUnwrap(UnderlayLayout.globalRect(pitch: stored.pitch, start: stored.start, end: stored.end, geometry: after))
        XCTAssertEqual(underlayNote.minX, real.minX, accuracy: 1e-6)
        XCTAssertEqual(underlayNote.maxX, real.maxX, accuracy: 1e-6)
        // Same row (the underlay note is inset 1 pt top and bottom).
        XCTAssertEqual(underlayNote.midY, real.midY, accuracy: 1e-6)
        XCTAssertEqual(after.pitch.pitch(atY: underlayNote.midY), 62)
    }

    func testNoContentFrameDisablesCaptureAndDrawing() {
        var g = makeGeometry()
        g.contentFrame = nil
        XCTAssertNil(Capture.storedNotes(from: [noteRect(60, beat: 1, length: 1, in: makeGeometry())], geometry: g))
        XCTAssertNil(UnderlayLayout.globalRect(pitch: 60, start: 0.1, end: 0.2, geometry: g))
        guard case .failure(let e) = Capture.observe(snapshot(g, notes: [])) else { return XCTFail() }
        XCTAssertEqual(e.skip, .noContentFrame)
    }
}

final class ObservationTests: XCTestCase {
    func testWindowShrinksByEdgeMarginAndUsesFullRowsOnly() throws {
        // Grid 100...900 at 40 pt/beat from beat 0: 0...20 beats visible of 64.
        // c4Top 255 → rows are offset by 5 pt so the top and bottom rows are half visible.
        let g = makeGeometry(c4Top: 255)
        let w = try XCTUnwrap(Capture.window(for: g, regionUnitRange: nil))
        XCTAssertEqual(w.unitRange.lowerBound, (6.0 / 40) / 64, accuracy: 1e-9)
        XCTAssertEqual(w.unitRange.upperBound, ((800.0 - 6) / 40) / 64, accuracy: 1e-9)
        let visible = try XCTUnwrap(g.visiblePitches)
        XCTAssertEqual(w.pitches.lowerBound, visible.lowerBound + 1)
        XCTAssertEqual(w.pitches.upperBound, visible.upperBound - 1)
    }

    func testWindowLimitedToOpenRegion() throws {
        let g = makeGeometry()
        let w = try XCTUnwrap(Capture.window(for: g, regionUnitRange: 0.1...0.2))
        XCTAssertEqual(w.unitRange, 0.1...0.2)
        XCTAssertNil(Capture.window(for: g, regionUnitRange: 0.5...0.6))   // region not on screen
    }

    func testObserveRequiresTrackProjectAndDrawable() {
        let g = makeGeometry()
        func skip(_ s: PianoRollSnapshot) -> CaptureSkip? {
            if case .failure(let e) = Capture.observe(s) { return e.skip }
            return nil
        }
        XCTAssertEqual(skip(snapshot(g, notes: [], track: nil)), .unknownTrack)
        XCTAssertEqual(skip(snapshot(g, notes: [], track: "  ")), .unknownTrack)
        XCTAssertEqual(skip(snapshot(g, notes: [], project: nil)), .noProject)
        XCTAssertEqual(skip(snapshot(g, notes: [], drawable: false)), .notDrawable)
        var s = snapshot(g, notes: [])
        s.editing = nil
        XCTAssertEqual(skip(s), .unknownTrack)
        XCTAssertNil(skip(snapshot(g, notes: [])))
    }
}

final class MergeTests: XCTestCase {
    let window = ObservationWindow(unitRange: 0.2...0.4, pitches: 50...70)

    func testReplacesInsideWindow() {
        let existing = [note(60, 0.25, 0.3), note(62, 0.3, 0.35)]
        let observed = [note(60, 0.25, 0.3), note(64, 0.33, 0.36)]   // 62 deleted, 64 added
        let r = Capture.merge(existing: existing, observed: observed, window: window)
        XCTAssertEqual(r.notes, [note(60, 0.25, 0.3), note(64, 0.33, 0.36)])
        XCTAssertEqual(r.removed, 2)
        XCTAssertEqual(r.inserted, 2)
    }

    func testPreservesOutsideWindowHorizontally() {
        let existing = [note(60, 0.05, 0.1), note(60, 0.5, 0.6), note(61, 0.25, 0.3)]
        let r = Capture.merge(existing: existing, observed: [], window: window)
        XCTAssertEqual(r.notes, [note(60, 0.05, 0.1), note(60, 0.5, 0.6)])
    }

    func testPitchWindowClipping() {
        // Half-visible edge rows (outside the pitch window) keep their stored notes even if not observed.
        let existing = [note(49, 0.25, 0.3), note(71, 0.25, 0.3), note(50, 0.25, 0.3)]
        let r = Capture.merge(existing: existing, observed: [], window: window)
        XCTAssertEqual(Set(r.notes), [note(49, 0.25, 0.3), note(71, 0.25, 0.3)])
    }

    func testEdgeMarginKeepsHalfVisibleNotes() {
        // A note starting just left of the (shrunk) window is not replaced, even though the bridge
        // reports nothing for it this time.
        let existing = [note(60, 0.199, 0.25)]
        XCTAssertEqual(Capture.merge(existing: existing, observed: [], window: window).notes, existing)
    }

    func testObservedEdgeNotesAddedOnlyWhenNew() {
        let existing = [note(60, 0.15, 0.25)]
        let observed = [note(60, 0.15, 0.25),      // same note, partly visible at the left edge: no duplicate
                        note(65, 0.38, 0.45),      // starts inside: replaced/added
                        note(66, 0.41, 0.5)]       // starts past the window edge, new: added
        let r = Capture.merge(existing: existing, observed: observed, window: window)
        XCTAssertEqual(r.notes, [note(60, 0.15, 0.25), note(65, 0.38, 0.45), note(66, 0.41, 0.5)])
    }

    func testNoWindowIsAddOnly() {
        let existing = [note(60, 0.25, 0.3)]
        let r = Capture.merge(existing: existing, observed: [note(60, 0.26, 0.28), note(61, 0.3, 0.4)], window: nil)
        XCTAssertEqual(r.notes, [note(60, 0.25, 0.3), note(61, 0.3, 0.4)])
        XCTAssertEqual(r.removed, 0)
    }

    func testIncrementalScrollAccumulates() throws {
        // Scroll through a long track in three views; every note ends up stored exactly once.
        let truth: [(Int, Double, Double)] = (0..<60).map { (48 + ($0 * 5) % 24, Double($0), 0.75) }
        var stored: [StoredNote] = []
        for first in [0.0, 18, 36, 50] {
            let g = makeGeometry(firstBeat: first, c4Top: 220)
            let visible = truth.map { noteRect($0.0, beat: $0.1, length: $0.2, in: g) }.filter { $0.frame.intersects(g.gridFrame) }
            let obs = try XCTUnwrap(Capture.storedNotes(from: visible, geometry: g))
            stored = Capture.merge(existing: stored, observed: obs, window: Capture.window(for: g, regionUnitRange: nil)).notes
        }
        XCTAssertEqual(stored.count, truth.count)
        for (t, s) in zip(truth.sorted { $0.1 < $1.1 }, stored) {
            XCTAssertEqual(s.pitch, t.0)
            XCTAssertEqual(s.start, t.1 / 64, accuracy: 1e-9)
        }
    }
}

final class SchedulerTests: XCTestCase {
    func testCapturesOnlyAfterSettling() {
        var s = CaptureScheduler<Int>(settleInterval: 0.3)
        XCTAssertEqual(s.update(1, now: 10), 10.3)
        XCTAssertNil(s.fire(now: 10.1))
        XCTAssertEqual(s.update(2, now: 10.2), 10.5)   // changed again: deadline moves
        XCTAssertNil(s.fire(now: 10.35))
        XCTAssertEqual(s.fire(now: 10.5), 2)
        XCTAssertNil(s.update(2, now: 11))              // already captured
        XCTAssertNil(s.fire(now: 12))
        XCTAssertNil(s.update(nil, now: 12))
        XCTAssertNil(s.update(2, now: 13))              // came back after nil: same input, already captured
        s.reset()
        XCTAssertEqual(s.update(2, now: 14), 13.3)
        XCTAssertEqual(s.fire(now: 14), 2)
    }
}
