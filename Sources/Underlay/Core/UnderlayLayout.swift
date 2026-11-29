// Pure layout of the underlay, shared by the real overlay and the settings preview.

import CoreGraphics
import Foundation
import PianoRollModel

/// Resolved look for one render (settings → concrete colours with opacity applied).
public struct UnderlayAppearance: Equatable, Sendable {
    public var style: UnderlayStyle
    /// 0...1 opacity multiplier.
    public var strength: Double

    public init(style: UnderlayStyle, strength: Double) {
        self.style = style; self.strength = RGBAColor.clamp(strength)
    }

    public init(settings: UnderlaySettings) {
        self.init(style: settings.style, strength: settings.strength)
    }

    /// Fill colour for a track colour, or nil for none. At full strength underlay notes stay clearly
    /// translucent, so real (opaque) notes always read as stronger.
    public func fill(for c: RGBAColor) -> RGBAColor? {
        switch style {
        case .filled: return c.withAlpha(0.62 * strength)
        case .framed: return c.withAlpha(0.12 * strength)
        case .outline: return nil
        }
    }

    public func stroke(for c: RGBAColor) -> RGBAColor? {
        switch style {
        case .filled: return nil
        case .framed: return c.withAlpha(0.85 * strength)
        case .outline: return c.withAlpha(0.95 * strength)
        }
    }

    public var lineWidth: CGFloat { style == .outline ? 1.25 : 1 }
}

/// A track to show in the underlay.
public struct UnderlayTrackInput: Sendable {
    public var id: String
    public var name: String
    public var color: RGBAColor
    public var index: UnderlayIndex

    public init(id: String, name: String, color: RGBAColor, index: UnderlayIndex) {
        self.id = id; self.name = name; self.color = color; self.index = index
    }
}

public struct UnderlayLayoutInput: Sendable {
    public var geometry: PianoRollGeometry
    /// Notes really shown in the piano roll (cut out of the underlay).
    public var realNotes: [NoteRect]
    /// Global top-left position of the drawing view's origin.
    public var viewOrigin: CGPoint
    public var backingScale: CGFloat
    /// In drawing order (later on top).
    public var tracks: [UnderlayTrackInput]
    public var appearance: UnderlayAppearance

    public init(geometry: PianoRollGeometry, realNotes: [NoteRect], viewOrigin: CGPoint, backingScale: CGFloat,
                tracks: [UnderlayTrackInput], appearance: UnderlayAppearance) {
        self.geometry = geometry; self.realNotes = realNotes; self.viewOrigin = viewOrigin
        self.backingScale = backingScale; self.tracks = tracks; self.appearance = appearance
    }
}

/// What a point on the underlay belongs to.
public struct UnderlayHit: Equatable, Sendable {
    public var trackID: String
    public var trackName: String
    public var regionName: String?
    public var pitch: Int
    /// Note start as a fraction of the content width.
    public var unitStart: Double
    /// Item index in the plan.
    public var item: Int

    /// Tooltip text.
    public var label: String {
        if let r = regionName?.trimmingCharacters(in: .whitespacesAndNewlines), !r.isEmpty, r != trackName {
            return "\(trackName) — \(r)"
        }
        return trackName
    }
}

/// Everything the overlay view draws, in local flipped (top-left) coordinates. Equatable so the
/// view can skip redraws when nothing changed.
public struct UnderlayPlan: Equatable, Sendable {
    public struct Track: Equatable, Sendable {
        public var id: String
        public var name: String
        public var regionNames: [String?]
        public var fill: RGBAColor?
        public var stroke: RGBAColor?
        /// Range of this track's items in `items`.
        public var items: Range<Int>
    }

    public struct Item: Equatable, Sendable {
        public var rect: CGRect
        public var track: Int
        public var region: Int
        public var pitch: Int
        public var unitStart: Double
    }

    public var tracks: [Track] = []
    public var items: [Item] = []
    /// Real notes (plus margin), cut out of the underlay.
    public var holes: [CGRect] = []
    /// Grid in local coordinates; nothing is drawn outside it.
    public var clip: CGRect = .zero
    public var cornerRadius: CGFloat = 2
    public var lineWidth: CGFloat = 1

    public init() {}

    public var isEmpty: Bool { items.isEmpty }
    public var underlayNoteCount: Int { items.count }

    /// The topmost underlay note under a local point, ignoring points inside a real note or outside the grid.
    public func hit(at p: CGPoint) -> UnderlayHit? {
        guard clip.contains(p), !holes.contains(where: { $0.contains(p) }) else { return nil }
        for i in items.indices.reversed() where items[i].rect.contains(p) {
            let item = items[i]
            let t = tracks[item.track]
            let region = t.regionNames.indices.contains(item.region) ? t.regionNames[item.region] : nil
            return UnderlayHit(trackID: t.id, trackName: t.name, regionName: region, pitch: item.pitch,
                            unitStart: item.unitStart, item: i)
        }
        return nil
    }

    /// Whether underlay paint lands on a local point (inside an underlay note, inside the grid, not on a real note).
    public func paints(_ p: CGPoint) -> Bool { hit(at: p) != nil }
}

public enum UnderlayLayout {
    /// Space kept clear around each real note, in points.
    public static let noteMargin: CGFloat = 1
    /// Minimum underlay note width in points (very short notes stay visible).
    public static let minimumWidth: CGFloat = 2

    /// Global rect of a stored note under the current geometry; nil without `contentFrame`.
    public static func globalRect(pitch: Int, start: Double, end: Double, geometry g: PianoRollGeometry) -> CGRect? {
        guard let x0 = g.globalX(forUnitX: start), let x1 = g.globalX(forUnitX: end) else { return nil }
        let h = g.pitch.rowHeight
        let inset = h >= 8 ? 1 : max(0, h * 0.1)
        return CGRect(x: x0, y: g.pitch.rowTopY(forPitch: pitch) + inset,
                      width: max(minimumWidth, x1 - x0), height: max(1, h - 2 * inset))
    }

    /// Rounds a coordinate to the nearest device pixel.
    public static func snap(_ v: CGFloat, scale: CGFloat) -> CGFloat {
        let s = scale > 0 ? scale : 1
        return (v * s).rounded() / s
    }

    /// Snaps each edge to the nearest device pixel (keeps at least one pixel).
    public static func snapEdges(_ r: CGRect, scale: CGFloat) -> CGRect {
        let s = scale > 0 ? scale : 1
        let x0 = snap(r.minX, scale: s), y0 = snap(r.minY, scale: s)
        let x1 = max(x0 + 1 / s, snap(r.maxX, scale: s)), y1 = max(y0 + 1 / s, snap(r.maxY, scale: s))
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// Expands a rect outward to whole device pixels.
    public static func snapOutward(_ r: CGRect, scale: CGFloat) -> CGRect {
        let s = scale > 0 ? scale : 1
        let minX = (r.minX * s).rounded(.down) / s, minY = (r.minY * s).rounded(.down) / s
        let maxX = (r.maxX * s).rounded(.up) / s, maxY = (r.maxY * s).rounded(.up) / s
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Visible part of the content in unit-x, or nil without `contentFrame`.
    public static func visibleUnitRange(_ g: PianoRollGeometry) -> ClosedRange<Double>? {
        guard let a = g.unitX(forGlobalX: g.gridFrame.minX), let b = g.unitX(forGlobalX: g.gridFrame.maxX),
              a.isFinite, b.isFinite else { return nil }
        return min(a, b)...max(a, b)
    }

    public static func plan(_ input: UnderlayLayoutInput) -> UnderlayPlan {
        var plan = UnderlayPlan()
        let g = input.geometry
        let s = input.backingScale
        let o = input.viewOrigin
        guard g.pitch.rowHeight > 0, let units = visibleUnitRange(g), let pitches = g.visiblePitches else { return plan }
        let gridLocal = snapEdges(g.gridFrame.offsetBy(dx: -o.x, dy: -o.y), scale: s)
        plan.clip = gridLocal
        plan.cornerRadius = min(2.5, max(0.5, g.pitch.rowHeight / 4))
        plan.lineWidth = input.appearance.lineWidth

        for track in input.tracks {
            let fill = input.appearance.fill(for: track.color)
            let stroke = input.appearance.stroke(for: track.color)
            guard fill?.isVisible == true || stroke?.isVisible == true else { continue }
            let first = plan.items.count
            let trackIndex = plan.tracks.count
            track.index.forEach(in: units, pitches: pitches) { n in
                guard let r = globalRect(pitch: n.pitch, start: n.start, end: n.end, geometry: g) else { return }
                let local = snapEdges(r.offsetBy(dx: -o.x, dy: -o.y), scale: s)
                guard local.intersects(gridLocal) else { return }
                plan.items.append(UnderlayPlan.Item(rect: local, track: trackIndex, region: n.region, pitch: n.pitch,
                                                 unitStart: n.start))
            }
            guard plan.items.count > first else { continue }
            plan.tracks.append(UnderlayPlan.Track(id: track.id, name: track.name, regionNames: track.index.regionNames,
                                               fill: fill, stroke: stroke, items: first..<plan.items.count))
        }

        guard !plan.items.isEmpty else { return plan }
        for n in input.realNotes {
            let local = n.frame.standardized.offsetBy(dx: -o.x, dy: -o.y).insetBy(dx: -noteMargin, dy: -noteMargin)
            let snapped = snapOutward(local, scale: s)
            if snapped.intersects(gridLocal) { plan.holes.append(snapped) }
        }
        return plan
    }
}

public extension UnderlayPlan {
    /// Draws the underlay notes into a FLIPPED (top-left origin) context, clipped to the grid, with every
    /// real note (plus margin) cut out so underlay notes sit visually behind the notes being edited.
    func draw(in ctx: CGContext) {
        guard !items.isEmpty else { return }
        ctx.saveGState()
        ctx.clip(to: clip)
        let cutOut = !holes.isEmpty
        if cutOut { ctx.beginTransparencyLayer(in: clip, auxiliaryInfo: nil) }
        for t in tracks {
            let path = CGMutablePath()
            let strokePath = CGMutablePath()
            let inset = lineWidth / 2
            for i in t.items {
                let r = items[i].rect
                let radius = min(cornerRadius, r.height / 2, r.width / 2)
                if t.fill != nil {
                    path.addRoundedRect(in: r, cornerWidth: radius, cornerHeight: radius)
                }
                if t.stroke != nil {
                    let sr = r.insetBy(dx: min(inset, r.width / 2), dy: min(inset, r.height / 2))
                    let sRadius = max(0, min(radius - inset, sr.height / 2, sr.width / 2))
                    strokePath.addRoundedRect(in: sr, cornerWidth: sRadius, cornerHeight: sRadius)
                }
            }
            if let f = t.fill, f.isVisible {
                ctx.setFillColor(Self.cg(f))
                ctx.addPath(path)
                ctx.fillPath()
            }
            if let st = t.stroke, st.isVisible {
                ctx.setStrokeColor(Self.cg(st))
                ctx.setLineWidth(lineWidth)
                ctx.addPath(strokePath)
                ctx.strokePath()
            }
        }
        if cutOut {
            ctx.setBlendMode(.clear)
            ctx.fill(holes)
            ctx.setBlendMode(.normal)
            ctx.endTransparencyLayer()
        }
        ctx.restoreGState()
    }

    static func cg(_ c: RGBAColor) -> CGColor {
        CGColor(srgbRed: CGFloat(c.red), green: CGFloat(c.green), blue: CGFloat(c.blue), alpha: CGFloat(c.alpha))
    }
}
