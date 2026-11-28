import CoreGraphics
import Foundation
import PianoRollModel
import ScaleKit

/// A pretend piano roll: builds snapshots for the settings preview and `--demo`, and draws a
/// DAW-like backdrop for them. CoreGraphics only.
public enum PreviewScene {
    public struct SampleNote: Equatable, Sendable {
        public var pitch: Int
        public var startBeat: Double
        public var lengthBeats: Double
        public init(_ pitch: Int, _ startBeat: Double, _ lengthBeats: Double) {
            self.pitch = pitch; self.startBeat = startBeat; self.lengthBeats = lengthBeats
        }
    }

    /// A short phrase around middle C, including a couple of out-of-scale notes (for C major)
    /// so the cut-outs are visible in every mode.
    public static let sampleNotes: [SampleNote] = [
        .init(60, 0, 1), .init(64, 0, 1), .init(67, 0, 1),
        .init(62, 1, 0.5), .init(65, 1.5, 0.5), .init(69, 2, 1), .init(70, 3, 0.5), .init(71, 3.5, 0.5),
        .init(72, 4, 2), .init(48, 4, 4), .init(55, 4, 4), .init(66, 6, 0.5), .init(67, 6.5, 1.5),
        .init(74, 8, 1), .init(76, 9, 1), .init(63, 10, 1), .init(62, 11, 1), .init(60, 12, 4),
        .init(52, 8, 4), .init(57, 12, 4),
    ]

    /// Snapshot of a pretend piano roll.
    /// - Parameters:
    ///   - frame: global top-left frame of keyboard + grid.
    ///   - keyboardWidth: width of the keyboard strip on the left (0 for none).
    ///   - rowHeight: semitone row height in points (zoom).
    ///   - centerPitch: pitch (fractional = vertical scroll) shown at the grid's vertical centre.
    ///   - pointsPerBeat: horizontal zoom.
    ///   - firstBeat: beat at the grid's left edge (horizontal scroll).
    public static func snapshot(frame: CGRect, keyboardWidth: CGFloat, rowHeight: CGFloat, centerPitch: Double,
                                pointsPerBeat: CGFloat, firstBeat: Double, scale: LogicScaleSetting?,
                                windowID: UInt32?, notes: [SampleNote] = sampleNotes) -> PianoRollSnapshot {
        let kbw = max(0, min(keyboardWidth, frame.width))
        let grid = CGRect(x: frame.minX + kbw, y: frame.minY, width: frame.width - kbw, height: frame.height)
        let keyboard: CGRect? = kbw > 0 ? CGRect(x: frame.minX, y: frame.minY, width: kbw, height: frame.height) : nil
        let refTop = grid.midY + CGFloat(centerPitch - 60) * rowHeight - rowHeight / 2
        let pitch = PitchMapping(rowHeight: rowHeight, referencePitch: 60, referenceRowTopY: refTop)
        let time = TimeMapping(pointsPerBeat: pointsPerBeat, referenceBeat: firstBeat, referenceBeatX: grid.minX)
        let geometry = PianoRollGeometry(gridFrame: grid, keyboardFrame: keyboard, pitch: pitch, time: time)
        var rects: [NoteRect] = []
        for n in notes {
            let x = time.x(forBeat: n.startBeat)
            let r = CGRect(x: x, y: pitch.rowTopY(forPitch: n.pitch) + 0.5,
                           width: max(2, CGFloat(n.lengthBeats) * pointsPerBeat - 1), height: max(1, rowHeight - 1))
            let clipped = r.intersection(grid)
            if !clipped.isNull, !clipped.isEmpty { rects.append(NoteRect(pitch: n.pitch, frame: clipped)) }
        }
        return PianoRollSnapshot(host: .logicPro, isDrawable: true, geometry: geometry, notes: rects,
                                 scale: scale, windowID: windowID, projectIdentifier: "Scale Highlighter Preview")
    }

    // MARK: Backdrop

    private static func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: a)
    }

    /// Draws a dark DAW-style piano roll (keyboard, alternating rows, beat/bar lines, notes) into a
    /// FLIPPED (top-left origin) context whose origin is at global `origin`.
    public static func drawBackdrop(_ snap: PianoRollSnapshot, origin: CGPoint, in ctx: CGContext) {
        let g = snap.geometry
        let grid = g.gridFrame.offsetBy(dx: -origin.x, dy: -origin.y)
        let h = g.pitch.rowHeight
        func rowY(_ p: Int) -> CGFloat { g.pitch.rowTopY(forPitch: p) - origin.y }

        ctx.saveGState()
        ctx.clip(to: grid)
        ctx.setFillColor(color(0x34363A))
        ctx.fill(grid)
        if let pitches = g.visiblePitches {
            for p in pitches {
                let row = CGRect(x: grid.minX, y: rowY(p), width: grid.width, height: h)
                if isBlackKey(pitch: p) {
                    ctx.setFillColor(color(0x2A2C2F))
                    ctx.fill(row)
                }
                // Row separator; stronger between B and C.
                ctx.setFillColor(p % 12 == 0 ? color(0x1C1D20) : color(0x2E3034))
                ctx.fill(CGRect(x: grid.minX, y: row.maxY - 1, width: grid.width, height: 1))
            }
        }
        if let t = g.time, t.pointsPerBeat > 2 {
            let firstBeat = Int((t.referenceBeat + Double((g.gridFrame.minX - t.referenceBeatX) / t.pointsPerBeat)).rounded(.down))
            var beat = firstBeat
            while true {
                let x = t.x(forBeat: Double(beat)) - origin.x
                if x > grid.maxX { break }
                ctx.setFillColor(beat % 4 == 0 ? color(0x55585E) : color(0x3E4045))
                ctx.fill(CGRect(x: x.rounded(), y: grid.minY, width: 1, height: grid.height))
                beat += 1
            }
        }
        for n in snap.notes {
            let r = n.frame.offsetBy(dx: -origin.x, dy: -origin.y)
            let path = CGPath(roundedRect: r, cornerWidth: min(2, r.height / 3), cornerHeight: min(2, r.height / 3), transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(color(0x6CCB7E))
            ctx.fillPath()
            ctx.addPath(CGPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
            ctx.setStrokeColor(color(0x2F6B3B))
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
        ctx.restoreGState()

        if let kbGlobal = g.keyboardFrame {
            let kb = kbGlobal.offsetBy(dx: -origin.x, dy: -origin.y)
            ctx.saveGState()
            ctx.clip(to: kb)
            ctx.setFillColor(color(0xE9E9EB))
            ctx.fill(kb)
            let top = g.pitch.pitch(atY: kbGlobal.minY), bottom = g.pitch.pitch(atY: kbGlobal.maxY - 0.01)
            let lo = max(0, min(top, bottom)), hi = min(127, max(top, bottom))
            if lo <= hi {
                for p in lo...hi {
                    let row = CGRect(x: kb.minX, y: rowY(p), width: kb.width, height: h)
                    if isBlackKey(pitch: p) {
                        ctx.setFillColor(color(0x1E1F22))
                        ctx.fill(CGRect(x: kb.minX, y: row.minY, width: kb.width * 0.62, height: row.height))
                    }
                    let pc = p % 12
                    if pc == 0 || pc == 5 {   // boundary below C and F
                        ctx.setFillColor(color(0x9A9CA1))
                        ctx.fill(CGRect(x: kb.minX, y: row.maxY - 1, width: kb.width, height: 1))
                    }
                }
            }
            ctx.setFillColor(color(0x1C1D20))
            ctx.fill(CGRect(x: kb.maxX - 1, y: kb.minY, width: 1, height: kb.height))
            ctx.restoreGState()
        }
    }
}

public extension RenderPlan {
    /// Fills every layer into a context (normal blending, alpha from each colour).
    func draw(in ctx: CGContext) {
        for layer in layers where !layer.rects.isEmpty {
            let c = layer.color
            ctx.setFillColor(CGColor(srgbRed: CGFloat(c.red), green: CGFloat(c.green), blue: CGFloat(c.blue), alpha: CGFloat(c.alpha)))
            ctx.fill(layer.rects)
        }
    }
}
