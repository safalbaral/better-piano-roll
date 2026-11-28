import CoreGraphics
import Foundation

/// Human-oriented renderings of captured trees (used by `axdump`; pure, so testable).
public enum AXTreeReport {
    // MARK: Labels

    /// One-line label: `AXRole/AXSubrole ‹role description› "title" desc="…" id=… val="…" (x,y wxh)`.
    public static func label(_ n: AXNode, includeFrame: Bool = true, maxText: Int = 60) -> String {
        var s = n.role ?? "?"
        if let sr = n.subrole, !sr.isEmpty { s += "/\(sr)" }
        if let rd = n.roleDescription, !rd.isEmpty { s += " ‹\(rd)›" }
        if let t = n.title, !t.isEmpty { s += " \"\(short(t, maxText))\"" }
        if let d = n.axDescription, !d.isEmpty { s += " desc=\"\(short(d, maxText))\"" }
        if let i = n.identifier, !i.isEmpty { s += " id=\(i)" }
        if let v = n.value, !v.isEmpty { s += " val=\"\(short(v, maxText))\"" }
        if includeFrame, let f = n.frame { s += " " + AXValueFormatting.format(rect: f) }
        if let e = n.error { s += " !\(e)" }
        return s
    }

    static func short(_ s: String, _ max: Int) -> String {
        let one = s.replacingOccurrences(of: "\n", with: "⏎")
        return one.count > max ? String(one.prefix(max)) + "…" : one
    }

    static func childSuffix(_ n: AXNode) -> String {
        var s = ""
        let total = n.childCount ?? n.children.count
        if total > 0 { s += " [\(total) ch]" }
        if n.omittedChildCount > 0 || n.truncation != nil {
            let k = n.omittedChildCount
            s += " ✂︎" + (k > 0 ? "+\(k) " : " ") + (n.truncation?.rawValue ?? "omitted")
        }
        return s
    }

    // MARK: Outline

    /// Indented outline, one node per line, with frames, child counts and truncation markers.
    /// `maxLines` stops early and appends a note.
    public static func outline(_ root: AXNode, maxLines: Int = .max, indent: String = "  ") -> String {
        var lines: [String] = []
        var cut = false
        func go(_ n: AXNode, _ depth: Int) {
            if lines.count >= maxLines { cut = true; return }
            lines.append(String(repeating: indent, count: depth) + label(n) + childSuffix(n))
            for c in n.children { go(c, depth + 1); if cut { return } }
        }
        go(root, 0)
        if cut { lines.append("… outline cut at \(maxLines) lines (\(root.subtreeNodeCount) nodes captured)") }
        return lines.joined(separator: "\n")
    }

    // MARK: Find

    public struct FoundPath: Equatable, Sendable {
        /// Root first, match last.
        public var chain: [AXNode]
        public var indexPath: [Int]
        public var match: AXNode { chain.last! }
    }

    /// Every node (root included) whose title/description/value/identifier/roleDescription contains `text`
    /// (case- and diacritic-insensitive), pre-order.
    public static func find(_ text: String, in root: AXNode, maxResults: Int = .max) -> [FoundPath] {
        var out: [FoundPath] = []
        func go(_ n: AXNode, _ chain: [AXNode], _ path: [Int]) {
            if out.count >= maxResults { return }
            let chain = chain + [n]
            if n.textContains(text) { out.append(FoundPath(chain: chain.map(stripChildren), indexPath: path)) }
            for (i, c) in n.children.enumerated() { go(c, chain, path + [i]) }
        }
        go(root, [], [])
        return out
    }

    /// Chain entries keep their child count but drop children/truncation (the subtree isn't part of the path).
    private static func stripChildren(_ n: AXNode) -> AXNode {
        var m = n; m.childCount = n.childCount ?? n.children.count; m.children = []; m.truncation = nil; return m
    }

    public static func formatFound(_ found: [FoundPath], query: String) -> String {
        if found.isEmpty { return "no element contains \"\(query)\"" }
        var lines: [String] = ["\(found.count) match(es) for \"\(query)\":"]
        for (k, f) in found.enumerated() {
            lines.append("")
            lines.append("#\(k + 1) path=[\(f.indexPath.map(String.init).joined(separator: ","))] depth=\(f.indexPath.count)")
            for (d, n) in f.chain.enumerated() {
                let total = n.childCount ?? 0
                lines.append(String(repeating: "  ", count: d) + (d == 0 ? "" : "> ") + label(n) + (total > 0 ? " [\(total) ch]" : ""))
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Role histogram

    public struct RoleBucket: Equatable, Sendable {
        public var role: String
        public var subrole: String?
        public var roleDescription: String?
        public var count: Int
        /// Up to 3 distinct titles/descriptions/identifiers seen.
        public var examples: [String]
        /// Smallest and largest frame sizes seen.
        public var minSize: CGSize?
        public var maxSize: CGSize?
    }

    public static func roleHistogram(_ root: AXNode, maxExamples: Int = 3) -> [RoleBucket] {
        var buckets: [String: RoleBucket] = [:]
        var order: [String] = []
        root.forEach { n, _ in
            let key = "\(n.role ?? "?")|\(n.subrole ?? "")|\(n.roleDescription ?? "")"
            if buckets[key] == nil {
                buckets[key] = RoleBucket(role: n.role ?? "?", subrole: n.subrole, roleDescription: n.roleDescription,
                                          count: 0, examples: [], minSize: nil, maxSize: nil)
                order.append(key)
            }
            var b = buckets[key]!
            b.count += 1
            if b.examples.count < maxExamples {
                let ex = [n.title.map { "\"\($0)\"" }, n.axDescription.map { "desc=\"\($0)\"" }, n.identifier.map { "id=\($0)" }]
                    .compactMap { $0 }.filter { !$0.hasSuffix("\"\"") }.first
                if let ex, !b.examples.contains(ex) { b.examples.append(short(ex, 50)) }
            }
            if let s = n.frame?.size {
                b.minSize = b.minSize.map { CGSize(width: min($0.width, s.width), height: min($0.height, s.height)) } ?? s
                b.maxSize = b.maxSize.map { CGSize(width: max($0.width, s.width), height: max($0.height, s.height)) } ?? s
            }
            buckets[key] = b
        }
        return order.compactMap { buckets[$0] }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.role < $1.role }
    }

    public static func formatHistogram(_ buckets: [RoleBucket]) -> String {
        func sz(_ s: CGSize?) -> String {
            guard let s else { return "-" }
            return "\(AXValueFormatting.format(number: s.width))x\(AXValueFormatting.format(number: s.height))"
        }
        var lines = ["count  role/subrole ‹roleDescription›  size[min..max]  examples"]
        for b in buckets {
            var s = String(b.count).padding(toLength: 6, withPad: " ", startingAt: 0) + " " + b.role
            if let sr = b.subrole, !sr.isEmpty { s += "/\(sr)" }
            if let rd = b.roleDescription, !rd.isEmpty { s += " ‹\(rd)›" }
            s += "  [\(sz(b.minSize))..\(sz(b.maxSize))]"
            if !b.examples.isEmpty { s += "  " + b.examples.joined(separator: ", ") }
            lines.append(s)
        }
        return lines.joined(separator: "\n")
    }

    /// One-line summary of a capture.
    public static func summary(_ r: AXCaptureResult) -> String {
        var s = "\(r.nodeCount) nodes in \(String(format: "%.2f", r.elapsedSeconds))s"
        if r.isTruncated { s += "; TRUNCATED (\(r.truncationReasons.map(\.rawValue).joined(separator: ", ")))" } else { s += "; complete" }
        s += "; limits depth=\(r.limits.maxDepth) nodes=\(r.limits.maxNodes) children=\(r.limits.maxChildrenPerNode)"
        if let t = r.limits.timeBudget { s += " time=\(t)s" }
        return s
    }
}
