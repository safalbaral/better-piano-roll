import ApplicationServices
import CoreGraphics
import Foundation

/// Why reading an attribute failed. "The attribute simply has no value" is NOT an error:
/// readers return `nil` for `kAXErrorNoValue` / `kAXErrorAttributeUnsupported`.
public enum AXReadError: Error, Equatable, Hashable, Sendable, CustomStringConvertible {
    /// `kAXErrorAPIDisabled`: this process is not trusted for Accessibility.
    case notTrusted
    /// `kAXErrorInvalidUIElement`: the element no longer exists (closed, re-created, app quit).
    case elementGone
    /// `kAXErrorCannotComplete`: the host did not answer within the messaging timeout (busy, hung or quitting).
    case hostUnresponsive
    /// `kAXErrorNotImplemented`: the host does not implement Accessibility for this element.
    case notImplemented
    /// `kAXErrorIllegalArgument`.
    case illegalArgument
    /// The attribute had a value of a different type than requested.
    case typeMismatch(attribute: String, expected: String)
    /// Any other AXError raw value.
    case failure(Int32)

    /// Maps an AXError. Returns nil for success and for the "no value" family
    /// (`noValue`, `attributeUnsupported`, `parameterizedAttributeUnsupported`).
    public init?(_ code: AXError) {
        switch code {
        case .success, .noValue, .attributeUnsupported, .parameterizedAttributeUnsupported: return nil
        case .apiDisabled: self = .notTrusted
        case .invalidUIElement, .invalidUIElementObserver: self = .elementGone
        case .cannotComplete: self = .hostUnresponsive
        case .notImplemented: self = .notImplemented
        case .illegalArgument: self = .illegalArgument
        default: self = .failure(code.rawValue)
        }
    }

    /// True for errors after which further reads of the same host are pointless right now.
    public var isFatalForHost: Bool {
        switch self {
        case .notTrusted, .hostUnresponsive: return true
        default: return false
        }
    }

    public var description: String {
        switch self {
        case .notTrusted: return "notTrusted"
        case .elementGone: return "elementGone"
        case .hostUnresponsive: return "hostUnresponsive"
        case .notImplemented: return "notImplemented"
        case .illegalArgument: return "illegalArgument"
        case let .typeMismatch(attribute, expected): return "typeMismatch(\(attribute) is not \(expected))"
        case let .failure(code): return "axError(\(code))"
        }
    }

    /// Inverse of `description` for the simple cases (used when decoding `AXNode.error`).
    public init?(serialized: String) {
        switch serialized {
        case "notTrusted": self = .notTrusted
        case "elementGone": self = .elementGone
        case "hostUnresponsive": self = .hostUnresponsive
        case "notImplemented": self = .notImplemented
        case "illegalArgument": self = .illegalArgument
        default: return nil
        }
    }
}

// MARK: - Converting raw CF values

/// Types that can be produced from a raw AX attribute value.
public protocol AXAttributeConvertible {
    static func fromAX(_ value: CFTypeRef) -> Self?
    static var axTypeName: String { get }
}

extension String: AXAttributeConvertible {
    public static func fromAX(_ value: CFTypeRef) -> String? {
        let t = CFGetTypeID(value)
        if t == CFStringGetTypeID() { return unsafeBitCast(value, to: CFString.self) as String }
        if t == CFAttributedStringGetTypeID() {
            return CFAttributedStringGetString(unsafeBitCast(value, to: CFAttributedString.self)) as String
        }
        return nil
    }
    public static var axTypeName: String { "String" }
}

extension Bool: AXAttributeConvertible {
    public static func fromAX(_ value: CFTypeRef) -> Bool? {
        let t = CFGetTypeID(value)
        if t == CFBooleanGetTypeID() { return CFBooleanGetValue(unsafeBitCast(value, to: CFBoolean.self)) }
        if t == CFNumberGetTypeID() { return (unsafeBitCast(value, to: NSNumber.self)).boolValue }
        return nil
    }
    public static var axTypeName: String { "Bool" }
}

extension Double: AXAttributeConvertible {
    public static func fromAX(_ value: CFTypeRef) -> Double? {
        let t = CFGetTypeID(value)
        if t == CFNumberGetTypeID() || t == CFBooleanGetTypeID() { return unsafeBitCast(value, to: NSNumber.self).doubleValue }
        return nil
    }
    public static var axTypeName: String { "Double" }
}

extension Int: AXAttributeConvertible {
    public static func fromAX(_ value: CFTypeRef) -> Int? {
        let t = CFGetTypeID(value)
        if t == CFNumberGetTypeID() || t == CFBooleanGetTypeID() { return unsafeBitCast(value, to: NSNumber.self).intValue }
        return nil
    }
    public static var axTypeName: String { "Int" }
}

extension CGPoint: AXAttributeConvertible {
    public static func fromAX(_ value: CFTypeRef) -> CGPoint? {
        guard let v = AXValueBox(value), AXValueGetType(v) == .cgPoint else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(v, .cgPoint, &p) ? p : nil
    }
    public static var axTypeName: String { "CGPoint" }
}

extension CGSize: AXAttributeConvertible {
    public static func fromAX(_ value: CFTypeRef) -> CGSize? {
        guard let v = AXValueBox(value), AXValueGetType(v) == .cgSize else { return nil }
        var s = CGSize.zero
        return AXValueGetValue(v, .cgSize, &s) ? s : nil
    }
    public static var axTypeName: String { "CGSize" }
}

extension CGRect: AXAttributeConvertible {
    public static func fromAX(_ value: CFTypeRef) -> CGRect? {
        guard let v = AXValueBox(value), AXValueGetType(v) == .cgRect else { return nil }
        var r = CGRect.zero
        return AXValueGetValue(v, .cgRect, &r) ? r : nil
    }
    public static var axTypeName: String { "CGRect" }
}

extension CFRange: AXAttributeConvertible {
    public static func fromAX(_ value: CFTypeRef) -> CFRange? {
        guard let v = AXValueBox(value), AXValueGetType(v) == .cfRange else { return nil }
        var r = CFRange(location: 0, length: 0)
        return AXValueGetValue(v, .cfRange, &r) ? r : nil
    }
    public static var axTypeName: String { "CFRange" }
}

extension URL: AXAttributeConvertible {
    public static func fromAX(_ value: CFTypeRef) -> URL? {
        let t = CFGetTypeID(value)
        if t == CFURLGetTypeID() { return unsafeBitCast(value, to: CFURL.self) as URL }
        if t == CFStringGetTypeID() { return URL(string: unsafeBitCast(value, to: CFString.self) as String) }
        return nil
    }
    public static var axTypeName: String { "URL" }
}

extension AXElement: AXAttributeConvertible {
    public static func fromAX(_ value: CFTypeRef) -> AXElement? {
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return AXElement(unsafeBitCast(value, to: AXUIElement.self))
    }
    public static var axTypeName: String { "AXUIElement" }
}

extension Array: AXAttributeConvertible where Element: AXAttributeConvertible {
    public static func fromAX(_ value: CFTypeRef) -> [Element]? {
        guard CFGetTypeID(value) == CFArrayGetTypeID() else { return nil }
        let arr = unsafeBitCast(value, to: CFArray.self)
        let n = CFArrayGetCount(arr)
        var out: [Element] = []
        out.reserveCapacity(n)
        for i in 0..<n {
            guard let raw = CFArrayGetValueAtIndex(arr, i) else { continue }
            let obj = Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue()
            if let e = Element.fromAX(obj) { out.append(e) }
        }
        return out
    }
    public static var axTypeName: String { "[\(Element.axTypeName)]" }
}

/// Returns the value as an AXValue if it is one.
@inline(__always)
func AXValueBox(_ value: CFTypeRef) -> AXValue? {
    CFGetTypeID(value) == AXValueGetTypeID() ? unsafeBitCast(value, to: AXValue.self) : nil
}

/// If `value` is an AXValue wrapping an AXError (as returned per-slot by
/// `AXUIElementCopyMultipleAttributeValues`), returns that error code.
func axErrorPayload(_ value: CFTypeRef) -> AXError? {
    guard let v = AXValueBox(value), AXValueGetType(v) == .axError else { return nil }
    var code = AXError.success
    return AXValueGetValue(v, .axError, &code) ? code : nil
}

/// Human-readable rendering of AX values for snapshots and diagnostics.
public enum AXValueFormatting {
    /// Max characters kept for any string value in snapshots.
    public static let maxStringLength = 400

    /// Renders a raw value as a short string. Returns nil for nothing useful.
    /// Elements render as "<element>" and arrays as "<array n>" (contents are not fetched).
    public static func describe(_ value: CFTypeRef) -> String? {
        if axErrorPayload(value) != nil { return nil }
        let t = CFGetTypeID(value)
        if let s = String.fromAX(value) { return clip(s) }
        if t == CFBooleanGetTypeID() { return Bool.fromAX(value)! ? "true" : "false" }
        if t == CFNumberGetTypeID() { return format(number: Double.fromAX(value) ?? 0) }
        if let v = AXValueBox(value) {
            switch AXValueGetType(v) {
            case .cgPoint: if let p = CGPoint.fromAX(value) { return "{\(format(number: p.x)), \(format(number: p.y))}" }
            case .cgSize: if let s = CGSize.fromAX(value) { return "{\(format(number: s.width)) x \(format(number: s.height))}" }
            case .cgRect: if let r = CGRect.fromAX(value) { return format(rect: r) }
            case .cfRange: if let r = CFRange.fromAX(value) { return "range(\(r.location), \(r.length))" }
            default: return nil
            }
            return nil
        }
        if t == CFURLGetTypeID() { return URL.fromAX(value)?.absoluteString }
        if t == AXUIElementGetTypeID() { return "<element>" }
        if t == CFArrayGetTypeID() { return "<array \(CFArrayGetCount(unsafeBitCast(value, to: CFArray.self)))>" }
        if t == CFDateGetTypeID() { return "\(unsafeBitCast(value, to: NSDate.self))" }
        if let d = CFCopyTypeIDDescription(t) { return "<\(d as String)>" }
        return nil
    }

    public static func clip(_ s: String) -> String {
        s.count > maxStringLength ? String(s.prefix(maxStringLength)) + "…" : s
    }

    public static func format(number: Double) -> String {
        if number.isFinite, number == number.rounded(), abs(number) < 1e15 { return String(Int64(number)) }
        return String(format: "%.2f", number)
    }

    public static func format(number: CGFloat) -> String { format(number: Double(number)) }

    public static func format(rect r: CGRect) -> String {
        "(\(format(number: r.minX)),\(format(number: r.minY)) \(format(number: r.width))x\(format(number: r.height)))"
    }
}
