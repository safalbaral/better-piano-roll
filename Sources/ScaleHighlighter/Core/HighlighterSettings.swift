// Pure settings model for the Scale Highlighter. Foundation + ScaleKit only (no AppKit), so it can live in an
// `ScaleHighlighterCore` library target and be unit-tested.

import Foundation
import ScaleKit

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

/// Where the active key/scale comes from.
public enum ScaleSource: String, Codable, CaseIterable, Sendable {
    /// Logic's own Scale Quantize setting in the piano roll inspector.
    case followLogic
    /// The key/scale the user picked in the Scale Highlighter.
    case manual
}

/// What to do while following Logic when its scale is Off, unreadable or unknown.
public enum FollowFallback: String, Codable, CaseIterable, Sendable {
    /// Keep the last key/scale successfully read from Logic; manual if there is none yet.
    case lastFollowedThenManual
    /// Use the manual key/scale.
    case manual
    /// Hide the overlay.
    case hide
}

public enum HighlightMode: String, Codable, CaseIterable, Sendable {
    /// Colour the in-scale rows.
    case tint
    /// Darken the out-of-scale rows.
    case dim
    /// Mark only the root rows.
    case rootOnly
}

/// Global shortcut, stored as a virtual key code plus OverlayKit's `KeyCombo.Modifiers` raw bits
/// (control 1, option 2, shift 4, command 8). Kept AppKit-free here.
public struct ShortcutSetting: Codable, Hashable, Sendable {
    public var keyCode: UInt16
    public var modifiers: UInt8
    public init(keyCode: UInt16, modifiers: UInt8) { self.keyCode = keyCode; self.modifiers = modifiers }
    /// ⌃⌥⌘O (kVK_ANSI_O = 0x1F).
    public static let defaultToggle = ShortcutSetting(keyCode: 0x1F, modifiers: 1 | 2 | 8)
}

/// A key + scale remembered from Logic.
public struct FollowedScale: Codable, Hashable, Sendable {
    public var rootPitchClass: Int
    public var scaleID: String
    public init(rootPitchClass: Int, scaleID: String) {
        self.rootPitchClass = PitchClass.normalize(rootPitchClass); self.scaleID = scaleID
    }
}

/// Every user-facing option. One Codable struct, versioned; unknown/missing/invalid fields fall
/// back to defaults individually so a partially corrupt or older record never loses everything.
public struct HighlighterSettings: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version = HighlighterSettings.currentVersion

    // Overlay
    public var overlayEnabled = true
    public var shortcut: ShortcutSetting? = .defaultToggle

    // Scale
    public var source: ScaleSource = .followLogic
    public var followFallback: FollowFallback = .lastFollowedThenManual
    public var manualRoot = 0
    public var manualScaleID = "major"
    public var lastFollowed: FollowedScale?
    public var accidentals: AccidentalPreference = .sharps

    // Look
    public var mode: HighlightMode = .tint
    public var inScaleColor = RGBAColor(hex: 0x5AA9FF)
    public var inScaleOpacity = 0.14
    public var useRootColor = true
    public var rootColor = RGBAColor(hex: 0xFFB547)
    public var rootOpacity = 0.22
    public var useBlackKeyColor = false
    public var blackKeyColor = RGBAColor(hex: 0x8C7BFF)
    public var blackKeyOpacity = 0.12
    public var dimStrength = 0.38
    public var markKeyboard = false

    public init() {}

    public static let defaults = HighlighterSettings()

    /// The manual scale, falling back to the first catalog scale for an unknown id.
    public var manualScale: Scale { ScaleCatalog.scale(id: manualScaleID) ?? ScaleCatalog.all[0] }

    /// Clamps every value into its valid range and replaces unknown scale ids.
    public func sanitized() -> HighlighterSettings {
        var s = self
        s.version = Self.currentVersion
        s.manualRoot = PitchClass.normalize(manualRoot)
        if ScaleCatalog.scale(id: manualScaleID) == nil { s.manualScaleID = Self.defaults.manualScaleID }
        if let lf = lastFollowed, ScaleCatalog.scale(id: lf.scaleID) == nil { s.lastFollowed = nil }
        s.lastFollowed = s.lastFollowed.map { FollowedScale(rootPitchClass: $0.rootPitchClass, scaleID: $0.scaleID) }
        s.inScaleOpacity = RGBAColor.clamp(inScaleOpacity)
        s.rootOpacity = RGBAColor.clamp(rootOpacity)
        s.blackKeyOpacity = RGBAColor.clamp(blackKeyOpacity)
        s.dimStrength = RGBAColor.clamp(dimStrength)
        return s
    }

    // MARK: Codable (lenient)

    enum CodingKeys: String, CodingKey {
        case version, overlayEnabled, shortcut, source, followFallback, manualRoot, manualScaleID, lastFollowed,
             accidentals, mode, inScaleColor, inScaleOpacity, useRootColor, rootColor, rootOpacity,
             useBlackKeyColor, blackKeyColor, blackKeyOpacity, dimStrength, markKeyboard
        /// Explicit marker so "no shortcut" (nil) survives a round trip distinct from "missing".
        case shortcutCleared
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var s = HighlighterSettings()
        func get<T: Decodable>(_ key: CodingKeys, _ into: inout T) {
            if let v = try? c.decodeIfPresent(T.self, forKey: key) { into = v }
        }
        let storedVersion = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 0
        get(.overlayEnabled, &s.overlayEnabled)
        if let v = try? c.decodeIfPresent(ShortcutSetting.self, forKey: .shortcut) { s.shortcut = v }
        if (try? c.decodeIfPresent(Bool.self, forKey: .shortcutCleared)) == true { s.shortcut = nil }
        get(.source, &s.source)
        get(.followFallback, &s.followFallback)
        get(.manualRoot, &s.manualRoot)
        get(.manualScaleID, &s.manualScaleID)
        if let v = try? c.decodeIfPresent(FollowedScale.self, forKey: .lastFollowed) { s.lastFollowed = v }
        get(.accidentals, &s.accidentals)
        get(.mode, &s.mode)
        get(.inScaleColor, &s.inScaleColor)
        get(.inScaleOpacity, &s.inScaleOpacity)
        get(.useRootColor, &s.useRootColor)
        get(.rootColor, &s.rootColor)
        get(.rootOpacity, &s.rootOpacity)
        get(.useBlackKeyColor, &s.useBlackKeyColor)
        get(.blackKeyColor, &s.blackKeyColor)
        get(.blackKeyOpacity, &s.blackKeyOpacity)
        get(.dimStrength, &s.dimStrength)
        get(.markKeyboard, &s.markKeyboard)
        self = Self.migrate(s, fromVersion: storedVersion).sanitized()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.currentVersion, forKey: .version)
        try c.encode(overlayEnabled, forKey: .overlayEnabled)
        try c.encodeIfPresent(shortcut, forKey: .shortcut)
        if shortcut == nil { try c.encode(true, forKey: .shortcutCleared) }
        try c.encode(source, forKey: .source)
        try c.encode(followFallback, forKey: .followFallback)
        try c.encode(manualRoot, forKey: .manualRoot)
        try c.encode(manualScaleID, forKey: .manualScaleID)
        try c.encodeIfPresent(lastFollowed, forKey: .lastFollowed)
        try c.encode(accidentals, forKey: .accidentals)
        try c.encode(mode, forKey: .mode)
        try c.encode(inScaleColor, forKey: .inScaleColor)
        try c.encode(inScaleOpacity, forKey: .inScaleOpacity)
        try c.encode(useRootColor, forKey: .useRootColor)
        try c.encode(rootColor, forKey: .rootColor)
        try c.encode(rootOpacity, forKey: .rootOpacity)
        try c.encode(useBlackKeyColor, forKey: .useBlackKeyColor)
        try c.encode(blackKeyColor, forKey: .blackKeyColor)
        try c.encode(blackKeyOpacity, forKey: .blackKeyOpacity)
        try c.encode(dimStrength, forKey: .dimStrength)
        try c.encode(markKeyboard, forKey: .markKeyboard)
    }

    /// Hook for future schema changes. Version 0 = a record written without a version field
    /// (pre-release builds); every field it can contain decodes as-is, so nothing to transform yet.
    /// Records from a *newer* version are read leniently (known fields only).
    static func migrate(_ s: HighlighterSettings, fromVersion v: Int) -> HighlighterSettings {
        var s = s
        if v < 1 {
            // v0 → v1: no field changes.
        }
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

/// Loads/saves `HighlighterSettings` as one JSON blob under a single key.
public final class SettingsStore {
    public static let defaultsKey = "HighlighterSettings"
    public let storage: SettingsStorage
    public let key: String

    public init(storage: SettingsStorage = UserDefaults.standard, key: String = SettingsStore.defaultsKey) {
        self.storage = storage; self.key = key
    }

    /// Stored settings, or defaults when nothing (or garbage) is stored.
    public func load() -> HighlighterSettings {
        guard let data = storage.data(forKey: key),
              let s = try? JSONDecoder().decode(HighlighterSettings.self, from: data) else { return .defaults }
        return s
    }

    public func save(_ settings: HighlighterSettings) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(settings.sanitized()) { storage.set(data, forKey: key) }
    }
}
