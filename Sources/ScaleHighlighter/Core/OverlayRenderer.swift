import CoreGraphics
import Foundation
import PianoRollModel
import ScaleKit

/// Resolved colours for one render (settings → concrete RGBA with opacity applied).
public struct HighlightStyle: Equatable, Sendable {
    public var mode: HighlightMode
    /// Fill for in-scale rows (tint mode).
    public var inScale: RGBAColor
    /// Fill for root rows; nil = treat the root like any in-scale row.
    public var root: RGBAColor?
    /// Fill for in-scale black-key rows; nil = same as `inScale`.
    public var blackKey: RGBAColor?
    /// Fill for out-of-scale rows (dim mode).
    public var dim: RGBAColor
    public var markKeyboard: Bool

    public init(mode: HighlightMode, inScale: RGBAColor, root: RGBAColor?, blackKey: RGBAColor?,
                dim: RGBAColor, markKeyboard: Bool) {
        self.mode = mode; self.inScale = inScale; self.root = root; self.blackKey = blackKey
        self.dim = dim; self.markKeyboard = markKeyboard
    }

    public init(settings s: HighlighterSettings) {
        self.init(mode: s.mode,
                  inScale: s.inScaleColor.withAlpha(s.inScaleOpacity),
                  root: s.useRootColor ? s.rootColor.withAlpha(s.rootOpacity) : nil,
                  blackKey: s.useBlackKeyColor ? s.blackKeyColor.withAlpha(s.blackKeyOpacity) : nil,
                  dim: RGBAColor(red: 0, green: 0, blue: 0, alpha: s.dimStrength),
                  markKeyboard: s.markKeyboard)
    }
}

/// One colour and the rects filled with it.
public struct RenderLayer: Equatable, Sendable {
    public var color: RGBAColor
    public var rects: [CGRect]
}

/// Everything the overlay view draws: rect fills in local, flipped (top-left) coordinates.
/// Equatable so the view can skip redraws when nothing changed.
public struct RenderPlan: Equatable, Sendable {
    public var layers: [RenderLayer] = []
    public init(layers: [RenderLayer] = []) { self.layers = layers }
    public var isEmpty: Bool { layers.allSatisfy { $0.rects.isEmpty } }
    public var rectCount: Int { layers.reduce(0) { $0 + $1.rects.count } }

    mutating func add(_ rect: CGRect, _ color: RGBAColor) {
        guard color.isVisible, rect.width > 0, rect.height > 0 else { return }
        if let i = layers.firstIndex(where: { $0.color == color }) {
            layers[i].rects.append(rect)
        } else {
            layers.append(RenderLayer(color: color, rects: [rect]))
        }
    }
}

/// Everything needed to build a plan.
public struct RenderInput: Equatable, Sendable {
    public var geometry: PianoRollGeometry
    public var notes: [NoteRect]
    /// Global top-left position of the drawing view's origin.
    public var viewOrigin: CGPoint
    /// Backing scale factor (pixels per point) of the destination.
    public var backingScale: CGFloat
    public var root: Int
    public var scale: Scale
    public var style: HighlightStyle

    public init(geometry: PianoRollGeometry, notes: [NoteRect], viewOrigin: CGPoint, backingScale: CGFloat,
                root: Int, scale: Scale, style: HighlightStyle) {
        self.geometry = geometry; self.notes = notes; self.viewOrigin = viewOrigin
        self.backingScale = backingScale; self.root = root; self.scale = scale; self.style = style
    }
}

/// Pure layout of the scale overlay. Shared by the real overlay and the settings preview.
public enum OverlayRenderer {
    /// Space kept clear around each note, in points.
    public static let noteMargin: CGFloat = 1

    // MARK: Decisions

    /// Grid fill for a row, or nil to leave it untouched.
    public static func rowFill(kind: RowKind, isBlack: Bool, style: HighlightStyle) -> RGBAColor? {
        switch style.mode {
        case .tint:
            switch kind {
            case .root: return style.root ?? (isBlack ? style.blackKey ?? style.inScale : style.inScale)
            case .inScale: return isBlack ? (style.blackKey ?? style.inScale) : style.inScale
            case .outOfScale: return nil
            }
        case .dim:
            switch kind {
            case .root: return style.root     // optional marker on the root in dim mode
            case .inScale: return nil
            case .outOfScale: return style.dim
            }
        case .rootOnly:
            // The root needs a colour even when the separate root colour is off.
            return kind == .root ? (style.root ?? style.inScale) : nil
        }
    }

    /// Keyboard-strip marker colour for a row, or nil for no marker. Markers are small, so they
    /// use the row's hue at a fixed, clearly visible opacity.
    public static func keyboardMarker(kind: RowKind, isBlack: Bool, style: HighlightStyle) -> RGBAColor? {
        let markerAlpha = 0.9
        switch kind {
        case .outOfScale: return nil
        case .root: return (style.root ?? style.inScale).withAlpha(markerAlpha)
        case .inScale:
            if style.mode == .rootOnly { return nil }
            return (isBlack ? style.blackKey ?? style.inScale : style.inScale).withAlpha(markerAlpha)
        }
    }

    // MARK: Pixel alignment

    /// Rounds a coordinate to the nearest device pixel.
    public static func snap(_ v: CGFloat, scale: CGFloat) -> CGFloat {
        let s = scale > 0 ? scale : 1
        return (v * s).rounded() / s
    }

    /// Expands a rect outward to whole device pixels.
    public static func snapOutward(_ r: CGRect, scale: CGFloat) -> CGRect {
        let s = scale > 0 ? scale : 1
        let minX = (r.minX * s).rounded(.down) / s, minY = (r.minY * s).rounded(.down) / s
        let maxX = (r.maxX * s).rounded(.up) / s, maxY = (r.maxY * s).rounded(.up) / s
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Snapped local y of the top edge of `pitch`'s row. Row p spans [edge(p), edge(p - 1)), so
    /// adjacent rows share one computed boundary: no seams and no overlaps.
    static func rowEdge(_ pitch: Int, _ input: RenderInput) -> CGFloat {
        snap(input.geometry.pitch.rowTopY(forPitch: pitch) - input.viewOrigin.y, scale: input.backingScale)
    }

    // MARK: Cut-outs

    /// `rect` minus every hole, as non-overlapping rects (empty pieces dropped).
    public static func subtract(_ rect: CGRect, holes: [CGRect]) -> [CGRect] {
        var pieces = [rect]
        for hole in holes {
            var next: [CGRect] = []
            next.reserveCapacity(pieces.count + 3)
            for p in pieces {
                let h = p.intersection(hole)
                if h.isNull || h.isEmpty { next.append(p); continue }
                // Top band, bottom band, then left and right within the hole's vertical span.
                let top = CGRect(x: p.minX, y: p.minY, width: p.width, height: h.minY - p.minY)
                let bottom = CGRect(x: p.minX, y: h.maxY, width: p.width, height: p.maxY - h.maxY)
                let left = CGRect(x: p.minX, y: h.minY, width: h.minX - p.minX, height: h.height)
                let right = CGRect(x: h.maxX, y: h.minY, width: p.maxX - h.maxX, height: h.height)
                for piece in [top, bottom, left, right] where piece.width > 0 && piece.height > 0 {
                    next.append(piece)
                }
            }
            pieces = next
            if pieces.isEmpty { break }
        }
        return pieces
    }

    // MARK: Plan

    public static func plan(_ input: RenderInput) -> RenderPlan {
        var plan = RenderPlan()
        let g = input.geometry
        let s = input.backingScale
        guard g.pitch.rowHeight > 0 else { return plan }

        // Grid, in local snapped coordinates.
        let gridLocal = g.gridFrame.offsetBy(dx: -input.viewOrigin.x, dy: -input.viewOrigin.y)
        let gx0 = snap(gridLocal.minX, scale: s), gx1 = snap(gridLocal.maxX, scale: s)
        let gy0 = snap(gridLocal.minY, scale: s), gy1 = snap(gridLocal.maxY, scale: s)

        // Note holes (local, margin, pixel-aligned outward), only those touching the grid,
        // sorted by top edge so each row only scans nearby notes.
        let gridBounds = CGRect(x: gx0, y: gy0, width: gx1 - gx0, height: gy1 - gy0)
        var holes: [CGRect] = []
        holes.reserveCapacity(input.notes.count)
        for n in input.notes {
            let local = n.frame.standardized.offsetBy(dx: -input.viewOrigin.x, dy: -input.viewOrigin.y)
                .insetBy(dx: -noteMargin, dy: -noteMargin)
            let snapped = snapOutward(local, scale: s)
            if snapped.intersects(gridBounds) { holes.append(snapped) }
        }
        holes.sort { $0.minY < $1.minY }
        let maxHoleHeight = holes.map(\.height).max() ?? 0

        if gx1 > gx0, gy1 > gy0, let pitches = g.visiblePitches {
            for p in pitches.reversed() {   // top to bottom
                let kind = RowKind.classify(pitch: p, root: input.root, scale: input.scale)
                guard let color = rowFill(kind: kind, isBlack: isBlackKey(pitch: p), style: input.style) else { continue }
                let y0 = max(rowEdge(p, input), gy0), y1 = min(rowEdge(p - 1, input), gy1)
                guard y1 > y0 else { continue }
                let row = CGRect(x: gx0, y: y0, width: gx1 - gx0, height: y1 - y0)
                let nearby = holesIntersecting(row, holes, maxHoleHeight: maxHoleHeight)
                if nearby.isEmpty {
                    plan.add(row, color)
                } else {
                    for piece in subtract(row, holes: nearby) { plan.add(piece, color) }
                }
            }
        }

        if input.style.markKeyboard, let kb = g.keyboardFrame, kb.width > 0, kb.height > 0 {
            let kbLocal = kb.offsetBy(dx: -input.viewOrigin.x, dy: -input.viewOrigin.y)
            let kx1 = snap(kbLocal.maxX, scale: s)
            let width = snap(min(5, max(3, kbLocal.width * 0.12)), scale: s)
            let kx0 = max(kx1 - width, snap(kbLocal.minX, scale: s))
            let ky0 = snap(kbLocal.minY, scale: s), ky1 = snap(kbLocal.maxY, scale: s)
            let inset = max(1 / max(s, 1), snap(g.pitch.rowHeight * 0.18, scale: s))
            let top = g.pitch.pitch(atY: kb.minY), bottom = g.pitch.pitch(atY: kb.maxY - 0.01)
            let lo = max(0, min(top, bottom)), hi = min(127, max(top, bottom))
            if lo <= hi, kx1 > kx0 {
                for p in (lo...hi).reversed() {
                    let kind = RowKind.classify(pitch: p, root: input.root, scale: input.scale)
                    guard let color = keyboardMarker(kind: kind, isBlack: isBlackKey(pitch: p), style: input.style) else { continue }
                    let y0 = max(rowEdge(p, input) + inset, ky0), y1 = min(rowEdge(p - 1, input) - inset, ky1)
                    guard y1 > y0 else { continue }
                    plan.add(CGRect(x: kx0, y: y0, width: kx1 - kx0, height: y1 - y0), color)
                }
            }
        }
        return plan
    }

    /// Holes overlapping `row`, using the sort by minY to skip far-away notes.
    static func holesIntersecting(_ row: CGRect, _ sorted: [CGRect], maxHoleHeight: CGFloat) -> [CGRect] {
        guard !sorted.isEmpty else { return [] }
        // First hole whose minY could still reach the row: minY > row.minY - maxHoleHeight.
        let lowerBound = row.minY - maxHoleHeight
        var lo = 0, hi = sorted.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if sorted[mid].minY <= lowerBound { lo = mid + 1 } else { hi = mid }
        }
        var out: [CGRect] = []
        var i = lo
        while i < sorted.count, sorted[i].minY < row.maxY {
            if sorted[i].intersects(row) { out.append(sorted[i]) }
            i += 1
        }
        return out
    }
}
