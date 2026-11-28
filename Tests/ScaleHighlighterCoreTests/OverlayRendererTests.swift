import CoreGraphics
import PianoRollModel
import ScaleKit
import XCTest
@testable import ScaleHighlighterCore

final class OverlayRendererTests: XCTestCase {
    private let blue = RGBAColor(hex: 0x0000FF, alpha: 0.2)
    private let gold = RGBAColor(hex: 0xFFAA00, alpha: 0.3)
    private let violet = RGBAColor(hex: 0x8800FF, alpha: 0.15)
    private let dim = RGBAColor(red: 0, green: 0, blue: 0, alpha: 0.4)
    private let major = ScaleCatalog.scale(id: "major")!

    private func style(_ mode: HighlightMode, root: Bool = true, black: Bool = false, keyboard: Bool = false) -> HighlightStyle {
        HighlightStyle(mode: mode, inScale: blue, root: root ? gold : nil, blackKey: black ? violet : nil, dim: dim, markKeyboard: keyboard)
    }

    // MARK: Row → colour

    func testTintDecisions() {
        XCTAssertEqual(OverlayRenderer.rowFill(kind: .root, isBlack: false, style: style(.tint)), gold)
        XCTAssertEqual(OverlayRenderer.rowFill(kind: .root, isBlack: false, style: style(.tint, root: false)), blue)
        XCTAssertEqual(OverlayRenderer.rowFill(kind: .root, isBlack: true, style: style(.tint, root: false, black: true)), violet)
        XCTAssertEqual(OverlayRenderer.rowFill(kind: .inScale, isBlack: false, style: style(.tint, black: true)), blue)
        XCTAssertEqual(OverlayRenderer.rowFill(kind: .inScale, isBlack: true, style: style(.tint, black: true)), violet)
        XCTAssertEqual(OverlayRenderer.rowFill(kind: .inScale, isBlack: true, style: style(.tint)), blue)
        XCTAssertNil(OverlayRenderer.rowFill(kind: .outOfScale, isBlack: false, style: style(.tint)))
    }

    func testDimDecisions() {
        XCTAssertEqual(OverlayRenderer.rowFill(kind: .outOfScale, isBlack: true, style: style(.dim)), dim)
        XCTAssertNil(OverlayRenderer.rowFill(kind: .inScale, isBlack: false, style: style(.dim)))
        XCTAssertEqual(OverlayRenderer.rowFill(kind: .root, isBlack: false, style: style(.dim)), gold)
        XCTAssertNil(OverlayRenderer.rowFill(kind: .root, isBlack: false, style: style(.dim, root: false)))
    }

    func testRootOnlyDecisions() {
        XCTAssertEqual(OverlayRenderer.rowFill(kind: .root, isBlack: false, style: style(.rootOnly)), gold)
        XCTAssertEqual(OverlayRenderer.rowFill(kind: .root, isBlack: false, style: style(.rootOnly, root: false)), blue)
        XCTAssertNil(OverlayRenderer.rowFill(kind: .inScale, isBlack: false, style: style(.rootOnly)))
        XCTAssertNil(OverlayRenderer.rowFill(kind: .outOfScale, isBlack: false, style: style(.rootOnly)))
    }

    func testKeyboardMarkerDecisions() {
        XCTAssertEqual(OverlayRenderer.keyboardMarker(kind: .root, isBlack: false, style: style(.tint))?.red, gold.red)
        XCTAssertEqual(OverlayRenderer.keyboardMarker(kind: .root, isBlack: false, style: style(.tint))?.alpha, 0.9)
        XCTAssertEqual(OverlayRenderer.keyboardMarker(kind: .inScale, isBlack: false, style: style(.dim))?.blue, 1)
        XCTAssertNil(OverlayRenderer.keyboardMarker(kind: .inScale, isBlack: false, style: style(.rootOnly)))
        XCTAssertNil(OverlayRenderer.keyboardMarker(kind: .outOfScale, isBlack: false, style: style(.tint)))
    }

    func testStyleFromSettings() {
        var s = HighlighterSettings()
        s.useRootColor = false
        s.useBlackKeyColor = true
        s.inScaleOpacity = 0.3
        s.dimStrength = 0.5
        let st = HighlightStyle(settings: s)
        XCTAssertNil(st.root)
        XCTAssertEqual(st.blackKey?.alpha, s.blackKeyOpacity)
        XCTAssertEqual(st.inScale.alpha, 0.3)
        XCTAssertEqual(st.dim, RGBAColor(red: 0, green: 0, blue: 0, alpha: 0.5))
    }

    // MARK: Pixel alignment

    func testSnap() {
        XCTAssertEqual(OverlayRenderer.snap(10.3, scale: 2), 10.5)
        XCTAssertEqual(OverlayRenderer.snap(10.2, scale: 2), 10.0)
        XCTAssertEqual(OverlayRenderer.snap(10.6, scale: 1), 11)
        XCTAssertEqual(OverlayRenderer.snap(10.6, scale: 0), 11)   // invalid scale treated as 1
        XCTAssertEqual(OverlayRenderer.snapOutward(CGRect(x: 1.2, y: 1.7, width: 2.0, height: 1.0), scale: 2),
                       CGRect(x: 1.0, y: 1.5, width: 2.5, height: 1.5))
    }

    private func geometry(rowHeight: CGFloat = 13.37, refTop: CGFloat = 503.21, grid: CGRect = CGRect(x: 100.3, y: 200.6, width: 400, height: 300),
                          keyboard: CGRect? = nil) -> PianoRollGeometry {
        PianoRollGeometry(gridFrame: grid, keyboardFrame: keyboard,
                          pitch: PitchMapping(rowHeight: rowHeight, referencePitch: 60, referenceRowTopY: refTop), time: nil)
    }

    private func input(_ g: PianoRollGeometry, notes: [NoteRect] = [], origin: CGPoint = CGPoint(x: 100, y: 200), scale: CGFloat = 2,
                       style st: HighlightStyle? = nil, root: Int = 0, sc: Scale? = nil) -> RenderInput {
        RenderInput(geometry: g, notes: notes, viewOrigin: origin, backingScale: scale, root: root, scale: sc ?? ScaleCatalog.scale(id: "chromatic")!,
                    style: st ?? HighlightStyle(mode: .tint, inScale: blue, root: nil, blackKey: nil, dim: dim, markKeyboard: false))
    }

    /// With a chromatic scale every row is filled: the rows must tile the grid exactly, on whole pixels.
    func testRowsTileGridWithoutSeamsOrOverlaps() {
        for scale: CGFloat in [1, 2, 3] {
            for rowHeight: CGFloat in [7.3, 10, 13.37, 21.9] {
                let g = geometry(rowHeight: rowHeight)
                let plan = OverlayRenderer.plan(input(g, scale: scale))
                XCTAssertEqual(plan.layers.count, 1)
                let rects = plan.layers[0].rects.sorted { $0.minY < $1.minY }
                XCTAssertEqual(rects.count, g.visiblePitches!.count)
                for r in rects {
                    for v in [r.minX, r.maxX, r.minY, r.maxY] {
                        XCTAssertEqual((v * scale).rounded(), v * scale, accuracy: 1e-9, "not pixel aligned: \(v) @\(scale)x")
                    }
                }
                for (a, b) in zip(rects, rects.dropFirst()) {
                    XCTAssertEqual(a.maxY, b.minY, "seam/overlap at \(a.maxY) vs \(b.minY) (rowHeight \(rowHeight), \(scale)x)")
                }
                let gridLocalMinY = OverlayRenderer.snap(g.gridFrame.minY - 200, scale: scale)
                let gridLocalMaxY = OverlayRenderer.snap(g.gridFrame.maxY - 200, scale: scale)
                XCTAssertEqual(rects.first!.minY, gridLocalMinY)
                XCTAssertEqual(rects.last!.maxY, gridLocalMaxY)
            }
        }
    }

    func testRowsMatchPitchMapping() {
        // Integer geometry so we can compare exactly: C major, rowHeight 10, pitch 60's top at y 300.
        let g = geometry(rowHeight: 10, refTop: 300, grid: CGRect(x: 100, y: 200, width: 400, height: 200))
        let plan = OverlayRenderer.plan(input(g, origin: CGPoint(x: 100, y: 200), scale: 2,
                                              style: style(.tint), root: 0, sc: major))
        let rootRects = plan.layers.first { $0.color == gold }!.rects
        // Pitches 60 (top 300 → local 100) and 72 (top 180, clipped by grid at 200 → not visible).
        XCTAssertEqual(rootRects, [CGRect(x: 0, y: 100, width: 400, height: 10)])
        let inScaleRects = plan.layers.first { $0.color == blue }!.rects
        // D (62) top = 300 - 20 = 280 → local 80.
        XCTAssertTrue(inScaleRects.contains(CGRect(x: 0, y: 80, width: 400, height: 10)))
        // C# (61) is out of C major: nothing at local 90.
        XCTAssertFalse(inScaleRects.contains { $0.minY == 90 })
    }

    // MARK: Note cut-outs

    func testSubtract() {
        let r = CGRect(x: 0, y: 0, width: 100, height: 10)
        XCTAssertEqual(OverlayRenderer.subtract(r, holes: []), [r])
        XCTAssertEqual(OverlayRenderer.subtract(r, holes: [CGRect(x: 200, y: 0, width: 5, height: 5)]), [r])
        XCTAssertEqual(OverlayRenderer.subtract(r, holes: [r.insetBy(dx: -1, dy: -1)]), [])
        // Full-height hole splits into left + right.
        XCTAssertEqual(Set(OverlayRenderer.subtract(r, holes: [CGRect(x: 40, y: -1, width: 20, height: 12)]).map(Box.init)),
                       Set([CGRect(x: 0, y: 0, width: 40, height: 10), CGRect(x: 60, y: 0, width: 40, height: 10)].map(Box.init)))
        // Interior hole: 4 pieces covering exactly area - hole.
        let pieces = OverlayRenderer.subtract(r, holes: [CGRect(x: 40, y: 2, width: 20, height: 5)])
        XCTAssertEqual(pieces.count, 4)
        XCTAssertEqual(pieces.reduce(0) { $0 + $1.width * $1.height }, 1000 - 100)
        for a in pieces { for b in pieces where a != b { XCTAssertTrue(a.intersection(b).isEmpty) } }
    }

    func testNotesAreNeverPaintedOver() {
        let g = geometry(rowHeight: 12.5, refTop: 400.25, grid: CGRect(x: 100, y: 200, width: 600, height: 300))
        let notes = [
            NoteRect(pitch: 60, frame: CGRect(x: 150.3, y: g.pitch.rowTopY(forPitch: 60) + 0.5, width: 40.2, height: 11.5)),
            NoteRect(pitch: 64, frame: CGRect(x: 90, y: g.pitch.rowTopY(forPitch: 64) + 0.5, width: 30, height: 11.5)), // starts left of grid
            NoteRect(pitch: 62, frame: CGRect(x: 300.7, y: g.pitch.rowTopY(forPitch: 62), width: 120, height: 12.5)),
            NoteRect(pitch: 65, frame: CGRect(x: 650, y: g.pitch.rowTopY(forPitch: 65) + 1, width: 200, height: 10)),  // runs off the right
        ]
        for mode in HighlightMode.allCases {
            let plan = OverlayRenderer.plan(input(g, notes: notes, style: style(mode, keyboard: true), root: 0, sc: major))
            XCTAssertFalse(plan.isEmpty)
            for n in notes {
                let keepOut = n.frame.offsetBy(dx: -100, dy: -200).insetBy(dx: -OverlayRenderer.noteMargin, dy: -OverlayRenderer.noteMargin)
                for layer in plan.layers {
                    for rect in layer.rects {
                        let overlap = rect.intersection(keepOut)
                        XCTAssertTrue(overlap.isNull || overlap.width * overlap.height < 1e-9,
                                      "\(mode) paints \(rect) over note \(n.frame)")
                    }
                }
            }
        }
        // The remaining area of the note's row is still filled (root row 60, left and right of the note).
        let plan = OverlayRenderer.plan(input(g, notes: notes, style: style(.tint), root: 0, sc: major))
        let root = plan.layers.first { $0.color == gold }!.rects
        XCTAssertTrue(root.contains { $0.maxX <= 150.3 - 100 - 1 && $0.width > 40 })
        XCTAssertTrue(root.contains { $0.minX >= 190.5 - 100 + 1 && $0.width > 400 })
    }

    func testHolesIntersectingFindsTallAndShortNotes() {
        let holes = [CGRect(x: 0, y: 0, width: 5, height: 100), CGRect(x: 0, y: 50, width: 5, height: 2), CGRect(x: 0, y: 200, width: 5, height: 2)]
            .sorted { $0.minY < $1.minY }
        let found = OverlayRenderer.holesIntersecting(CGRect(x: 0, y: 60, width: 10, height: 10), holes, maxHoleHeight: 100)
        XCTAssertEqual(found, [holes[0]])
        XCTAssertEqual(OverlayRenderer.holesIntersecting(CGRect(x: 0, y: 49, width: 10, height: 2), holes, maxHoleHeight: 100).count, 2)
    }

    // MARK: Keyboard markers & misc

    func testKeyboardMarkers() {
        let kb = CGRect(x: 40, y: 200, width: 60, height: 300)
        let g = geometry(rowHeight: 10, refTop: 300, grid: CGRect(x: 100, y: 200, width: 400, height: 300), keyboard: kb)
        let off = OverlayRenderer.plan(input(g, origin: CGPoint(x: 40, y: 200), style: style(.tint), root: 0, sc: major))
        let on = OverlayRenderer.plan(input(g, origin: CGPoint(x: 40, y: 200), style: style(.tint, keyboard: true), root: 0, sc: major))
        let markers = on.layers.flatMap(\.rects).filter { $0.maxX <= 60 }
        XCTAssertTrue(off.layers.flatMap(\.rects).allSatisfy { $0.minX >= 60 })
        XCTAssertFalse(markers.isEmpty)
        for m in markers {
            XCTAssertEqual(m.maxX, 60)        // right edge of the keyboard
            XCTAssertLessThanOrEqual(m.width, 5)
            XCTAssertLessThan(m.height, 10)   // inset inside the row
        }
        // 7 of 12 pitch classes in C major; 30 rows visible → 17 or 18 markers.
        XCTAssertTrue((17...18).contains(markers.count), "\(markers.count)")
    }

    func testEmptyAndDegenerate() {
        XCTAssertTrue(OverlayRenderer.plan(input(geometry(rowHeight: 0))).isEmpty)
        XCTAssertTrue(OverlayRenderer.plan(input(geometry(grid: .zero))).isEmpty)
        var invisible = style(.tint)
        invisible.inScale = invisible.inScale.withAlpha(0)
        invisible.root = nil
        XCTAssertTrue(OverlayRenderer.plan(input(geometry(), style: invisible, sc: major)).isEmpty)
    }

    func testPreviewSceneSnapshotIsSane() {
        let snap = PreviewScene.snapshot(frame: CGRect(x: 0, y: 0, width: 500, height: 200), keyboardWidth: 40, rowHeight: 11,
                                         centerPitch: 63.5, pointsPerBeat: 30, firstBeat: 0, scale: nil, windowID: nil)
        XCTAssertEqual(snap.geometry.overlayFrame, CGRect(x: 0, y: 0, width: 500, height: 200))
        XCTAssertFalse(snap.notes.isEmpty)
        for n in snap.notes {
            XCTAssertTrue(snap.geometry.gridFrame.contains(n.frame))
            XCTAssertEqual(snap.geometry.pitch.pitch(atY: n.frame.midY), n.pitch)
        }
    }

    func testPlanIsFastForTypicalView() {
        let snap = PreviewScene.snapshot(frame: CGRect(x: 0, y: 0, width: 1600, height: 900), keyboardWidth: 60, rowHeight: 12,
                                         centerPitch: 60, pointsPerBeat: 40, firstBeat: 0, scale: nil, windowID: nil)
        var notes = snap.notes
        for i in 0..<300 { notes.append(NoteRect(pitch: 40 + i % 40, frame: CGRect(x: 60 + Double(i) * 5, y: snap.geometry.pitch.rowTopY(forPitch: 40 + i % 40), width: 20, height: 12))) }
        let inp = RenderInput(geometry: snap.geometry, notes: notes, viewOrigin: .zero, backingScale: 2, root: 0, scale: major,
                              style: style(.tint, black: true, keyboard: true))
        let start = Date()
        for _ in 0..<100 { _ = OverlayRenderer.plan(inp) }
        let perPlan = Date().timeIntervalSince(start) / 100
        // Generous bound so debug builds on slow CI pass; release is far below 1 ms.
        XCTAssertLessThan(perPlan, 0.005, "plan took \(perPlan * 1000) ms")
    }
}

/// Hashable wrapper for comparing rect sets.
private struct Box: Hashable {
    let x, y, w, h: CGFloat
    init(_ r: CGRect) { x = r.minX; y = r.minY; w = r.width; h = r.height }
}
