import CoreGraphics
import Foundation

/// Bounds for tree searches. Live trees can be huge; every search is bounded.
public struct AXQueryLimits: Sendable {
    /// Max depth below the start element (start = 0; its children = 1).
    public var maxDepth: Int
    /// Max elements visited (children read), across the whole search.
    public var maxVisited: Int
    /// Children fetched per element.
    public var maxChildrenPerNode: Int
    /// Wall-clock budget in seconds; nil = unlimited.
    public var timeBudget: TimeInterval?

    public init(maxDepth: Int = 32, maxVisited: Int = 10_000, maxChildrenPerNode: Int = 1_000, timeBudget: TimeInterval? = nil) {
        self.maxDepth = maxDepth; self.maxVisited = maxVisited
        self.maxChildrenPerNode = maxChildrenPerNode; self.timeBudget = timeBudget
    }

    public static let `default` = AXQueryLimits()
}

/// A search hit with its location in the tree.
public struct AXMatch<Element: AXTreeReadable> {
    public var element: Element
    /// From the search root (first) down to the direct parent (last). Empty when `element` is the root.
    public var ancestors: [Element]
    /// Child indices from the search root.
    public var indexPath: [Int]
    public var depth: Int { indexPath.count }
    public var parent: Element? { ancestors.last }
    public var indexInParent: Int? { indexPath.last }

    /// Sibling nearest to this element in `direction` (frames read from the parent's children).
    public func nearestSibling(_ direction: AXDirection, maxDistance: CGFloat = .infinity,
                               where predicate: (Element) -> Bool = { _ in true }) -> Element? {
        guard let parent, let me = indexInParent, let ref = element.frame else { return nil }
        let sibs = parent.children.enumerated().filter { $0.offset != me }.map(\.element)
        return AXGeometry.nearest(to: ref, among: sibs, direction: direction, maxDistance: maxDistance, where: predicate)
    }
}

/// What to do after visiting an element in `breadthFirst`.
public enum AXVisitDecision: Sendable {
    /// Keep going and descend into this element.
    case descend
    /// Keep going but don't look inside this element.
    case skipChildren
    /// End the search.
    case stop
}

extension AXTreeReadable {
    /// Breadth-first traversal of descendants (the receiver itself is not visited).
    /// Returns false if the traversal was cut short by limits (not by `.stop`).
    @discardableResult
    public func breadthFirst(limits: AXQueryLimits = .default, clock: () -> UInt64 = AXCapture.monotonicNanoseconds,
                             visit: (_ element: Self, _ ancestors: () -> [Self], _ indexPath: [Int]) -> AXVisitDecision) -> Bool {
        // Flat storage so each visited node can reconstruct its ancestor chain lazily.
        typealias Entry = BFSEntry<Self>
        var entries: [Entry] = [Entry(element: self, parent: -1, indexInParent: -1, depth: 0)]
        var head = 0
        var visited = 0
        let deadline = limits.timeBudget.map { clock() &+ UInt64(max(0, $0) * 1e9) }

        func chain(_ i: Int) -> (ancestors: [Self], path: [Int]) {
            var anc: [Self] = [], path: [Int] = []
            var j = i
            while j > 0 { path.append(entries[j].indexInParent); j = entries[j].parent; anc.append(entries[j].element) }
            return (anc.reversed(), path.reversed())
        }

        while head < entries.count {
            let cur = head
            head += 1
            let e = entries[cur]
            if e.depth >= limits.maxDepth { continue }
            if let d = deadline, clock() >= d { return false }
            let kids = e.element.children(limit: limits.maxChildrenPerNode)
            for (i, kid) in kids.enumerated() {
                if visited >= limits.maxVisited { return false }
                visited += 1
                let idx = entries.count
                entries.append(Entry(element: kid, parent: cur, indexInParent: i, depth: e.depth + 1))
                let path = chain(idx).path
                switch visit(kid, { chain(idx).ancestors }, path) {
                case .descend: break
                case .skipChildren: entries[idx].depth = Int.max   // never expanded
                case .stop: return true
                }
            }
        }
        return true
    }

    /// All descendants matching `predicate`, breadth-first, at most `maxResults`, with their paths.
    public func matches(limits: AXQueryLimits = .default, maxResults: Int = .max,
                        descendInto: (Self) -> Bool = { _ in true },
                        where predicate: (Self) -> Bool) -> [AXMatch<Self>] {
        var out: [AXMatch<Self>] = []
        guard maxResults > 0 else { return out }
        breadthFirst(limits: limits) { el, ancestors, path in
            if predicate(el) {
                out.append(AXMatch(element: el, ancestors: ancestors(), indexPath: path))
                if out.count >= maxResults { return .stop }
            }
            return descendInto(el) ? .descend : .skipChildren
        }
        return out
    }

    public func descendants(limits: AXQueryLimits = .default, maxResults: Int = .max,
                            descendInto: (Self) -> Bool = { _ in true },
                            where predicate: (Self) -> Bool) -> [Self] {
        matches(limits: limits, maxResults: maxResults, descendInto: descendInto, where: predicate).map(\.element)
    }

    public func firstDescendant(limits: AXQueryLimits = .default, descendInto: (Self) -> Bool = { _ in true },
                                where predicate: (Self) -> Bool) -> Self? {
        matches(limits: limits, maxResults: 1, descendInto: descendInto, where: predicate).first?.element
    }

    public func firstMatch(limits: AXQueryLimits = .default, descendInto: (Self) -> Bool = { _ in true },
                           where predicate: (Self) -> Bool) -> AXMatch<Self>? {
        matches(limits: limits, maxResults: 1, descendInto: descendInto, where: predicate).first
    }

    /// Direct children matching a predicate (one level, bounded).
    public func children(limit: Int = .max, where predicate: (Self) -> Bool) -> [Self] {
        children(limit: limit).filter(predicate)
    }
}

// MARK: - Predicates

/// Small composable predicate builders for locators.
public enum AXPredicate {
    public static func role<E: AXTreeReadable>(_ role: String, subrole: String? = nil) -> (E) -> Bool {
        { e in e.role == role && (subrole == nil || e.subrole == subrole) }
    }
    public static func identifier<E: AXTreeReadable>(_ id: String) -> (E) -> Bool { { $0.identifier == id } }
    public static func text<E: AXTreeReadable>(contains s: String) -> (E) -> Bool { { $0.textContains(s) } }
    public static func minSize<E: AXTreeReadable>(width: CGFloat, height: CGFloat) -> (E) -> Bool {
        { e in guard let f = e.frame else { return false }; return f.width >= width && f.height >= height }
    }
    public static func all<E>(_ ps: [(E) -> Bool]) -> (E) -> Bool { { e in ps.allSatisfy { $0(e) } } }
    public static func any<E>(_ ps: [(E) -> Bool]) -> (E) -> Bool { { e in ps.contains { $0(e) } } }
}

// MARK: - Geometry

public enum AXDirection: String, Sendable, CaseIterable {
    case left, right, above, below, any
}

/// Geometric helpers in global top-left coordinates (y grows downward).
public enum AXGeometry {
    /// Gap from `ref` to `candidate` along `direction`; nil if the candidate is not on that side
    /// (or, with `requireOverlap`, doesn't overlap on the perpendicular axis).
    /// `.any` returns the Euclidean edge-to-edge distance (0 if they intersect).
    public static func gap(from ref: CGRect, to c: CGRect, direction: AXDirection,
                           requireOverlap: Bool = true, tolerance: CGFloat = 0.5) -> CGFloat? {
        let hOverlap = min(ref.maxX, c.maxX) - max(ref.minX, c.minX)
        let vOverlap = min(ref.maxY, c.maxY) - max(ref.minY, c.minY)
        switch direction {
        case .left:
            guard c.maxX <= ref.minX + tolerance, !requireOverlap || vOverlap > 0 else { return nil }
            return max(0, ref.minX - c.maxX)
        case .right:
            guard c.minX >= ref.maxX - tolerance, !requireOverlap || vOverlap > 0 else { return nil }
            return max(0, c.minX - ref.maxX)
        case .above:
            guard c.maxY <= ref.minY + tolerance, !requireOverlap || hOverlap > 0 else { return nil }
            return max(0, ref.minY - c.maxY)
        case .below:
            guard c.minY >= ref.maxY - tolerance, !requireOverlap || hOverlap > 0 else { return nil }
            return max(0, c.minY - ref.maxY)
        case .any:
            let dx = max(0, max(ref.minX - c.maxX, c.minX - ref.maxX))
            let dy = max(0, max(ref.minY - c.maxY, c.minY - ref.maxY))
            return (dx * dx + dy * dy).squareRoot()
        }
    }

    /// Candidate nearest to `ref` in `direction`; ties broken by larger perpendicular overlap.
    public static func nearest<E: AXTreeReadable>(to ref: CGRect, among candidates: [E], direction: AXDirection,
                                                  requireOverlap: Bool = true, maxDistance: CGFloat = .infinity,
                                                  where predicate: (E) -> Bool = { _ in true }) -> E? {
        var best: (e: E, gap: CGFloat, overlap: CGFloat)?
        for c in candidates {
            guard let f = c.frame, predicate(c),
                  let g = gap(from: ref, to: f, direction: direction, requireOverlap: requireOverlap), g <= maxDistance
            else { continue }
            let overlap: CGFloat
            switch direction {
            case .left, .right: overlap = min(ref.maxY, f.maxY) - max(ref.minY, f.minY)
            case .above, .below: overlap = min(ref.maxX, f.maxX) - max(ref.minX, f.minX)
            case .any: overlap = 0
            }
            if best == nil || g < best!.gap || (g == best!.gap && overlap > best!.overlap) { best = (c, g, overlap) }
        }
        return best?.e
    }
}

private struct BFSEntry<E> { var element: E; var parent: Int; var indexInParent: Int; var depth: Int }
