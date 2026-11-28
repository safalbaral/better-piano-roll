import ApplicationServices
import CoreGraphics
import Foundation

/// The shared read surface of live elements (`AXElement`) and snapshots (`AXNode`).
/// All locator/query code is written against this so it can be unit-tested on fixtures.
///
/// For live elements every property is a cross-process call: cache what you read.
public protocol AXTreeReadable {
    var role: String? { get }
    var subrole: String? { get }
    var roleDescription: String? { get }
    var title: String? { get }
    var axDescription: String? { get }
    var identifier: String? { get }
    /// AXValue rendered as a string (numbers/bools included).
    var stringValue: String? { get }
    /// Global screen frame, top-left origin.
    var frame: CGRect? { get }
    var children: [Self] { get }

    /// Total number of children without fetching them. Default: `children.count`.
    var childElementCount: Int { get }
    /// At most `limit` children (first ones). Default: prefix of `children`.
    func children(limit: Int) -> [Self]
    /// All the fields of a snapshot node in as few round trips as possible.
    /// Default: assembled from the individual properties.
    func readFields(includeExtra: Bool) -> AXNodeFields
    /// Any other attribute rendered as a string (e.g. "AXSelected" → "true"); nil if absent/unknown. Default nil.
    func attributeString(_ name: String) -> String?
    /// The element's own list of selected children (AXSelectedChildren) if it provides one; nil = unsupported,
    /// callers then scan `children`. Default nil.
    func selectedChildren(limit: Int) -> [Self]?
}

extension AXTreeReadable {
    public var childElementCount: Int { children.count }
    public func children(limit: Int) -> [Self] {
        limit == .max ? children : Array(children.prefix(max(0, limit)))
    }
    public func readFields(includeExtra: Bool) -> AXNodeFields {
        AXNodeFields(role: role, subrole: subrole, roleDescription: roleDescription, title: title,
                     axDescription: axDescription, value: stringValue, identifier: identifier, frame: frame)
    }

    public func attributeString(_ name: String) -> String? { nil }
    public func selectedChildren(limit: Int) -> [Self]? { nil }

    /// `AXSelected` as a Bool (false when absent).
    public var isSelectedFlag: Bool {
        switch attributeString("AXSelected") { case "true"?, "1"?: return true; default: return false }
    }

    /// Case-insensitive containment over title/description/value/identifier/roleDescription.
    public func textContains(_ needle: String) -> Bool {
        guard !needle.isEmpty else { return true }
        for s in [title, axDescription, stringValue, identifier, roleDescription] {
            if let s, s.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil { return true }
        }
        return false
    }
}

/// Plain values of one element, without children.
public struct AXNodeFields: Equatable, Sendable {
    public var role: String?
    public var subrole: String?
    public var roleDescription: String?
    public var title: String?
    public var axDescription: String?
    public var value: String?
    public var identifier: String?
    public var frame: CGRect?
    /// Other simple-valued attributes (only when `includeExtra`).
    public var attributes: [String: String]?
    public var actions: [String]?
    public var parameterizedAttributes: [String]?
    /// Set when the element could not be read.
    public var error: AXReadError?

    public init(role: String? = nil, subrole: String? = nil, roleDescription: String? = nil, title: String? = nil,
                axDescription: String? = nil, value: String? = nil, identifier: String? = nil, frame: CGRect? = nil,
                attributes: [String: String]? = nil, actions: [String]? = nil, parameterizedAttributes: [String]? = nil,
                error: AXReadError? = nil) {
        self.role = role; self.subrole = subrole; self.roleDescription = roleDescription; self.title = title
        self.axDescription = axDescription; self.value = value; self.identifier = identifier; self.frame = frame
        self.attributes = attributes; self.actions = actions; self.parameterizedAttributes = parameterizedAttributes
        self.error = error
    }
}

// MARK: - AXElement conformance

extension AXElement: AXTreeReadable {
    public var childElementCount: Int { childCount }
    public func attributeString(_ name: String) -> String? {
        ((try? rawAttribute(name)) ?? nil).flatMap(AXValueFormatting.describe)
    }
    public func selectedChildren(limit: Int) -> [AXElement]? {
        guard let all: [AXElement] = (try? attribute("AXSelectedChildren", as: [AXElement].self)) ?? nil else { return nil }
        return Array(all.prefix(limit))
    }
    public func children(limit: Int) -> [AXElement] { (try? readChildren(max: limit)) ?? [] }

    /// Attributes read in the single batched call for every node.
    static let basicAttributeNames = [AXAttr.role, AXAttr.subrole, AXAttr.roleDescription, AXAttr.title,
                                      AXAttr.description, AXAttr.value, AXAttr.identifier, AXAttr.position, AXAttr.size]

    /// Attributes never fetched as "extra": element references / potentially huge arrays / already covered.
    static let extraAttributeExclusions: Set<String> = Set(basicAttributeNames).union([
        AXAttr.children, AXAttr.visibleChildren, AXAttr.parent, AXAttr.window, AXAttr.topLevelUIElement,
        "AXChildrenInNavigationOrder", "AXRows", "AXVisibleRows", "AXColumns", "AXVisibleColumns",
        "AXSelectedRows", "AXSelectedColumns", "AXSelectedChildren", "AXSelectedCells", "AXVisibleCells",
        "AXContents", "AXTabs", "AXLinkedUIElements", "AXServesAsTitleForUIElements", "AXSharedTextUIElements",
        "AXSharedCharacterRange", "AXAttributedString", "AXCustomContent", "AXCustomRotors",
        AXAttr.windows, "AXChildWindows", "AXExtrasMenuBar",
    ])

    public func readFields(includeExtra: Bool) -> AXNodeFields {
        var f = AXNodeFields()
        do {
            let v = try rawAttributes(Self.basicAttributeNames)
            f.role = v[AXAttr.role].flatMap(String.fromAX)
            f.subrole = v[AXAttr.subrole].flatMap(String.fromAX)
            f.roleDescription = v[AXAttr.roleDescription].flatMap(String.fromAX)
            f.title = v[AXAttr.title].flatMap(String.fromAX).map(AXValueFormatting.clip)
            f.axDescription = v[AXAttr.description].flatMap(String.fromAX).map(AXValueFormatting.clip)
            f.value = v[AXAttr.value].flatMap(AXValueFormatting.describe)
            f.identifier = v[AXAttr.identifier].flatMap(String.fromAX)
            if let p = v[AXAttr.position].flatMap(CGPoint.fromAX), let s = v[AXAttr.size].flatMap(CGSize.fromAX) {
                f.frame = CGRect(origin: p, size: s)
            }
            if includeExtra {
                let names = try readAttributeNames().filter { !Self.extraAttributeExclusions.contains($0) }
                // Some hosts choke on large batched reads: chunk them.
                var attrs: [String: String] = [:]
                var i = 0
                while i < names.count {
                    let chunk = Array(names[i..<min(i + 24, names.count)])
                    for (k, raw) in try rawAttributes(chunk) {
                        if let d = AXValueFormatting.describe(raw) { attrs[k] = d }
                    }
                    i += 24
                }
                f.attributes = attrs.isEmpty ? nil : attrs
                let acts = (try? readActionNames()) ?? []
                f.actions = acts.isEmpty ? nil : acts
                let params = (try? readParameterizedAttributeNames()) ?? []
                f.parameterizedAttributes = params.isEmpty ? nil : params
            }
        } catch let e as AXReadError {
            f.error = e
        } catch {
            f.error = .failure(-1)
        }
        return f
    }
}
