import CoreGraphics
import PianoRollModel
import XCTest
@testable import UnderlayCore

final class IndexTests: XCTestCase {
    func testVisibleRangeQueryMatchesFullScan() {
        var notes: [StoredNote] = []
        for i in 0..<2000 {
            let s = Double(i) / 2000
            notes.append(note(40 + i % 30, s, s + (i % 7 == 0 ? 0.01 : 0.0004)))
        }
        let index = UnderlayIndex(record: makeRecord("A", 1, notes.shuffled()))
        let range = 0.3...0.32, pitches = 45...60
        let got = index.notes(in: range, pitches: pitches).map { note($0.pitch, $0.start, $0.end) }
        let expected = notes.filter { $0.end >= range.lowerBound && $0.start <= range.upperBound && pitches.contains($0.pitch) }
        XCTAssertEqual(Set(got), Set(expected))
        XCTAssertEqual(got.count, expected.count)
    }

    func testQueryVisitsOnlyNearbyNotes() {
        // 20k notes: a narrow visible range must not scan the whole track.
        let notes = (0..<20_000).map { i -> StoredNote in let s = Double(i) / 20_000; return note(60, s, s + 0.0001) }
        let index = UnderlayIndex(record: makeRecord("A", 1, notes))
        XCTAssertLessThan(index.visitedCount(in: 0.5...0.51), 300)
        XCTAssertEqual(index.notes(in: 0.5...0.51, pitches: 0...127).count,
                       notes.filter { $0.end >= 0.5 && $0.start <= 0.51 }.count)
    }

    func testLongNoteStartingBeforeRangeIsFound() {
        let index = UnderlayIndex(record: makeRecord("A", 1, [note(50, 0.0, 0.9), note(51, 0.5, 0.51)]))
        XCTAssertEqual(index.notes(in: 0.6...0.7, pitches: 0...127).map(\.pitch), [50])
    }

    func testRegionNamesCarried() {
        var r = makeRecord("A", 1, [note(50, 0.1, 0.2)])
        r.regions.append(RegionBucket(id: "x", name: "Verse", unitRange: nil, notes: [note(52, 0.3, 0.4)], lastSeen: Date()))
        let index = UnderlayIndex(record: r)
        let n = index.notes(in: 0.35...0.36, pitches: 0...127)
        XCTAssertEqual(n.count, 1)
        XCTAssertEqual(index.regionNames[n[0].region], "Verse")
    }
}

final class LayoutTests: XCTestCase {
    let g = makeGeometry()   // grid x 100...900, beats 0...20 visible, 64 beats total

    func input(tracks: [(String, [StoredNote])], real: [NoteRect] = [], style: UnderlayStyle = .filled,
               origin: CGPoint = CGPoint(x: 60, y: 50)) -> UnderlayLayoutInput {
        let inputs = tracks.enumerated().map { i, t in
            UnderlayTrackInput(id: "\(i)|\(t.0)", name: t.0, color: UnderlayPalette.colors[i],
                            index: UnderlayIndex(record: makeRecord(t.0, i, t.1)))
        }
        return UnderlayLayoutInput(geometry: g, realNotes: real, viewOrigin: origin, backingScale: 2, tracks: inputs,
                                appearance: UnderlayAppearance(style: style, strength: 0.6))
    }

    func u(_ beat: Double) -> Double { beat / 64 }

    func testUnderlayNotesOnRightRowsAndOnlyVisibleOnes() {
        let plan = UnderlayLayout.plan(input(tracks: [("Bass", [note(48, u(1), u(2)), note(48, u(40), u(41)), note(10, u(1), u(2))])]))
        XCTAssertEqual(plan.underlayNoteCount, 1)   // beat 40 and pitch 10 are off screen
        let r = plan.items[0].rect
        // Local = global - origin(60, 50).
        XCTAssertEqual(r.minX, 100 + 40 - 60, accuracy: 0.5)
        XCTAssertEqual(r.maxX, 100 + 80 - 60, accuracy: 0.5)
        let rowTop = g.pitch.rowTopY(forPitch: 48) - 50
        XCTAssertGreaterThanOrEqual(r.minY, rowTop)
        XCTAssertLessThanOrEqual(r.maxY, rowTop + g.pitch.rowHeight)
        XCTAssertEqual(plan.clip, CGRect(x: 40, y: 0, width: 800, height: 400))
    }

    func testCutOutsAroundRealNotes() {
        let real = noteRect(60, beat: 4, length: 1, in: g)
        let plan = UnderlayLayout.plan(input(tracks: [("Chords", [note(60, u(3), u(7))])], real: [real]))
        XCTAssertEqual(plan.holes.count, 1)
        let hole = plan.holes[0]
        let realLocal = real.frame.offsetBy(dx: -60, dy: -50)
        XCTAssertTrue(hole.contains(realLocal.insetBy(dx: -0.99, dy: -0.99)))   // margin kept clear
        let midY = realLocal.midY
        XCTAssertTrue(plan.paints(CGPoint(x: realLocal.minX - 10, y: midY)))    // underlay note before the real note
        XCTAssertFalse(plan.paints(CGPoint(x: realLocal.midX, y: midY)))        // under the real note: cut out
        XCTAssertFalse(plan.paints(CGPoint(x: realLocal.minX - 0.5, y: midY)))  // inside the margin
        XCTAssertTrue(plan.paints(CGPoint(x: realLocal.maxX + 10, y: midY)))    // underlay note after it
    }

    func testRealNotesOffGridAreNotHoles() {
        let real = noteRect(60, beat: 30, length: 1, in: g)
        let plan = UnderlayLayout.plan(input(tracks: [("Chords", [note(60, u(3), u(7))])], real: [real]))
        XCTAssertTrue(plan.holes.isEmpty)
    }

    func testHitTestingTopmostTrackWithRegionName() throws {
        let plan = UnderlayLayout.plan(input(tracks: [("Bass", [note(55, u(2), u(6))]), ("Pad", [note(55, u(4), u(8))])]))
        let y = g.pitch.rowTopY(forPitch: 55) + 5 - 50
        let early = try XCTUnwrap(plan.hit(at: CGPoint(x: 100 + 2.5 * 40 - 60, y: y)))
        XCTAssertEqual(early.trackName, "Bass")
        XCTAssertEqual(early.label, "Bass — Bass region")
        XCTAssertEqual(early.unitStart, u(2), accuracy: 1e-12)
        let overlap = try XCTUnwrap(plan.hit(at: CGPoint(x: 100 + 5 * 40 - 60, y: y)))
        XCTAssertEqual(overlap.trackName, "Pad")    // drawn last = on top
        XCTAssertNil(plan.hit(at: CGPoint(x: 100 + 10 * 40 - 60, y: y)))
        XCTAssertNil(plan.hit(at: CGPoint(x: 10, y: y)))   // over the keyboard, outside the grid
    }

    func testHitIgnoresRealNotes() {
        let real = noteRect(55, beat: 3, length: 1, in: g)
        let plan = UnderlayLayout.plan(input(tracks: [("Bass", [note(55, u(2), u(6))])], real: [real]))
        let c = real.frame.offsetBy(dx: -60, dy: -50)
        XCTAssertNil(plan.hit(at: CGPoint(x: c.midX, y: c.midY)))
    }

    func testStylesAreWeakerThanRealNotesAndDistinct() {
        for style in UnderlayStyle.allCases {
            let a = UnderlayAppearance(style: style, strength: 1)
            let c = RGBAColor(hex: 0xFF0000)
            XCTAssertLessThan(a.fill(for: c)?.alpha ?? 0, 0.7, "\(style)")
            XCTAssertLessThan(a.stroke(for: c)?.alpha ?? 0, 1, "\(style)")
        }
        let filled = UnderlayAppearance(style: .filled, strength: 0.6), framed = UnderlayAppearance(style: .framed, strength: 0.6),
            outline = UnderlayAppearance(style: .outline, strength: 0.6)
        let c = RGBAColor(hex: 0x00FF00)
        XCTAssertNil(filled.stroke(for: c))
        XCTAssertNotNil(framed.stroke(for: c))
        XCTAssertLessThan(framed.fill(for: c)!.alpha, filled.fill(for: c)!.alpha / 3)
        XCTAssertNil(outline.fill(for: c))
    }

    func testNoContentFrameNoUnderlay() {
        var i = input(tracks: [("Bass", [note(48, u(1), u(2))])])
        i.geometry.contentFrame = nil
        XCTAssertTrue(UnderlayLayout.plan(i).isEmpty)
    }

    func testShortNotesKeepMinimumWidthAndPlanIsEquatable() {
        let i = input(tracks: [("Bass", [note(48, u(1), u(1))])])
        let a = UnderlayLayout.plan(i), b = UnderlayLayout.plan(i)
        XCTAssertGreaterThanOrEqual(a.items[0].rect.width, UnderlayLayout.minimumWidth)
        XCTAssertEqual(a, b)
    }

    func testDrawsIntoBitmapWithCutOut() throws {
        // End-to-end pixel check: underlay colour appears beside the real note and not under it.
        let real = noteRect(60, beat: 4, length: 1, in: g)
        let plan = UnderlayLayout.plan(UnderlayLayoutInput(
            geometry: g, realNotes: [real], viewOrigin: CGPoint(x: 100, y: 50), backingScale: 1,
            tracks: [UnderlayTrackInput(id: "1|B", name: "B", color: RGBAColor(hex: 0xFF0000),
                                     index: UnderlayIndex(record: makeRecord("B", 1, [note(60, 3.0 / 64, 7.0 / 64)])))],
            appearance: UnderlayAppearance(style: .filled, strength: 1)))
        let w = 800, h = 400
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // Flip to top-left like the overlay view.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        plan.draw(in: ctx)
        let data = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        func alpha(_ x: Int, _ y: Int) -> UInt8 { data[(y * w + x) * 4 + 3] }   // memory rows are top-down
        let r = real.frame.offsetBy(dx: -100, dy: -50)
        let y = Int(r.midY)
        XCTAssertGreaterThan(alpha(Int(r.minX) - 15, y), 100)
        XCTAssertEqual(alpha(Int(r.midX), y), 0)
        XCTAssertGreaterThan(alpha(Int(r.maxX) + 15, y), 100)
        XCTAssertLessThan(alpha(Int(r.maxX) + 15, y), 200)   // translucent
    }
}

final class PreviewSceneTests: XCTestCase {
    func testSnapshotAndSeedAgree() throws {
        let snap = PreviewScene.snapshot(frame: CGRect(x: 0, y: 0, width: 900, height: 500), keyboardWidth: 40,
                                         rowHeight: 12, centerPitch: 62, pointsPerBeat: 50, firstBeat: 3, editing: "Bass",
                                         windowID: nil)
        let stored = try XCTUnwrap(Capture.storedNotes(from: snap.notes, geometry: snap.geometry))
        let seed = PreviewScene.seededCache(excluding: "Lead")
        let bass = Set(try XCTUnwrap(seed.tracks["2|Bass"]).regions.flatMap(\.notes))
        XCTAssertFalse(stored.isEmpty)
        for s in stored {
            XCTAssertTrue(bass.contains { $0.pitch == s.pitch && abs($0.start - s.start) < 1e-9 && abs($0.end - s.end) < 1e-9 })
        }
        XCTAssertNil(seed.tracks["1|Lead"])
        XCTAssertEqual(Diagnostics.status(provider: .tracking, accessibilityGranted: true, snapshot: snap) { _ in 3 },
                       .learning(cachedTracks: 3, editing: "Bass"))
    }

    func testStatusLines() {
        let snap = PreviewScene.snapshot(frame: CGRect(x: 0, y: 0, width: 900, height: 500), keyboardWidth: 40,
                                         rowHeight: 12, centerPitch: 62, pointsPerBeat: 50, firstBeat: 3,
                                         windowID: nil, includeEditing: false)
        XCTAssertEqual(Diagnostics.status(provider: .tracking, accessibilityGranted: false, snapshot: snap) { _ in 0 }, .accessibilityMissing)
        XCTAssertEqual(Diagnostics.status(provider: .hostNotRunning, accessibilityGranted: true, snapshot: nil) { _ in 0 }, .hostNotRunning)
        XCTAssertEqual(Diagnostics.status(provider: .pianoRollNotFound, accessibilityGranted: true, snapshot: nil) { _ in 0 }, .pianoRollNotOpen)
        XCTAssertEqual(Diagnostics.status(provider: .tracking, accessibilityGranted: true, snapshot: snap) { _ in 2 }, .trackUnknown(cachedTracks: 2))
        var noContent = snap
        noContent.geometry.contentFrame = nil
        XCTAssertEqual(Diagnostics.status(provider: .tracking, accessibilityGranted: true, snapshot: noContent) { _ in 0 }, .positionUnknown)
        XCTAssertTrue(UnderlayStatus.trackUnknown(cachedTracks: 1).message.contains("which track"))
        XCTAssertEqual(UnderlayStatus.learning(cachedTracks: 3, editing: "Lead").message, "Learning: 3 tracks cached · editing “Lead”")
    }
}

final class PerformanceTests: XCTestCase {
    /// Three 20k-note tracks over a 64-beat project, typical zoom (20 beats visible), 150 real notes.
    func testPlanCostWithLargeTracks() {
        let g = makeGeometry()
        let tracks = (0..<3).map { t -> UnderlayTrackInput in
            let notes = (0..<20_000).map { i -> StoredNote in
                let s = Double(i) / 20_000
                return note(40 + (i * 7 + t * 5) % 40, s, s + 0.0006)
            }
            return UnderlayTrackInput(id: "\(t)|T", name: "T", color: UnderlayPalette.colors[t],
                                   index: UnderlayIndex(record: makeRecord("T", t, notes)))
        }
        let real = (0..<150).map { noteRect(50 + $0 % 20, beat: Double($0) * 0.13, length: 0.25, in: g) }
        let input = UnderlayLayoutInput(geometry: g, realNotes: real, viewOrigin: CGPoint(x: 60, y: 50), backingScale: 2,
                                     tracks: tracks, appearance: UnderlayAppearance(style: .framed, strength: 0.6))
        let start = ProcessInfo.processInfo.systemUptime
        var count = 0
        for _ in 0..<20 { count = UnderlayLayout.plan(input).underlayNoteCount }
        let perFrame = (ProcessInfo.processInfo.systemUptime - start) / 20
        print(String(format: "[perf] plan: %.3f ms for %d underlay notes", perFrame * 1000, count))
        XCTAssertGreaterThan(count, 0)
        XCTAssertLessThan(perFrame, 0.05)   // generous for unoptimised debug builds on CI
    }
}

extension PerformanceTests {
    /// Typical: three 20k-note tracks over a long (1000-beat) project, 20 beats visible → a few hundred underlay notes.
    func testPlanCostTypical() {
        let g = makeGeometry(beats: 1000)
        let tracks = (0..<3).map { t -> UnderlayTrackInput in
            let notes = (0..<20_000).map { i -> StoredNote in
                let s = Double(i) / 20_000
                return note(40 + (i * 7 + t * 5) % 40, s, s + 0.0004)
            }
            return UnderlayTrackInput(id: "\(t)|T", name: "T", color: UnderlayPalette.colors[t],
                                   index: UnderlayIndex(record: makeRecord("T", t, notes)))
        }
        let real = (0..<60).map { noteRect(50 + $0 % 20, beat: Double($0) * 0.3, length: 0.25, in: g) }
        let input = UnderlayLayoutInput(geometry: g, realNotes: real, viewOrigin: CGPoint(x: 60, y: 50), backingScale: 2,
                                     tracks: tracks, appearance: UnderlayAppearance(style: .filled, strength: 0.6))
        let start = ProcessInfo.processInfo.systemUptime
        var count = 0
        for _ in 0..<200 { count = UnderlayLayout.plan(input).underlayNoteCount }
        let perFrame = (ProcessInfo.processInfo.systemUptime - start) / 200
        print(String(format: "[perf] typical plan: %.3f ms for %d underlay notes", perFrame * 1000, count))
        XCTAssertLessThan(perFrame, 0.002)
    }
}
