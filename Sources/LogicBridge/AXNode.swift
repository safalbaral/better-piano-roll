import CoreGraphics
import Foundation

/// Why a node's children were not (all) captured.
public enum AXTruncationReason: String, Codable, Sendable, CaseIterable, Comparable {
    case depthLimit, childLimit, nodeLimit, timeBudget, skippedRole, hostUnresponsive, notTrusted

    public static func < (a: Self, b: Self) -> Bool {
        allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
    }
}

/// A plain, Codable snapshot of an accessibility subtree.
public struct AXNode: Equatable, Codable, Sendable {
    public var role: String?
    public var subrole: String?
    public var roleDescription: String?
    public var title: String?
    /// `AXDescription` (JSON key "description").
    public var axDescription: String?
    /// `AXValue` as a string.
    public var value: String?
    public var identifier: String?
    /// Global screen frame, top-left origin.
    public var frame: CGRect?
    /// True number of children in the host (nil = unknown, e.g. capture aborted before asking).
    public var childCount: Int?
    /// Captured children (possibly fewer than `childCount`).
    public var children: [AXNode]
    /// Why `children.count < childCount`, if it is.
    public var truncation: AXTruncationReason?
    /// Other simple-valued attributes (captured with `includeExtraAttributes`).
    public var attributes: [String: String]?
    public var actions: [String]?
    public var parameterizedAttributes: [String]?
    /// Read error for this element ("elementGone", "hostUnresponsive", …).
    public var error: String?

    public init(role: String? = nil, subrole: String? = nil, roleDescription: String? = nil, title: String? = nil,
                axDescription: String? = nil, value: String? = nil, identifier: String? = nil, frame: CGRect? = nil,
                childCount: Int? = nil, children: [AXNode] = [], truncation: AXTruncationReason? = nil,
                attributes: [String: String]? = nil, actions: [String]? = nil, parameterizedAttributes: [String]? = nil,
                error: String? = nil) {
        self.role = role; self.subrole = subrole; self.roleDescription = roleDescription; self.title = title
        self.axDescription = axDescription; self.value = value; self.identifier = identifier; self.frame = frame
        self.childCount = childCount; self.children = children; self.truncation = truncation
        self.attributes = attributes; self.actions = actions; self.parameterizedAttributes = parameterizedAttributes
        self.error = error
    }

    public init(fields f: AXNodeFields, childCount: Int? = nil, children: [AXNode] = [], truncation: AXTruncationReason? = nil) {
        self.init(role: f.role, subrole: f.subrole, roleDescription: f.roleDescription, title: f.title,
                  axDescription: f.axDescription, value: f.value, identifier: f.identifier, frame: f.frame,
                  childCount: childCount, children: children, truncation: truncation, attributes: f.attributes,
                  actions: f.actions, parameterizedAttributes: f.parameterizedAttributes, error: f.error?.description)
    }

    /// Number of children known to exist but not captured.
    public var omittedChildCount: Int { max(0, (childCount ?? children.count) - children.count) }

    /// Total nodes in this subtree including self.
    public var subtreeNodeCount: Int { 1 + children.reduce(0) { $0 + $1.subtreeNodeCount } }

    /// Depth-first walk (pre-order); `visit` receives the node and its index path from self.
    public func forEach(_ visit: (AXNode, [Int]) -> Void) {
        func go(_ n: AXNode, _ path: [Int]) {
            visit(n, path)
            for (i, c) in n.children.enumerated() { go(c, path + [i]) }
        }
        go(self, [])
    }

    /// Node at an index path from self.
    public subscript(path path: [Int]) -> AXNode? {
        var n = self
        for i in path {
            guard n.children.indices.contains(i) else { return nil }
            n = n.children[i]
        }
        return n
    }

    // MARK: Codable (compact: nil fields omitted, frame as {x,y,w,h})

    private enum CodingKeys: String, CodingKey {
        case role, subrole, roleDescription, title, axDescription = "description", value, identifier, frame
        case childCount, truncation, attributes, actions, parameterizedAttributes, error, children
    }

    private struct Rect: Codable { var x, y, w, h: Double }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = try c.decodeIfPresent(String.self, forKey: .role)
        subrole = try c.decodeIfPresent(String.self, forKey: .subrole)
        roleDescription = try c.decodeIfPresent(String.self, forKey: .roleDescription)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        axDescription = try c.decodeIfPresent(String.self, forKey: .axDescription)
        value = try c.decodeIfPresent(String.self, forKey: .value)
        identifier = try c.decodeIfPresent(String.self, forKey: .identifier)
        frame = try c.decodeIfPresent(Rect.self, forKey: .frame).map { CGRect(x: $0.x, y: $0.y, width: $0.w, height: $0.h) }
        childCount = try c.decodeIfPresent(Int.self, forKey: .childCount)
        truncation = try c.decodeIfPresent(AXTruncationReason.self, forKey: .truncation)
        attributes = try c.decodeIfPresent([String: String].self, forKey: .attributes)
        actions = try c.decodeIfPresent([String].self, forKey: .actions)
        parameterizedAttributes = try c.decodeIfPresent([String].self, forKey: .parameterizedAttributes)
        error = try c.decodeIfPresent(String.self, forKey: .error)
        children = try c.decodeIfPresent([AXNode].self, forKey: .children) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(role, forKey: .role)
        try c.encodeIfPresent(subrole, forKey: .subrole)
        try c.encodeIfPresent(roleDescription, forKey: .roleDescription)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(axDescription, forKey: .axDescription)
        try c.encodeIfPresent(value, forKey: .value)
        try c.encodeIfPresent(identifier, forKey: .identifier)
        try c.encodeIfPresent(frame.map { Rect(x: Double($0.minX), y: Double($0.minY), w: Double($0.width), h: Double($0.height)) }, forKey: .frame)
        try c.encodeIfPresent(childCount, forKey: .childCount)
        try c.encodeIfPresent(truncation, forKey: .truncation)
        try c.encodeIfPresent(attributes, forKey: .attributes)
        try c.encodeIfPresent(actions, forKey: .actions)
        try c.encodeIfPresent(parameterizedAttributes, forKey: .parameterizedAttributes)
        try c.encodeIfPresent(error, forKey: .error)
        if !children.isEmpty { try c.encode(children, forKey: .children) }
    }
}

extension AXNode: AXTreeReadable {
    public var stringValue: String? { value }
    /// Children available for traversal in the snapshot (see `childCount` for the host's total).
    public var childElementCount: Int { children.count }
    public func attributeString(_ name: String) -> String? { attributes?[name] }
    public func readFields(includeExtra: Bool) -> AXNodeFields {
        AXNodeFields(role: role, subrole: subrole, roleDescription: roleDescription, title: title,
                     axDescription: axDescription, value: value, identifier: identifier, frame: frame,
                     attributes: includeExtra ? attributes : nil, actions: includeExtra ? actions : nil,
                     parameterizedAttributes: includeExtra ? parameterizedAttributes : nil,
                     error: error.flatMap(AXReadError.init(serialized:)))
    }
}

// MARK: - Bounded capture

public struct AXCaptureLimits: Equatable, Sendable, Codable {
    /// Root is depth 0; nodes at `maxDepth` are recorded but not expanded.
    public var maxDepth: Int
    /// Total nodes in the result, root included.
    public var maxNodes: Int
    /// Children fetched per node (the rest are counted, not fetched).
    public var maxChildrenPerNode: Int
    /// Wall-clock budget in seconds; nil = unlimited.
    public var timeBudget: TimeInterval?
    /// Also capture all other simple attributes, actions, parameterised attribute names (several extra round trips per node).
    public var includeExtraAttributes: Bool
    /// Roles whose children are not descended into (e.g. "AXMenuBar").
    public var skipChildrenOfRoles: Set<String>

    public init(maxDepth: Int = 40, maxNodes: Int = 5_000, maxChildrenPerNode: Int = 300, timeBudget: TimeInterval? = 3,
                includeExtraAttributes: Bool = false, skipChildrenOfRoles: Set<String> = []) {
        self.maxDepth = maxDepth; self.maxNodes = maxNodes; self.maxChildrenPerNode = maxChildrenPerNode
        self.timeBudget = timeBudget; self.includeExtraAttributes = includeExtraAttributes
        self.skipChildrenOfRoles = skipChildrenOfRoles
    }
}

public struct AXCaptureResult: Equatable, Codable, Sendable {
    public var root: AXNode
    public var nodeCount: Int
    /// Distinct reasons anything was left out (empty = complete capture).
    public var truncationReasons: [AXTruncationReason]
    public var isTruncated: Bool { !truncationReasons.isEmpty }
    public var elapsedSeconds: Double
    public var limits: AXCaptureLimits
    /// Free-form context (target app, root kind, timestamp…), filled by callers like axdump.
    public var metadata: [String: String]

    public init(root: AXNode, nodeCount: Int, truncationReasons: [AXTruncationReason], elapsedSeconds: Double,
                limits: AXCaptureLimits, metadata: [String: String] = [:]) {
        self.root = root; self.nodeCount = nodeCount; self.truncationReasons = truncationReasons
        self.elapsedSeconds = elapsedSeconds; self.limits = limits; self.metadata = metadata
    }
}

public enum AXCapture {
    public static func monotonicNanoseconds() -> UInt64 { DispatchTime.now().uptimeNanoseconds }

    /// Breadth-first, bounded snapshot of `root`'s subtree. BFS means that under a node/time budget
    /// the upper levels are complete and the cut happens at the deepest levels.
    /// Aborts early (recording the reason) if the host stops answering or trust is revoked.
    public static func capture<E: AXTreeReadable>(_ root: E, limits: AXCaptureLimits,
                                                  clock: () -> UInt64 = AXCapture.monotonicNanoseconds) -> AXCaptureResult {
        let start = clock()
        let deadline: UInt64? = limits.timeBudget.map { start &+ UInt64(max(0, $0) * 1_000_000_000) }
        func overTime() -> Bool { deadline.map { clock() >= $0 } ?? false }

        typealias Builder = CaptureBuilder
        typealias Item = CaptureItem<E>

        var builders: [Builder] = []
        var reasons = Set<AXTruncationReason>()
        var abortReason: AXTruncationReason?

        func abortReasonFor(_ f: AXNodeFields) -> AXTruncationReason? {
            switch f.error {
            case .hostUnresponsive?: return .hostUnresponsive
            case .notTrusted?: return .notTrusted
            default: return nil
            }
        }

        let rootFields = root.readFields(includeExtra: limits.includeExtraAttributes)
        builders.append(Builder(fields: rootFields, childCount: nil))
        abortReason = abortReasonFor(rootFields)
        var queue: [Item] = [Item(element: root, depth: 0, index: 0)]
        var head = 0
        let maxNodes = max(1, limits.maxNodes)

        while head < queue.count {
            let item = queue[head]
            head += 1
            if builders[item.index].fields.error != nil { continue }   // unreadable element: don't descend
            func mark(_ r: AXTruncationReason) { builders[item.index].truncation = r; reasons.insert(r) }

            if let a = abortReason {
                // Children of not-yet-expanded nodes are unknown; mark once on the node itself.
                mark(a)
                continue
            }
            if overTime() { abortReason = .timeBudget; mark(.timeBudget); continue }

            let count = item.element.childElementCount
            builders[item.index].childCount = count
            guard count > 0 else { continue }

            if item.depth >= limits.maxDepth { mark(.depthLimit); continue }
            if let r = builders[item.index].fields.role, limits.skipChildrenOfRoles.contains(r) { mark(.skippedRole); continue }
            let remaining = maxNodes - builders.count
            if remaining <= 0 { mark(.nodeLimit); continue }

            let perNode = max(0, limits.maxChildrenPerNode)
            let take = min(count, perNode, remaining)
            let kids = take > 0 ? item.element.children(limit: take) : []
            var appended = 0
            for kid in kids.prefix(take) {
                if overTime() { abortReason = .timeBudget; break }
                let f = kid.readFields(includeExtra: limits.includeExtraAttributes)
                let idx = builders.count
                builders.append(Builder(fields: f, childCount: nil))
                builders[item.index].kids.append(idx)
                queue.append(Item(element: kid, depth: item.depth + 1, index: idx))
                appended += 1
                if let a = abortReasonFor(f) { abortReason = a; break }
            }
            if appended < count {
                let r: AXTruncationReason
                if let a = abortReason { r = a }
                else if take < count { r = perNode <= remaining ? .childLimit : .nodeLimit }
                else { r = .childLimit }   // host returned fewer children than it counted
                mark(r)
            }
        }

        func assemble(_ i: Int) -> AXNode {
            let b = builders[i]
            return AXNode(fields: b.fields, childCount: b.childCount, children: b.kids.map(assemble), truncation: b.truncation)
        }
        let elapsed = Double(clock() &- start) / 1e9
        return AXCaptureResult(root: assemble(0), nodeCount: builders.count, truncationReasons: reasons.sorted(),
                               elapsedSeconds: elapsed, limits: limits)
    }
}

private struct CaptureBuilder { var fields: AXNodeFields; var childCount: Int?; var kids: [Int] = []; var truncation: AXTruncationReason? }
private struct CaptureItem<E> { var element: E; var depth: Int; var index: Int }
