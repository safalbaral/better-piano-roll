import ApplicationServices
import CoreGraphics
import Foundation

/// Attribute names used by this module (raw strings, so no dependence on how the CF macros import).
public enum AXAttr {
    public static let role = "AXRole"
    public static let subrole = "AXSubrole"
    public static let roleDescription = "AXRoleDescription"
    public static let title = "AXTitle"
    public static let description = "AXDescription"
    public static let help = "AXHelp"
    public static let value = "AXValue"
    public static let valueDescription = "AXValueDescription"
    public static let identifier = "AXIdentifier"
    public static let position = "AXPosition"
    public static let size = "AXSize"
    public static let frame = "AXFrame"
    public static let children = "AXChildren"
    public static let visibleChildren = "AXVisibleChildren"
    public static let parent = "AXParent"
    public static let window = "AXWindow"
    public static let topLevelUIElement = "AXTopLevelUIElement"
    public static let enabled = "AXEnabled"
    public static let selected = "AXSelected"
    public static let focused = "AXFocused"
    public static let windows = "AXWindows"
    public static let mainWindow = "AXMainWindow"
    public static let focusedWindow = "AXFocusedWindow"
    public static let focusedUIElement = "AXFocusedUIElement"
    public static let minimized = "AXMinimized"
    public static let document = "AXDocument"
    public static let frontmost = "AXFrontmost"
    public static let hidden = "AXHidden"
    public static let menuBar = "AXMenuBar"
    public static let minValue = "AXMinValue"
    public static let maxValue = "AXMaxValue"
}

/// A thin, read-only, value-type wrapper over `AXUIElement`.
///
/// Error model: typed `read…` functions `throw` `AXReadError` for real failures
/// (not trusted / element gone / host unresponsive) and return `nil` when the attribute
/// has no value or is unsupported. The convenience properties (`role`, `frame`, …) swallow
/// errors and return nil.
///
/// Nothing here modifies the host. (`setMessagingTimeout` is a client-side setting of this process.)
public struct AXElement: Hashable, @unchecked Sendable, CustomStringConvertible {
    public let raw: AXUIElement

    public init(_ raw: AXUIElement) { self.raw = raw }

    /// Default client-side messaging timeout (seconds) applied to application elements we create.
    /// Bounds how long any single AX call can block when the host is busy/hung.
    public static let defaultMessagingTimeout: Float = 0.5

    /// Application element for `pid`, with a messaging timeout set so a hung host can't stall us for long.
    public static func application(pid: pid_t, messagingTimeout: Float? = AXElement.defaultMessagingTimeout) -> AXElement {
        let e = AXElement(AXUIElementCreateApplication(pid))
        if let t = messagingTimeout { e.setMessagingTimeout(t) }
        return e
    }

    public static var systemWide: AXElement { AXElement(AXUIElementCreateSystemWide()) }

    /// Sets the global (process-wide) messaging timeout used for every element without its own.
    public static func setGlobalMessagingTimeout(_ seconds: Float) {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), seconds)
    }

    /// Client-side timeout for messages to this element (on an application element: the whole app).
    public func setMessagingTimeout(_ seconds: Float) {
        AXUIElementSetMessagingTimeout(raw, seconds)
    }

    public static func == (a: AXElement, b: AXElement) -> Bool { CFEqual(a.raw, b.raw) }
    public func hash(into h: inout Hasher) { h.combine(CFHash(raw)) }

    public var pid: pid_t? {
        var p: pid_t = 0
        return AXUIElementGetPid(raw, &p) == .success ? p : nil
    }

    public var description: String {
        var s = role ?? "?"
        if let t = title, !t.isEmpty { s += " \"\(t)\"" }
        if let f = frame { s += " " + AXValueFormatting.format(rect: f) }
        return "AXElement(\(s))"
    }

    // MARK: Raw access

    /// Raw attribute value; nil = no value / unsupported.
    public func rawAttribute(_ name: String) throws -> CFTypeRef? {
        var v: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(raw, name as CFString, &v)
        if let e = AXReadError(err) { throw e }
        return err == .success ? v : nil
    }

    /// Typed attribute; nil = no value / unsupported; throws `typeMismatch` if present with another type.
    public func attribute<T: AXAttributeConvertible>(_ name: String, as type: T.Type = T.self) throws -> T? {
        guard let v = try rawAttribute(name) else { return nil }
        if let t = T.fromAX(v) { return t }
        throw AXReadError.typeMismatch(attribute: name, expected: T.axTypeName)
    }

    /// Generic, error-swallowing typed attribute.
    public func attribute<T: AXAttributeConvertible>(_ name: String) -> T? {
        (try? attribute(name, as: T.self)) ?? nil
    }

    /// Raw value of a parameterised attribute; nil = no value / unsupported.
    public func rawParameterizedAttribute(_ name: String, parameter: CFTypeRef) throws -> CFTypeRef? {
        var v: CFTypeRef?
        let err = AXUIElementCopyParameterizedAttributeValue(raw, name as CFString, parameter, &v)
        if let e = AXReadError(err) { throw e }
        return err == .success ? v : nil
    }

    public func parameterizedAttribute<T: AXAttributeConvertible>(_ name: String, parameter: CFTypeRef, as type: T.Type = T.self) throws -> T? {
        guard let v = try rawParameterizedAttribute(name, parameter: parameter) else { return nil }
        if let t = T.fromAX(v) { return t }
        throw AXReadError.typeMismatch(attribute: name, expected: T.axTypeName)
    }

    /// Convenience to build AXValue parameters (points, sizes, rects, ranges).
    public static func axValue(_ point: CGPoint) -> AXValue { var p = point; return AXValueCreate(.cgPoint, &p)! }
    public static func axValue(_ rect: CGRect) -> AXValue { var r = rect; return AXValueCreate(.cgRect, &r)! }
    public static func axValue(_ range: CFRange) -> AXValue { var r = range; return AXValueCreate(.cfRange, &r)! }

    /// Fetches several attributes in ONE round trip. Missing slots come back as nil.
    /// Throws only if the element itself is unusable (gone / not trusted / host unresponsive).
    public func rawAttributes(_ names: [String]) throws -> [String: CFTypeRef] {
        guard !names.isEmpty else { return [:] }
        var arr: CFArray?
        let err = AXUIElementCopyMultipleAttributeValues(raw, names as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &arr)
        if let e = AXReadError(err) { throw e }
        guard err == .success, let arr else { return [:] }
        var out: [String: CFTypeRef] = [:]
        let n = min(CFArrayGetCount(arr), names.count)
        for i in 0..<n {
            guard let p = CFArrayGetValueAtIndex(arr, i) else { continue }
            let obj = Unmanaged<AnyObject>.fromOpaque(p).takeUnretainedValue()
            if let code = axErrorPayload(obj) {
                // A per-slot "element gone" means the element died: surface it.
                if code == .invalidUIElement { throw AXReadError.elementGone }
                if code == .apiDisabled { throw AXReadError.notTrusted }
                if code == .cannotComplete { throw AXReadError.hostUnresponsive }
                continue
            }
            out[names[i]] = obj
        }
        return out
    }

    // MARK: Names

    public func readAttributeNames() throws -> [String] {
        var names: CFArray?
        let err = AXUIElementCopyAttributeNames(raw, &names)
        if let e = AXReadError(err) { throw e }
        return (names as? [String]) ?? []
    }

    public func readParameterizedAttributeNames() throws -> [String] {
        var names: CFArray?
        let err = AXUIElementCopyParameterizedAttributeNames(raw, &names)
        if let e = AXReadError(err) { throw e }
        return (names as? [String]) ?? []
    }

    /// Names of actions the element advertises. Listing is read-only; this module never performs them.
    public func readActionNames() throws -> [String] {
        var names: CFArray?
        let err = AXUIElementCopyActionNames(raw, &names)
        if let e = AXReadError(err) { throw e }
        return (names as? [String]) ?? []
    }

    public var attributeNames: [String] { (try? readAttributeNames()) ?? [] }
    public var parameterizedAttributeNames: [String] { (try? readParameterizedAttributeNames()) ?? [] }
    public var actionNames: [String] { (try? readActionNames()) ?? [] }

    // MARK: Children (bounded)

    /// Number of values of an array attribute without fetching them.
    public func readCount(_ name: String) throws -> Int {
        var n: CFIndex = 0
        let err = AXUIElementGetAttributeValueCount(raw, name as CFString, &n)
        if let e = AXReadError(err) { throw e }
        return err == .success ? n : 0
    }

    /// Up to `max` values of an array attribute starting at `start`, without fetching the rest.
    public func readValues(_ name: String, start: Int = 0, max: Int) throws -> [AXElement] {
        guard max > 0 else { return [] }
        var arr: CFArray?
        let err = AXUIElementCopyAttributeValues(raw, name as CFString, start, max, &arr)
        if let e = AXReadError(err) {
            // Some hosts don't implement ranged access: fall back to a full read.
            if e == .illegalArgument || e == .notImplemented || e == .failure(AXError.failure.rawValue) {
                let all: [AXElement] = try attribute(name, as: [AXElement].self) ?? []
                return Array(all.dropFirst(start).prefix(max))
            }
            throw e
        }
        guard err == .success, let arr else { return [] }
        return [AXElement].fromAX(arr) ?? []
    }

    public func readChildCount() throws -> Int { try readCount(AXAttr.children) }
    public func readChildren(max: Int = .max) throws -> [AXElement] {
        if max == .max { return try attribute(AXAttr.children, as: [AXElement].self) ?? [] }
        return try readValues(AXAttr.children, max: max)
    }

    // MARK: Typed getters (throwing)

    public func readRole() throws -> String? { try attribute(AXAttr.role, as: String.self) }
    public func readFrame() throws -> CGRect? {
        let vals = try rawAttributes([AXAttr.position, AXAttr.size])
        guard let p = vals[AXAttr.position].flatMap(CGPoint.fromAX),
              let s = vals[AXAttr.size].flatMap(CGSize.fromAX) else { return nil }
        return CGRect(origin: p, size: s)
    }

    // MARK: Convenience getters (nil on any failure)

    public var role: String? { attribute(AXAttr.role) }
    public var subrole: String? { attribute(AXAttr.subrole) }
    public var roleDescription: String? { attribute(AXAttr.roleDescription) }
    public var title: String? { attribute(AXAttr.title) }
    /// `AXDescription` (named to avoid clashing with `CustomStringConvertible.description`).
    public var axDescription: String? { attribute(AXAttr.description) }
    public var help: String? { attribute(AXAttr.help) }
    public var identifier: String? { attribute(AXAttr.identifier) }
    /// `AXValue` rendered as a string whatever its type (number, bool, string…).
    public var stringValue: String? { ((try? rawAttribute(AXAttr.value)) ?? nil).flatMap(AXValueFormatting.describe) }
    public var numberValue: Double? { attribute(AXAttr.value) }
    public var boolValue: Bool? { attribute(AXAttr.value) }
    public var position: CGPoint? { attribute(AXAttr.position) }
    public var size: CGSize? { attribute(AXAttr.size) }
    /// Global screen frame, top-left origin (AXPosition + AXSize). One round trip.
    public var frame: CGRect? { (try? readFrame()) ?? nil }
    public var children: [AXElement] { (try? readChildren()) ?? [] }
    public var childCount: Int { (try? readChildCount()) ?? 0 }
    public var parent: AXElement? { attribute(AXAttr.parent) }
    public var window: AXElement? { attribute(AXAttr.window) }
    public var isEnabled: Bool? { attribute(AXAttr.enabled) }
    public var isSelected: Bool? { attribute(AXAttr.selected) }
    public var isFocused: Bool? { attribute(AXAttr.focused) }

    // Application-level helpers
    public var windows: [AXElement] { attribute(AXAttr.windows) ?? [] }
    public var focusedWindow: AXElement? { attribute(AXAttr.focusedWindow) }
    public var mainWindow: AXElement? { attribute(AXAttr.mainWindow) }
    public var focusedUIElement: AXElement? { attribute(AXAttr.focusedUIElement) }

    /// True unless the element is definitely gone (a timeout counts as alive).
    public var isAlive: Bool {
        do { _ = try rawAttribute(AXAttr.role); return true } catch AXReadError.elementGone { return false } catch { return true }
    }

    /// Hit-test: deepest element at a global top-left point. Call on `systemWide` or an application element.
    public func element(at point: CGPoint) throws -> AXElement? {
        var out: AXUIElement?
        let err = AXUIElementCopyElementAtPosition(raw, Float(point.x), Float(point.y), &out)
        if let e = AXReadError(err) { throw e }
        return out.map(AXElement.init)
    }

    /// Ancestors via AXParent, nearest first, bounded.
    public func ancestors(maxDepth: Int = 64) -> [AXElement] {
        var out: [AXElement] = []
        var cur = self
        while out.count < maxDepth, let p = cur.parent, p != cur {
            out.append(p)
            cur = p
        }
        return out
    }
}
