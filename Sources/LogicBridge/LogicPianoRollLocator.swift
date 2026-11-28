import CoreGraphics
import Foundation
import PianoRollModel
import ScaleKit

/// Piano-roll heuristics for Logic Pro 12.x (derived from a real 12.4 AX dump).
///
/// Structure relied on (role-based; localised description strings are only a tie-breaker):
///
///     AXSplitGroup                                    ← "editor container"
///       [AXUnknown  (Inspector, optional)]            ← holds the Scale Quantize group
///       AXScrollArea  (keyboard)  ≥60 AXButton keys stacked vertically + scroll bar
///       AXScrollArea  (viewport)
///         AXLayoutArea  (full scrollable content; children = notes)
///         AXScrollBar ×2
///
/// Vertical mapping: the layout area spans all `keyCount` rows, top row = pitch keyCount-1, so
/// rowHeight = layout.height / keyCount, referencePitch = keyCount-1, referenceRowTopY = layout.minY.
/// Validated at locate time against the black keys' frames (white keys are not row-aligned).
public struct LogicPianoRollLocator: PianoRollLocator {
    public struct Configuration: Sendable {
        /// Max note elements read per notes refresh.
        public var maxNotes = 600
        /// Notes are re-read at most this often; in between, the last list is re-projected
        /// through the current layout-area frame (tracks scroll and zoom).
        public var notesRefreshInterval: TimeInterval = 0.5
        /// Keyboards with fewer buttons are not keyboards.
        public var minKeyCount = 60
        /// Max |black key frame − computed row| in points.
        public var blackKeyTolerance: CGFloat = 1.0
        /// Fraction of black keys that must agree with the computed rows.
        public var minBlackKeyAgreement = 0.8
        /// Keyboard must be within this many points to the left of the viewport.
        public var keyboardMaxGap: CGFloat = 8
        /// Viewports smaller than this (either dimension, after removing scroll bars) are "not visible".
        public var minVisibleSize: CGFloat = 8
        /// Bounds for scanning the tracks area (selected region / track list).
        public var tracksLimits = TracksScanLimits()
        /// Bounds for the window walk in `locate`.
        public var searchLimits = AXQueryLimits(maxDepth: 30, maxVisited: 6_000, maxChildrenPerNode: 400, timeBudget: 0.5)
        public init() {}
    }

    public var configuration: Configuration
    private let clock: () -> TimeInterval
    private let noteCache = NoteCache()

    public init(configuration: Configuration = Configuration(),
                clock: @escaping () -> TimeInterval = { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }) {
        self.configuration = configuration
        self.clock = clock
    }

    // Element roles never worth descending into while searching for the piano roll.
    static let leafRoles: Set<String> = [
        "AXButton", "AXCheckBox", "AXPopUpButton", "AXStaticText", "AXTextField", "AXTextArea", "AXSlider",
        "AXRadioButton", "AXMenuButton", "AXScrollBar", "AXValueIndicator", "AXImage", "AXDisclosureTriangle",
        "AXLayoutItem", "AXMenuBar", "AXOutline", "AXTable", "AXSplitter", "AXIncrementor",
    ]

    // MARK: locate

    public func locate<E: AXTreeReadable>(in window: E) -> LocatedPianoRoll<E>? {
        noteCache.reset()
        // 1. Every AXLayoutArea directly inside an AXScrollArea, with its ancestors.
        var candidates: [AXMatch<E>] = []
        var groupsInScrollAreas: [AXMatch<E>] = []      // tracks-area lane container candidates
        window.breadthFirst(limits: configuration.searchLimits) { el, ancestors, path in
            let role = el.role ?? ""
            if role == "AXGroup" {
                let anc = ancestors()
                if anc.last?.role == "AXScrollArea", anc.count >= 3 { groupsInScrollAreas.append(AXMatch(element: el, ancestors: anc, indexPath: path)) }
                return .descend
            }
            if role == "AXLayoutArea" {
                let anc = ancestors()
                if anc.last?.role == "AXScrollArea", anc.count >= 2 {
                    candidates.append(AXMatch(element: el, ancestors: anc, indexPath: path))
                }
                return .skipChildren      // its children are notes
            }
            return Self.leafRoles.contains(role) ? .skipChildren : .descend
        }

        // 2. Keep those with a keyboard immediately to the left of the viewport; score; pick best.
        var best: (score: Int, area: CGFloat, located: LocatedPianoRoll<E>)?
        for c in candidates {
            guard let found = evaluate(c, window: window) else { continue }
            let area = found.located.framesAtLocate["viewport"].map { $0.width * $0.height } ?? 0
            if best == nil || found.score > best!.score || (found.score == best!.score && area > best!.area) {
                best = (found.score, area, found.located)
            }
        }
        guard var located = best?.located else { return nil }
        if let tracks = Self.findTracksArea(groupsInScrollAreas) {
            located.anchors["tracksLanes"] = tracks.lanes
            if let h = tracks.headers { located.anchors["tracksHeaders"] = h }
            if let r = tracks.ruler { located.anchors["tracksRuler"] = r }
        }
        return located
    }

    /// Tracks area (main window only): an AXGroup inside an AXScrollArea whose children are all AXLayoutArea
    /// lanes; headers = group in the scroll area touching it on the left; ruler = the AXLayoutArea in the
    /// scroll area above it (same left edge) in the sibling split group. nil when hidden/absent.
    static func findTracksArea<E: AXTreeReadable>(_ groups: [AXMatch<E>]) -> (lanes: E, headers: E?, ruler: E?)? {
        for g in groups {
            let kids = g.element.children(limit: 8)
            guard !kids.isEmpty, kids.allSatisfy({ $0.role == "AXLayoutArea" }) else { continue }
            let scroll = g.ancestors[g.ancestors.count - 1]
            let split = g.ancestors[g.ancestors.count - 2]
            let outer = g.ancestors[g.ancestors.count - 3]
            guard let sf = scroll.frame else { continue }
            var headers: E?
            let leftScrolls = split.children(limit: 8).filter { $0.role == "AXScrollArea" }
            if let hs = AXGeometry.nearest(to: sf, among: leftScrolls, direction: .left, maxDistance: 8) {
                headers = hs.children(limit: 4).first { grp in
                    grp.role == "AXGroup" && grp.children(limit: 4).contains { $0.role == "AXLayoutItem" }
                }
            }
            var ruler: E?
            outer: for sib in outer.children(limit: 8) where sib.role == "AXSplitGroup" {
                for sa in sib.children(limit: 8) where sa.role == "AXScrollArea" {
                    guard let f = sa.frame, abs(f.minX - sf.minX) <= 2, f.maxY <= sf.minY + 2 else { continue }
                    ruler = sa.children(limit: 4).first { $0.role == "AXLayoutArea" }
                    if ruler != nil { break outer }
                }
            }
            return (g.element, headers, ruler)
        }
        return nil
    }

    private func evaluate<E: AXTreeReadable>(_ m: AXMatch<E>, window: E) -> (score: Int, located: LocatedPianoRoll<E>)? {
        let layout = m.element
        let viewport = m.ancestors[m.ancestors.count - 1]
        let container = m.ancestors[m.ancestors.count - 2]
        guard let layoutFrame = layout.frame, layoutFrame.height > 0, let viewportFrame = viewport.frame else { return nil }

        // Keyboard: sibling scroll area nearest on the left, touching the viewport.
        let siblings = container.children(limit: 16)
        let scrollSiblings = siblings.filter { $0.role == "AXScrollArea" }
        guard let keyboard = AXGeometry.nearest(to: viewportFrame, among: scrollSiblings, direction: .left,
                                                maxDistance: configuration.keyboardMaxGap) else { return nil }
        let keyButtons = keyboard.children(limit: 400).filter { $0.role == "AXButton" }
        guard keyButtons.count >= configuration.minKeyCount else { return nil }
        let keyFrames = keyButtons.compactMap(\.frame)
        guard keyFrames.count == keyButtons.count,
              let model = Self.analyzeKeyboard(keyFrames: keyFrames, layoutFrame: layoutFrame, configuration: configuration)
        else { return nil }

        let scrollBars = viewport.children(limit: 16).filter { $0.role == "AXScrollBar" }
        let scale = findScaleControls(in: container, excluding: [viewportFrame, keyboard.frame].compactMap { $0 })
        let ruler = findRuler(ancestors: m.ancestors, viewportFrame: viewportFrame)

        var score = 10
        if layout.textContains("Piano Roll") { score += 1 }
        if keyboard.textContains("keyboard") { score += 1 }

        var frames: [String: CGRect] = ["grid": layoutFrame, "viewport": viewportFrame]
        if let f = keyboard.frame { frames["keyboard"] = f }
        if let f = window.frame { frames["window"] = f }
        var anchors: [String: E] = [:]
        if let ruler { anchors["ruler"] = ruler; if let f = ruler.frame { frames["ruler"] = f } }

        let notes = layout.children(limit: configuration.maxNotes)
        return (score, LocatedPianoRoll(
            window: window, grid: layout, viewport: viewport, keyboard: keyboard, noteContainer: layout, notes: notes,
            scaleQuantize: scale, scrollBars: scrollBars, anchors: anchors, framesAtLocate: frames,
            metrics: ["keyCount": Double(model.keyCount), "blackKeysAgreeing": Double(model.blackKeysAgreeing)]))
    }

    // MARK: keyboard validation (pure)

    public struct KeyboardModel: Equatable, Sendable {
        public var keyCount: Int
        public var blackKeysChecked: Int
        public var blackKeysAgreeing: Int
        public var pitch: PitchMapping
    }

    /// Validates that `keyFrames` (any order) form a vertical keyboard whose black keys line up with
    /// rows of height `layoutFrame.height / count`, top row = pitch count-1. nil = don't trust it.
    public static func analyzeKeyboard(keyFrames: [CGRect], layoutFrame: CGRect,
                                       configuration: Configuration = Configuration()) -> KeyboardModel? {
        let n = keyFrames.count
        guard n >= configuration.minKeyCount, n <= 128, layoutFrame.height > 0 else { return nil }
        // Stacked vertically: common left edge, spread over a tall range.
        let xs = keyFrames.map(\.minX).sorted()
        guard xs.last! - xs.first! <= 3 else { return nil }
        let span = (keyFrames.map(\.maxY).max()! - keyFrames.map(\.minY).min()!)
        guard span >= CGFloat(n) * 2 else { return nil }

        let maxW = keyFrames.map(\.width).max()!
        let narrow = keyFrames.filter { $0.width < maxW * 0.8 }
        let blackPitches = (0..<n).filter { PitchClass.isBlackKey(pitch: $0) }
        guard !narrow.isEmpty, narrow.count == blackPitches.count else { return nil }

        let rowHeight = layoutFrame.height / CGFloat(n)
        let mapping = PitchMapping(rowHeight: rowHeight, referencePitch: n - 1, referenceRowTopY: layoutFrame.minY)
        let bottomUp = narrow.sorted { $0.midY > $1.midY }    // lowest pitch first
        let tol = configuration.blackKeyTolerance
        let agree = zip(bottomUp, blackPitches).filter { f, p in
            abs(f.minY - mapping.rowTopY(forPitch: p)) <= tol && abs(f.height - rowHeight) <= tol
        }.count
        guard agree >= 1, Double(agree) / Double(blackPitches.count) >= configuration.minBlackKeyAgreement else { return nil }
        return KeyboardModel(keyCount: n, blackKeysChecked: blackPitches.count, blackKeysAgreeing: agree, pitch: mapping)
    }

    // MARK: Scale Quantize

    /// A group (inside the editor container, outside viewport/keyboard) whose direct children include
    /// exactly two pop-ups and at least one checkbox. Left pop-up = root (or "Off"), right = scale.
    private func findScaleControls<E: AXTreeReadable>(in container: E, excluding: [CGRect]) -> ScaleQuantizeControls<E>? {
        var result: ScaleQuantizeControls<E>?
        let limits = AXQueryLimits(maxDepth: 8, maxVisited: 1_500, maxChildrenPerNode: 60, timeBudget: 0.2)
        container.breadthFirst(limits: limits) { el, _, _ in
            let role = el.role ?? ""
            if role == "AXScrollArea", let f = el.frame, excluding.contains(f) { return .skipChildren }
            if Self.leafRoles.contains(role) || role == "AXLayoutArea" { return .skipChildren }
            guard role == "AXGroup" else { return .descend }
            let kids = el.children(limit: 30)
            let roles = kids.map { $0.role ?? "" }
            let popups = zip(kids, roles).filter { $0.1 == "AXPopUpButton" }.map(\.0)
            guard popups.count == 2, roles.contains("AXCheckBox") else { return .descend }
            let ordered = popups.sorted { ($0.frame?.minX ?? 0) < ($1.frame?.minX ?? 0) }
            result = ScaleQuantizeControls(enabledControl: nil, rootControl: ordered[0], scaleControl: ordered[1])
            return .stop
        }
        return result
    }

    /// Time ruler for a future `TimeMapping`: the scroll area horizontally aligned with the viewport in
    /// the split group just above the editor container. Optional; nil is fine.
    private func findRuler<E: AXTreeReadable>(ancestors: [E], viewportFrame: CGRect) -> E? {
        guard ancestors.count >= 3 else { return nil }
        let outer = ancestors[ancestors.count - 3]
        for sib in outer.children(limit: 8) where sib.role == "AXSplitGroup" {
            for sa in sib.children(limit: 8) where sa.role == "AXScrollArea" {
                guard let f = sa.frame, abs(f.minX - viewportFrame.minX) <= 2, f.maxY <= viewportFrame.minY + 2 else { continue }
                return sa.children(limit: 4).first { $0.role != "AXScrollBar" } ?? sa
            }
        }
        return nil
    }

    // MARK: read (cheap)

    public func read<E: AXTreeReadable>(_ l: LocatedPianoRoll<E>) throws -> PianoRollReading {
        guard let layout = l.grid.frame, layout.height > 0, layout.width > 0,
              let viewport = l.viewport?.frame,
              let keyCount = l.metrics["keyCount"].map(Int.init), keyCount > 0
        else { throw PianoRollReadError.stale }

        let grid = Self.gridFrame(viewport: viewport, scrollBars: l.scrollBars.compactMap(\.frame), layout: layout)
        let pitch = PitchMapping(rowHeight: layout.height / CGFloat(keyCount), referencePitch: keyCount - 1,
                                 referenceRowTopY: layout.minY)
        let keyboard = l.keyboard?.frame.map { CGRect(x: $0.minX, y: grid.minY, width: $0.width, height: grid.height) }
        let geometry = PianoRollGeometry(gridFrame: grid, keyboardFrame: keyboard, pitch: pitch,
                                         time: timeMapping(l, layout: layout), contentFrame: Self.timelineFrame(layout: layout))
        let visible = grid.width >= configuration.minVisibleSize && grid.height >= configuration.minVisibleSize
        let notes = visible ? notes(l, layout: layout, grid: grid, pitch: pitch) : []
        return PianoRollReading(geometry: geometry, notes: notes,
                                scale: Self.scaleSetting(root: l.scaleQuantize?.rootControl?.stringValue,
                                                         scale: l.scaleQuantize?.scaleControl?.stringValue,
                                                         hasControls: l.scaleQuantize?.rootControl != nil),
                                isVisible: visible, editing: editing(l, layout: Self.timelineFrame(layout: layout)))
    }

    /// Logic pads the piano-roll layout area by a fixed 9 pt on each side of the musical timeline (the ruler's
    /// Start/End markers sit exactly there), independent of zoom. Measured on Logic 12.4 at three zoom levels.
    public static let timelineInset: CGFloat = 9

    /// The part of the layout area that spans the project timeline: unit x 0 = project start, 1 = project end.
    /// Fractions of this frame are invariant under scroll and zoom; fractions of the raw layout area are not.
    public static func timelineFrame(layout: CGRect) -> CGRect {
        guard layout.width > 4 * timelineInset else { return layout }
        return CGRect(x: layout.minX + timelineInset, y: layout.minY, width: layout.width - 2 * timelineInset, height: layout.height)
    }

    public func hostStructureDidChange() { noteCache.dirty = true }

    /// Editing context, refreshed at the notes cadence (or right after a structure notification).
    private func editing<E: AXTreeReadable>(_ l: LocatedPianoRoll<E>, layout: CGRect) -> EditingContext? {
        let now = clock()
        if noteCache.editingValid && !noteCache.editingDirty && now - noteCache.lastEditingRead < configuration.notesRefreshInterval {
            return noteCache.editing
        }
        noteCache.lastEditingRead = now
        noteCache.editingDirty = false
        noteCache.editingValid = true
        if let reader = LogicTracksReader(located: l, limits: configuration.tracksLimits, clock: clock) {
            noteCache.editing = reader.editingContext(pianoContent: layout)
        } else {
            // Tracks area hidden/absent (e.g. separate Piano Roll window): only the timeline token is known.
            let token = l.anchors["ruler"].flatMap { LogicTracksReader<E>.markers(in: $0, content: layout) }?.endValue
            noteCache.editing = token.map { EditingContext(timelineToken: $0) }
        }
        return noteCache.editing
    }

    /// Viewport minus its scroll-bar strips (a bar is horizontal if w > h), intersected with the content.
    public static func gridFrame(viewport: CGRect, scrollBars: [CGRect], layout: CGRect) -> CGRect {
        var g = viewport
        for sb in scrollBars where sb.width > 0 && sb.height > 0 && sb.intersects(viewport) {
            if sb.width > sb.height {
                if sb.midY > g.midY { g.size.height = max(0, min(g.maxY, sb.minY) - g.minY) }
                else { let top = max(g.minY, sb.maxY); g.size.height = max(0, g.maxY - top); g.origin.y = top }
            } else {
                if sb.midX > g.midX { g.size.width = max(0, min(g.maxX, sb.minX) - g.minX) }
                else { let left = max(g.minX, sb.maxX); g.size.width = max(0, g.maxX - left); g.origin.x = left }
            }
        }
        let r = g.intersection(layout)
        return r.isNull ? CGRect(origin: viewport.origin, size: .zero) : r
    }

    public static func scaleSetting(root: String?, scale: String?, hasControls: Bool) -> LogicScaleSetting? {
        guard hasControls, root != nil || scale != nil else { return nil }
        let pc = root.flatMap(PitchClass.parse)
        return LogicScaleSetting(isOn: pc != nil, rootPitchClass: pc, displayedScaleName: scale)
    }

    /// Horizontal mapping hook. Not implemented yet; could derive from `l.anchors["ruler"]` (bar labels / markers) and `layout.minX`.
    func timeMapping<E: AXTreeReadable>(_ l: LocatedPianoRoll<E>, layout: CGRect) -> TimeMapping? { nil }

    // MARK: notes

    private func notes<E: AXTreeReadable>(_ l: LocatedPianoRoll<E>, layout: CGRect, grid: CGRect, pitch: PitchMapping) -> [NoteRect] {
        let now = clock()
        if now - noteCache.lastRead >= configuration.notesRefreshInterval || noteCache.layout == nil || noteCache.dirty {
            // One batched read per note (role + frame). Notes are AXLayoutItem children of the layout area;
            // pitch always comes from the row, never from the (localised) description.
            let kids = l.noteContainer?.children(limit: configuration.maxNotes) ?? []
            noteCache.frames = kids.compactMap { k in
                let f = k.readFields(includeExtra: false)
                guard f.role == "AXLayoutItem", let r = f.frame, r.width > 0, r.height > 0 else { return nil }
                return r
            }
            noteCache.layout = layout
            noteCache.lastRead = now
            noteCache.dirty = false
            noteCache.editingDirty = true
        }
        guard let old = noteCache.layout else { return [] }
        return noteCache.frames.compactMap { f in
            let r = Self.reproject(f, from: old, to: layout)
            guard r.intersects(grid) else { return nil }
            return NoteRect(pitch: pitch.pitch(atY: r.midY), frame: r)
        }
    }

    /// Maps a frame inside `old` content to where it is inside `new` content (scroll + zoom).
    public static func reproject(_ f: CGRect, from old: CGRect, to new: CGRect) -> CGRect {
        guard old != new, old.width > 0, old.height > 0 else { return f }
        let sx = new.width / old.width, sy = new.height / old.height
        return CGRect(x: new.minX + (f.minX - old.minX) * sx, y: new.minY + (f.minY - old.minY) * sy,
                      width: f.width * sx, height: f.height * sy)
    }
}

/// Mutable note cache shared by copies of the (value-type) locator. Main-thread only.
final class NoteCache {
    var frames: [CGRect] = []
    var layout: CGRect?
    var lastRead: TimeInterval = -.infinity
    /// Set by structure notifications: re-read notes and editing on the next `read`.
    var dirty = false
    var editing: EditingContext?
    var editingValid = false
    var editingDirty = false
    var lastEditingRead: TimeInterval = -.infinity
    func reset() {
        frames = []; layout = nil; lastRead = -.infinity; dirty = false
        editing = nil; editingValid = false; editingDirty = false; lastEditingRead = -.infinity
    }
}
