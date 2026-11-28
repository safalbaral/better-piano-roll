import CoreGraphics
import Foundation
import PianoRollModel

/// One track as listed in Logic's tracks area (read-only info for the app's UI).
public struct TrackInfo: Equatable, Sendable {
    /// Number as shown by Logic ("Track 3 …" → 3); nil if not parseable.
    public var number: Int?
    public var name: String?
    public var isSelected: Bool
    public init(number: Int?, name: String?, isSelected: Bool) { self.number = number; self.name = name; self.isSelected = isSelected }
}

/// Parses track descriptions like `Track 1 “Inst 1”` without relying on the English word.
public enum TrackDescription {
    /// Opening → closing quote pairs used across locales.
    static let quotePairs: [Character: Set<Character>] = [
        "“": ["”"], "„": ["“", "”"], "‚": ["‘", "’"], "‘": ["’"], "«": ["»"], "»": ["«"], "‹": ["›"],
        "「": ["」"], "『": ["』"], "\"": ["\""], "”": ["”"],
    ]
    static let closingQuotes: Set<Character> = Set(quotePairs.values.flatMap { $0 })

    /// number = first integer before the name part; name = text inside the outermost quotes ending at the
    /// last closing quote, or, without
    /// quotes, the description minus a leading "word number" prefix (nil if nothing remains).
    public static func parse(_ text: String?) -> (number: Int?, name: String?) {
        guard let text, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return (nil, nil) }
        let chars = Array(text)
        // Outermost quoted part: the last closing quote, and the FIRST opening quote that pairs with it.
        // For a single pair this is "the last pair"; for names that
        // themselves contain quotes it keeps them (`Track 7 “say “hi””` → `say “hi”`).
        if let close = chars.lastIndex(where: { closingQuotes.contains($0) }) {
            if let open = (0..<close).first(where: { quotePairs[chars[$0]]?.contains(chars[close]) ?? false }) {
                let name = String(chars[(open + 1)..<close]).trimmingCharacters(in: .whitespaces)
                return (firstInteger(in: String(chars[..<open])), name.isEmpty ? nil : name)
            }
        }
        // No quotes: strip a leading "word number".
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if let m = trimmed.range(of: #"^\S+\s+(\d+)\s*"#, options: .regularExpression) {
            let number = firstInteger(in: String(trimmed[m]))
            let rest = String(trimmed[m.upperBound...]).trimmingCharacters(in: .whitespaces)
            return (number, rest.isEmpty ? nil : rest)
        }
        return (nil, trimmed)
    }

    static func firstInteger(in s: String) -> Int? {
        guard let r = s.range(of: #"\d+"#, options: .regularExpression) else { return nil }
        return Int(s[r])
    }
}

/// Bounds for scanning the tracks area. Past a cap, scanning stops: regions beyond `maxRegionsPerLane`
/// or lanes beyond `maxLanes` are not considered (an open region there yields trackName/regionName nil,
/// or the header fallback), and the time budget ends the scan the same way.
public struct TracksScanLimits: Sendable {
    public var maxLanes = 200
    public var maxRegionsPerLane = 300
    public var timeBudget: TimeInterval = 0.03
    public init() {}
}

/// Read-only view over the tracks-area elements recorded by `LogicPianoRollLocator.locate`
/// (anchors "tracksLanes", "tracksHeaders", "tracksRuler", "ruler").
public struct LogicTracksReader<E: AXTreeReadable> {
    public let lanesGroup: E
    public let headerGroup: E?
    public let tracksRuler: E?
    public let pianoRuler: E?
    public var limits: TracksScanLimits
    let clock: () -> TimeInterval

    public init?(located: LocatedPianoRoll<E>, limits: TracksScanLimits = TracksScanLimits(),
                 clock: @escaping () -> TimeInterval = { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }) {
        guard let lanes = located.anchors["tracksLanes"] else { return nil }
        lanesGroup = lanes
        headerGroup = located.anchors["tracksHeaders"]
        tracksRuler = located.anchors["tracksRuler"]
        pianoRuler = located.anchors["ruler"]
        self.limits = limits
        self.clock = clock
    }

    public struct Lane {
        public var element: E
        public var frame: CGRect?
        public var number: Int?
        public var name: String?
    }

    struct Header { var element: E; var frame: CGRect?; var number: Int?; var name: String? }

    func headers() -> [Header] {
        guard let hg = headerGroup else { return [] }
        return hg.children(limit: limits.maxLanes).filter { $0.role == "AXLayoutItem" }.map { h in
            let p = TrackDescription.parse(h.axDescription)
            return Header(element: h, frame: h.frame, number: p.number, name: p.name)
        }
    }

    /// Lanes with parsed number/name (from the lane's description, else from the header on the same row).
    public func lanes() -> [Lane] {
        let hs = headers()
        return lanesGroup.children(limit: limits.maxLanes).filter { $0.role == "AXLayoutArea" }.map { l in
            let f = l.frame
            var p = TrackDescription.parse(l.axDescription)
            if p.number == nil && p.name == nil, let f,
               let h = hs.first(where: { $0.frame.map { abs($0.minY - f.minY) <= 1 } ?? false }) {
                p = (h.number, h.name)
            }
            return Lane(element: l, frame: f, number: p.number, name: p.name)
        }
    }

    /// Tracks for the app's UI: headers if present (selection = AXSelected, else the focus radio button),
    /// otherwise lanes that carry a description.
    public func trackInfos() -> [TrackInfo] {
        let hs = headers()
        if !hs.isEmpty {
            let selected = selectedHeaderIndex(hs)
            return hs.enumerated().map { TrackInfo(number: $0.element.number, name: $0.element.name, isSelected: $0.offset == selected) }
        }
        return lanes().filter { $0.number != nil || $0.name != nil }.map { TrackInfo(number: $0.number, name: $0.name, isSelected: false) }
    }

    /// The single selected header: AXSelected == true, else (no AXSelected anywhere) the header whose
    /// radio button child has value 1 ("has focus"). nil if none or ambiguous.
    func selectedHeaderIndex(_ hs: [Header]) -> Int? {
        let bySelected = hs.indices.filter { hs[$0].element.isSelectedFlag }
        if bySelected.count == 1 { return bySelected[0] }
        if !bySelected.isEmpty { return nil }
        let deadline = clock() + limits.timeBudget
        var focused: [Int] = []
        for i in hs.indices {
            if clock() > deadline { break }
            if hs[i].element.children(limit: 4).contains(where: { $0.role == "AXRadioButton" && $0.stringValue == "1" }) { focused.append(i) }
        }
        return focused.count == 1 ? focused[0] : nil
    }

    // MARK: Editing context

    /// Selected regions (role AXLayoutItem) per lane, bounded by `limits`. `complete` false if a cap/budget hit.
    func selectedRegions(_ lanes: [Lane]) -> (hits: [(lane: Int, region: E)], complete: Bool) {
        let deadline = clock() + limits.timeBudget
        var hits: [(Int, E)] = []
        var complete = lanes.count < limits.maxLanes
        for (i, lane) in lanes.enumerated() {
            if clock() > deadline { complete = false; break }
            let sel: [E]
            if let direct = lane.element.selectedChildren(limit: limits.maxRegionsPerLane) {
                sel = direct
            } else {
                let kids = lane.element.children(limit: limits.maxRegionsPerLane)
                if kids.count >= limits.maxRegionsPerLane { complete = false }
                sel = kids.filter { $0.isSelectedFlag }
            }
            hits += sel.filter { $0.role == "AXLayoutItem" }.map { (i, $0) }
        }
        return (hits, complete)
    }

    /// Track/region open in the piano roll.
    ///  - exactly one selected region → its lane's track + the region's name (+ unit range when the rulers allow);
    ///  - several selected regions on one lane → that track, regionName nil; across lanes → track nil too;
    ///  - no selected region → the selected/focused track header (Logic's piano roll follows it), regionName nil.
    public func editingContext(pianoContent: CGRect?) -> EditingContext {
        let ls = lanes()
        let (hits, _) = selectedRegions(ls)
        var ctx = EditingContext(timelineToken: pianoContent.flatMap { timelineToken(pianoContent: $0) })
        let laneSet = Set(hits.map(\.lane))
        if laneSet.count == 1, let li = laneSet.first {
            ctx.trackName = ls[li].name
            ctx.trackNumber = ls[li].number
            if hits.count == 1 {
                let region = hits[0].region
                ctx.regionName = region.axDescription
                if let c = pianoContent, let rf = region.frame { ctx.regionUnitRange = unitRange(ofTracksFrame: rf, pianoContent: c) }
            }
        } else if hits.isEmpty {
            let hs = headers()
            if let i = selectedHeaderIndex(hs) { ctx.trackName = hs[i].name; ctx.trackNumber = hs[i].number }
        }
        return ctx
    }

    // MARK: Timeline mapping (Start/End markers of both rulers mark the same musical positions)

    /// Start position = Start Marker's right edge, end = End Marker's left edge; the End Marker's value string.
    /// Markers = leftmost/rightmost AXValueIndicator children; both must sit at the content's edges (±20 pt).
    public static func markers(in ruler: E, content: CGRect) -> (start: CGFloat, end: CGFloat, endValue: String?)? {
        let inds = ruler.children(limit: 16).filter { $0.role == "AXValueIndicator" }.compactMap { e in e.frame.map { (e, $0) } }
        guard let s = inds.min(by: { $0.1.minX < $1.1.minX }), let e = inds.max(by: { $0.1.minX < $1.1.minX }),
              e.1.minX - s.1.maxX > 1,
              abs(s.1.minX - content.minX) <= 20, abs(e.1.maxX - content.maxX) <= 20 else { return nil }
        return (s.1.maxX, e.1.minX, e.0.stringValue)
    }

    public func timelineToken(pianoContent: CGRect) -> String? {
        pianoRuler.flatMap { Self.markers(in: $0, content: pianoContent) }?.endValue
    }

    /// Converts a tracks-area frame (e.g. a region) to piano-roll content units (`PianoRollGeometry.unitX`).
    public func unitRange(ofTracksFrame f: CGRect, pianoContent c: CGRect) -> ClosedRange<Double>? {
        guard c.width > 0, let tr = tracksRuler, let lf = lanesGroup.frame, let pr = pianoRuler,
              let t = Self.markers(in: tr, content: lf), let p = Self.markers(in: pr, content: c) else { return nil }
        func unit(_ x: CGFloat) -> Double {
            let frac = (x - t.start) / (t.end - t.start)
            return Double((p.start + frac * (p.end - p.start) - c.minX) / c.width)
        }
        let a = unit(f.minX), b = unit(f.maxX)
        return min(a, b)...max(a, b)
    }

    // MARK: Region lookup (for HostActions)

    /// The region element identified unambiguously by track number, optional name and optional unit position.
    public func findRegion(trackNumber: Int, regionName: String?, nearUnitX: Double?, pianoContent: CGRect?) -> E? {
        let matchingLanes = lanes().filter { $0.number == trackNumber }
        guard matchingLanes.count == 1 else { return nil }
        var regions = matchingLanes[0].element.children(limit: limits.maxRegionsPerLane).filter { $0.role == "AXLayoutItem" }
        if let n = regionName { regions = regions.filter { $0.axDescription == n } }
        if let u = nearUnitX, regions.count > 1 {
            guard let c = pianoContent else { return nil }
            regions = regions.filter { r in
                guard let f = r.frame, let range = unitRange(ofTracksFrame: f, pianoContent: c) else { return false }
                return range.contains(u)
            }
        }
        return regions.count == 1 ? regions[0] : nil
    }
}
