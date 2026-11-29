// Pure settings model for Underlay. Foundation only (no AppKit), so it lives in the
// `UnderlayCore` library target and can be unit-tested.

import Foundation

/// An sRGB colour with alpha, components in 0...1. Codable for persistence.
public struct RGBAColor: Codable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = Self.clamp(red); self.green = Self.clamp(green)
        self.blue = Self.clamp(blue); self.alpha = Self.clamp(alpha)
    }

    /// `#RRGGBB` convenience.
    public init(hex: UInt32, alpha: Double = 1) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, alpha: alpha)
    }

    public func withAlpha(_ a: Double) -> RGBAColor { RGBAColor(red: red, green: green, blue: blue, alpha: a) }

    public var isVisible: Bool { alpha > 0.001 }

    static func clamp(_ v: Double) -> Double { v.isFinite ? min(1, max(0, v)) : 0 }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(red: try c.decode(Double.self, forKey: .red), green: try c.decode(Double.self, forKey: .green),
                  blue: try c.decode(Double.self, forKey: .blue), alpha: (try? c.decode(Double.self, forKey: .alpha)) ?? 1)
    }
}

/// How an underlay note is drawn.
public enum UnderlayStyle: String, Codable, CaseIterable, Sendable {
    /// Filled, low opacity, slightly rounded.
    case filled
    /// Thin outline plus a very faint fill.
    case framed
    /// Outline only.
    case outline

    public var title: String {
        switch self {
        case .filled: return "Filled"
        case .framed: return "Framed"
        case .outline: return "Outline"
        }
    }
}

public enum UnderlayColorMode: String, Codable, CaseIterable, Sendable {
    /// A distinct palette colour per track (overridable per track).
    case perTrack
    /// One colour for every underlay note.
    case single
}

/// Global shortcut, stored as a virtual key code plus OverlayKit's `KeyCombo.Modifiers` raw bits
/// (control 1, option 2, shift 4, command 8). Kept AppKit-free here.
public struct ShortcutSetting: Codable, Hashable, Sendable {
    public var keyCode: UInt16
    public var modifiers: UInt8
    public init(keyCode: UInt16, modifiers: UInt8) { self.keyCode = keyCode; self.modifiers = modifiers }
    /// ⌃⌥⌘U (kVK_ANSI_U = 0x20): show/hide underlay.
    public static let defaultToggle = ShortcutSetting(keyCode: 0x20, modifiers: 1 | 2 | 8)
    /// ⌃⌥⌘P (kVK_ANSI_P = 0x23): add/remove the edited track to the picked tracks.
    public static let defaultPick = ShortcutSetting(keyCode: 0x23, modifiers: 1 | 2 | 8)
}

/// Every global user-facing option (per-project choices live with the project's notes, see
/// `ProjectChoices`). One Codable struct, versioned; unknown/missing/invalid fields fall back to
/// defaults individually so a partially corrupt or older record never loses everything.
public struct UnderlaySettings: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let strengthRange: ClosedRange<Double> = 0.15...1

    public var version = UnderlaySettings.currentVersion

    public var underlayEnabled = true
    public var toggleShortcut: ShortcutSetting? = .defaultToggle
    public var pickShortcut: ShortcutSetting? = .defaultPick

    // Look
    public var style: UnderlayStyle = .filled
    public var colorMode: UnderlayColorMode = .perTrack
    public var singleColor = RGBAColor(hex: 0xB9C3D3)
    /// Global opacity multiplier, `strengthRange`.
    public var strength = 0.6
    /// Draw tracks whose stored positions predate a timeline-length change.
    public var showStaleTracks = false

    // Pointer
    public var hoverTooltips = true
    /// When on (and the host supports it), clicking an underlay note asks the host to open its region.
    public var clickUnderlayNoteOpensRegion = false

    public init() {}

    public static let defaults = UnderlaySettings()

    public func sanitized() -> UnderlaySettings {
        var s = self
        s.version = Self.currentVersion
        s.strength = strength.isFinite ? min(Self.strengthRange.upperBound, max(Self.strengthRange.lowerBound, strength))
            : Self.defaults.strength
        s.singleColor = singleColor.withAlpha(1)
        return s
    }

    // MARK: Codable (lenient)

    enum CodingKeys: String, CodingKey {
        case version, underlayEnabled, toggleShortcut, pickShortcut, style, colorMode, singleColor, strength,
             showStaleTracks, hoverTooltips, clickUnderlayNoteOpensRegion
        /// Explicit markers so "no shortcut" (nil) survives a round trip distinct from "missing".
        case toggleShortcutCleared, pickShortcutCleared
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var s = UnderlaySettings()
        func get<T: Decodable>(_ key: CodingKeys, _ into: inout T) {
            if let v = try? c.decodeIfPresent(T.self, forKey: key) { into = v }
        }
        let storedVersion = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 0
        get(.underlayEnabled, &s.underlayEnabled)
        if let v = try? c.decodeIfPresent(ShortcutSetting.self, forKey: .toggleShortcut) { s.toggleShortcut = v }
        if (try? c.decodeIfPresent(Bool.self, forKey: .toggleShortcutCleared)) == true { s.toggleShortcut = nil }
        if let v = try? c.decodeIfPresent(ShortcutSetting.self, forKey: .pickShortcut) { s.pickShortcut = v }
        if (try? c.decodeIfPresent(Bool.self, forKey: .pickShortcutCleared)) == true { s.pickShortcut = nil }
        get(.style, &s.style)
        get(.colorMode, &s.colorMode)
        get(.singleColor, &s.singleColor)
        get(.strength, &s.strength)
        get(.showStaleTracks, &s.showStaleTracks)
        get(.hoverTooltips, &s.hoverTooltips)
        get(.clickUnderlayNoteOpensRegion, &s.clickUnderlayNoteOpensRegion)
        self = Self.migrate(s, fromVersion: storedVersion).sanitized()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.currentVersion, forKey: .version)
        try c.encode(underlayEnabled, forKey: .underlayEnabled)
        try c.encodeIfPresent(toggleShortcut, forKey: .toggleShortcut)
        if toggleShortcut == nil { try c.encode(true, forKey: .toggleShortcutCleared) }
        try c.encodeIfPresent(pickShortcut, forKey: .pickShortcut)
        if pickShortcut == nil { try c.encode(true, forKey: .pickShortcutCleared) }
        try c.encode(style, forKey: .style)
        try c.encode(colorMode, forKey: .colorMode)
        try c.encode(singleColor, forKey: .singleColor)
        try c.encode(strength, forKey: .strength)
        try c.encode(showStaleTracks, forKey: .showStaleTracks)
        try c.encode(hoverTooltips, forKey: .hoverTooltips)
        try c.encode(clickUnderlayNoteOpensRegion, forKey: .clickUnderlayNoteOpensRegion)
    }

    /// Hook for future schema changes. Records from a *newer* version are read leniently.
    static func migrate(_ s: UnderlaySettings, fromVersion v: Int) -> UnderlaySettings {
        var s = s
        s.version = currentVersion
        return s
    }
}

/// Minimal key-value storage so persistence is testable without touching real defaults.
public protocol SettingsStorage: AnyObject {
    func data(forKey key: String) -> Data?
    func set(_ value: Any?, forKey key: String)
}

extension UserDefaults: SettingsStorage {}

/// Loads/saves `UnderlaySettings` as one JSON blob under a single key.
public final class SettingsStore {
    public static let defaultsKey = "UnderlaySettings"
    public let storage: SettingsStorage
    public let key: String

    public init(storage: SettingsStorage = UserDefaults.standard, key: String = SettingsStore.defaultsKey) {
        self.storage = storage; self.key = key
    }

    /// Stored settings, or defaults when nothing (or garbage) is stored.
    public func load() -> UnderlaySettings {
        guard let data = storage.data(forKey: key),
              let s = try? JSONDecoder().decode(UnderlaySettings.self, from: data) else { return .defaults }
        return s
    }

    public func save(_ settings: UnderlaySettings) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(settings.sanitized()) { storage.set(data, forKey: key) }
    }
}
