// A pretend song and piano roll: builds snapshots for the settings preview and `--demo`, seeds a
// cache with the other tracks' notes, and draws a DAW-like backdrop. CoreGraphics only.

import CoreGraphics
import Foundation
import PianoRollModel

public enum PreviewScene {
    public struct SampleNote: Equatable, Sendable {
        public var pitch: Int
        public var startBeat: Double
        public var lengthBeats: Double
        public init(_ pitch: Int, _ startBeat: Double, _ lengthBeats: Double) {
            self.pitch = pitch; self.startBeat = startBeat; self.lengthBeats = lengthBeats
        }
    }

    public struct SampleTrack: Equatable, Sendable {
        public var key: TrackKey
        public var regionName: String
        public var notes: [SampleNote]
    }

    /// Project length in beats (the content width).
    public static let totalBeats: Double = 64
    public static let projectID = "Demo Song"
    public static let timelineToken = "demo-64"

    /// C – Am – F – G, one bar each, repeated.
    static let progression: [[Int]] = [[48, 52, 55], [45, 48, 52], [41, 45, 48], [43, 47, 50]]

    /// Lead (the edited track in the demo), Bass, Chords, Arp.
    public static let tracks: [SampleTrack] = {
        var lead: [SampleNote] = []
        let phrase: [(Int, Double, Double)] = [
            (72, 0, 1), (74, 1, 0.5), (76, 1.5, 1.5), (79, 3, 1),
            (77, 4, 1), (76, 5, 0.5), (74, 5.5, 0.5), (72, 6, 2),
            (69, 8, 1), (72, 9, 1), (77, 10, 1.5), (76, 11.5, 0.5),
            (74, 12, 1), (71, 13, 1), (74, 14, 0.5), (79, 14.5, 1.5),
        ]
        for rep in 0..<4 {
            for (p, s, l) in phrase { lead.append(.init(p + (rep % 2 == 1 ? 2 : 0), s + Double(rep * 16), l)) }
        }
        var bass: [SampleNote] = [], chords: [SampleNote] = [], arp: [SampleNote] = []
        for bar in 0..<Int(totalBeats / 4) {
            let chord = progression[bar % progression.count]
            let b = Double(bar * 4)
            bass.append(.init(chord[0], b, 1.5))
            bass.append(.init(chord[0], b + 2, 0.5))
            bass.append(.init(chord[2], b + 2.5, 1.5))
            for p in chord { chords.append(.init(p + 12, b, 3.75)) }
            for (i, p) in [chord[0], chord[1], chord[2], chord[1]].enumerated() {
                arp.append(.init(p + 24, b + Double(i), 0.5))
                arp.append(.init(p + 24 + (i == 2 ? 5 : 0), b + Double(i) + 0.5, 0.5))
            }
        }
        return [
            SampleTrack(key: TrackKey(name: "Lead", number: 1), regionName: "Lead", notes: lead),
            SampleTrack(key: TrackKey(name: "Bass", number: 2), regionName: "Bass", notes: bass),
            SampleTrack(key: TrackKey(name: "Chords", number: 3), regionName: "Chords", notes: chords),
            SampleTrack(key: TrackKey(name: "Arp", number: 4), regionName: "Arp", notes: arp),
        ]
    }()

    public static func stored(_ notes: [SampleNote]) -> [StoredNote] {
        notes.map { StoredNote(pitch: $0.pitch, start: $0.startBeat / totalBeats,
                               end: ($0.startBeat + $0.lengthBeats) / totalBeats) }
    }

    /// A cache as if the user had opened the other tracks' regions before. `arpBeats` limits how
    /// much of the Arp track was "seen" (to show partial learning).
    public static func seededCache(excluding editing: String = "Lead", arpBeats: Double = 32,
                                   now: Date = Date()) -> ProjectCache {
        var cache = ProjectCache(projectID: projectID, timelineToken: timelineToken)
        for t in tracks where t.key.name != editing {
            var notes = t.notes
            if t.key.name == "Arp" { notes = notes.filter { $0.startBeat < arpBeats } }
            let bucket = RegionBucket(id: RegionBucket.bucketID(regionName: t.regionName, unitRange: 0...1),
                                      name: t.regionName, unitRange: 0...1, notes: stored(notes), lastSeen: now)
            cache.tracks[t.key.id] = TrackRecord(key: t.key, regions: [bucket], timelineToken: timelineToken, lastSeen: now)
            cache.choices.colorSlots[t.key.id] = UnderlayPalette.assignSlot(for: t.key.id, taken: cache.choices.colorSlots.values)
        }
        return cache
    }

    /// Snapshot of a pretend piano roll showing `editing`'s notes (unclipped frames, only those
    /// touching the grid, like the live bridge).
    /// - Parameters:
    ///   - frame: global top-left frame of keyboard + grid.
    ///   - rowHeight: semitone row height (vertical zoom); `centerPitch`: vertical scroll.
    ///   - pointsPerBeat: horizontal zoom; `firstBeat`: beat at the grid's left edge.
    public static func snapshot(frame: CGRect, keyboardWidth: CGFloat, rowHeight: CGFloat, centerPitch: Double,
                                pointsPerBeat: CGFloat, firstBeat: Double, editing: String = "Lead",
                                windowID: UInt32?, includeEditing: Bool = true) -> PianoRollSnapshot {
        let kbw = max(0, min(keyboardWidth, frame.width))
        let grid = CGRect(x: frame.minX + kbw, y: frame.minY, width: frame.width - kbw, height: frame.height)
        let keyboard: CGRect? = kbw > 0 ? CGRect(x: frame.minX, y: frame.minY, width: kbw, height: frame.height) : nil
        let refTop = grid.midY + CGFloat(centerPitch - 60) * rowHeight - rowHeight / 2
        let pitch = PitchMapping(rowHeight: rowHeight, referencePitch: 60, referenceRowTopY: refTop)
        let time = TimeMapping(pointsPerBeat: pointsPerBeat, referenceBeat: firstBeat, referenceBeatX: grid.minX)
        let content = CGRect(x: time.x(forBeat: 0), y: pitch.rowTopY(forPitch: 127),
                             width: CGFloat(totalBeats) * pointsPerBeat, height: 128 * rowHeight)
        let geometry = PianoRollGeometry(gridFrame: grid, keyboardFrame: keyboard, pitch: pitch, time: time,
                                         contentFrame: content)
        let track = tracks.first { $0.key.name == editing } ?? tracks[0]
        var rects: [NoteRect] = []
        for n in track.notes {
            let r = CGRect(x: time.x(forBeat: n.startBeat), y: pitch.rowTopY(forPitch: n.pitch),
                           width: max(2, CGFloat(n.lengthBeats) * pointsPerBeat), height: rowHeight)
            if r.intersects(grid) { rects.append(NoteRect(pitch: n.pitch, frame: r)) }
        }
        let ctx = includeEditing
            ? EditingContext(trackName: track.key.name, trackNumber: track.key.number, regionName: track.regionName,
                             regionUnitRange: 0...1, timelineToken: timelineToken)
            : nil
        return PianoRollSnapshot(host: .logicPro, isDrawable: true, geometry: geometry, notes: rects, scale: nil,
                                 windowID: windowID, projectIdentifier: projectID, editing: ctx)
    }

    // MARK: Backdrop

    private static func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: a)
    }

    static func isBlackKey(_ p: Int) -> Bool { [1, 3, 6, 8, 10].contains(((p % 12) + 12) % 12) }

    /// Draws a dark DAW-style piano roll (keyboard, rows, beat/bar lines and the real notes) into a
    /// FLIPPED (top-left origin) context whose origin is at global `origin`.
    public static func drawBackdrop(_ snap: PianoRollSnapshot, origin: CGPoint, in ctx: CGContext) {
        let g = snap.geometry
        let grid = g.gridFrame.offsetBy(dx: -origin.x, dy: -origin.y)
        let h = g.pitch.rowHeight
        func rowY(_ p: Int) -> CGFloat { g.pitch.rowTopY(forPitch: p) - origin.y }

        ctx.saveGState()
        ctx.clip(to: grid)
        ctx.setFillColor(color(0x333539))
        ctx.fill(grid)
        if let pitches = g.visiblePitches {
            for p in pitches {
                let row = CGRect(x: grid.minX, y: rowY(p), width: grid.width, height: h)
                if isBlackKey(p) {
                    ctx.setFillColor(color(0x2A2B2E))
                    ctx.fill(row)
                }
                ctx.setFillColor(p % 12 == 0 ? color(0x1C1D20) : color(0x2D2F33))
                ctx.fill(CGRect(x: grid.minX, y: row.maxY - 1, width: grid.width, height: 1))
            }
        }
        if let t = g.time, t.pointsPerBeat > 2 {
            var beat = Int((t.referenceBeat + Double((g.gridFrame.minX - t.referenceBeatX) / t.pointsPerBeat)).rounded(.down))
            while true {
                let x = t.x(forBeat: Double(beat)) - origin.x
                if x > grid.maxX { break }
                ctx.setFillColor(beat % 4 == 0 ? color(0x55585E) : color(0x3D3F44))
                ctx.fill(CGRect(x: x.rounded(), y: grid.minY, width: 1, height: grid.height))
                beat += 1
            }
        }
        for n in snap.notes {
            let r = n.frame.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: 0, dy: 0.5)
            let radius = min(2, r.height / 3)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.setFillColor(color(0x63C979))
            ctx.fillPath()
            ctx.addPath(CGPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerWidth: max(0, radius - 0.5),
                               cornerHeight: max(0, radius - 0.5), transform: nil))
            ctx.setStrokeColor(color(0x2C6638))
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
                    if isBlackKey(p) {
                        ctx.setFillColor(color(0x1E1F22))
                        ctx.fill(CGRect(x: kb.minX, y: row.minY, width: kb.width * 0.62, height: row.height))
                    }
                    if p % 12 == 0 || p % 12 == 5 {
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
