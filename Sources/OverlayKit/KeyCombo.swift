import AppKit
import Carbon.HIToolbox

/// A keyboard shortcut: a hardware-independent virtual key code (kVK_*) plus modifiers.
public struct KeyCombo: Hashable, Codable, Sendable, CustomStringConvertible {
    public struct Modifiers: OptionSet, Hashable, Codable, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1 << 0)
        public static let option  = Modifiers(rawValue: 1 << 1)
        public static let shift   = Modifiers(rawValue: 1 << 2)
        public static let command = Modifiers(rawValue: 1 << 3)

        public init(_ flags: NSEvent.ModifierFlags) {
            var m: Modifiers = []
            if flags.contains(.control) { m.insert(.control) }
            if flags.contains(.option) { m.insert(.option) }
            if flags.contains(.shift) { m.insert(.shift) }
            if flags.contains(.command) { m.insert(.command) }
            self = m
        }

        /// Carbon modifier mask for `RegisterEventHotKey`.
        public var carbonFlags: UInt32 {
            var f: UInt32 = 0
            if contains(.control) { f |= UInt32(controlKey) }
            if contains(.option) { f |= UInt32(optionKey) }
            if contains(.shift) { f |= UInt32(shiftKey) }
            if contains(.command) { f |= UInt32(cmdKey) }
            return f
        }

        public var nsFlags: NSEvent.ModifierFlags {
            var f: NSEvent.ModifierFlags = []
            if contains(.control) { f.insert(.control) }
            if contains(.option) { f.insert(.option) }
            if contains(.shift) { f.insert(.shift) }
            if contains(.command) { f.insert(.command) }
            return f
        }

        /// Apple's canonical order: ⌃⌥⇧⌘.
        public var displayString: String {
            (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "")
                + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
        }
    }

    public var keyCode: UInt16
    public var modifiers: Modifiers

    public init(keyCode: UInt16, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public init(event: NSEvent) {
        self.init(keyCode: event.keyCode, modifiers: Modifiers(event.modifierFlags))
    }

    /// e.g. "⌃⌥⌘O". Character keys are named using the current keyboard layout.
    public var displayString: String { modifiers.displayString + Self.keyName(for: keyCode) }
    public var description: String { displayString }

    /// Function keys and a few others are acceptable as global shortcuts without ⌃/⌥/⌘.
    public var isFunctionKey: Bool { Self.functionKeyCodes.contains(Int(keyCode)) }

    /// A combo is a sensible global shortcut if it has ⌃, ⌥ or ⌘, or is a function key.
    /// (⇧ alone would steal ordinary typing.)
    public var isValidGlobalShortcut: Bool {
        !modifiers.intersection([.control, .option, .command]).isEmpty || isFunctionKey
    }

    // MARK: Key names

    static let functionKeyCodes: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    static let specialKeyNames: [Int: String] = {
        var d: [Int: String] = [
            kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫", kVK_Escape: "⎋",
            kVK_ForwardDelete: "⌦", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_ANSI_KeypadEnter: "⌤", kVK_Help: "Help", kVK_ANSI_KeypadClear: "⌧",
            kVK_ANSI_KeypadDecimal: "Pad .", kVK_ANSI_KeypadMultiply: "Pad *", kVK_ANSI_KeypadPlus: "Pad +",
            kVK_ANSI_KeypadDivide: "Pad /", kVK_ANSI_KeypadMinus: "Pad -", kVK_ANSI_KeypadEquals: "Pad =",
            kVK_ANSI_Keypad0: "Pad 0", kVK_ANSI_Keypad1: "Pad 1", kVK_ANSI_Keypad2: "Pad 2",
            kVK_ANSI_Keypad3: "Pad 3", kVK_ANSI_Keypad4: "Pad 4", kVK_ANSI_Keypad5: "Pad 5",
            kVK_ANSI_Keypad6: "Pad 6", kVK_ANSI_Keypad7: "Pad 7", kVK_ANSI_Keypad8: "Pad 8",
            kVK_ANSI_Keypad9: "Pad 9",
        ]
        let fkeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                     kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        for (i, k) in fkeys.enumerated() { d[k] = "F\(i + 1)" }
        return d
    }()

    /// US-ANSI names, used when the current layout can't be queried (or yields nothing printable).
    static let ansiFallbackNames: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E",
        kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J",
        kVK_ANSI_K: "K", kVK_ANSI_L: "L", kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O",
        kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
        kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X", kVK_ANSI_Y: "Y",
        kVK_ANSI_Z: "Z", kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
        kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8",
        kVK_ANSI_9: "9", kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[",
        kVK_ANSI_RightBracket: "]", kVK_ANSI_Backslash: "\\", kVK_ANSI_Semicolon: ";",
        kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/",
        kVK_ANSI_Grave: "`",
    ]

    public static func keyName(for keyCode: UInt16) -> String {
        let code = Int(keyCode)
        if let special = specialKeyNames[code] { return special }
        if let s = layoutCharacter(for: keyCode), !s.isEmpty { return s.uppercased() }
        return ansiFallbackNames[code] ?? String(format: "Key 0x%02X", code)
    }

    /// Character produced by `keyCode` with no modifiers in the current keyboard layout.
    static func layoutCharacter(for keyCode: UInt16) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()
                ?? TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw -> String? in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            var deadKeyState: UInt32 = 0
            var length = 0
            var chars = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDisplay), 0,
                                        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                        &deadKeyState, chars.count, &length, &chars)
            guard status == noErr, length > 0 else { return nil }
            let s = String(utf16CodeUnits: chars, count: length)
            // Control characters aren't displayable names.
            if s.unicodeScalars.allSatisfy({ CharacterSet.controlCharacters.contains($0) }) { return nil }
            return s.trimmingCharacters(in: .whitespaces).isEmpty ? nil : s
        }
    }
}
