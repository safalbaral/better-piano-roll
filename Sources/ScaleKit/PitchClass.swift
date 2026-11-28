import Foundation

/// Preferred accidental spelling when formatting a pitch class name.
public enum AccidentalPreference: String, Sendable, Hashable, Codable, CaseIterable {
    /// Spell black keys with sharps (C#, D#, F#, G#, A#).
    case sharps
    /// Spell black keys with flats (Db, Eb, Gb, Ab, Bb).
    case flats
}

/// Helpers for pitch classes (0 = C ... 11 = B) and MIDI pitches.
public enum PitchClass {
    /// Valid MIDI pitch range.
    public static let midiRange: ClosedRange<Int> = 0...127

    private static let sharpNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    private static let flatNames = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]
    private static let blackKeys: Set<Int> = [1, 3, 6, 8, 10]
    private static let naturals: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]

    /// Reduces any integer to 0...11 (works for negatives).
    public static func normalize(_ value: Int) -> Int {
        ((value % 12) + 12) % 12
    }

    /// Whether a MIDI pitch falls on a black key; any integer is accepted and reduced mod 12.
    public static func isBlackKey(pitch: Int) -> Bool {
        blackKeys.contains(normalize(pitch))
    }

    /// Formats a pitch class as a name, e.g. 1 → "C#" / "Db" (or "C♯" / "D♭" when `unicode`).
    public static func name(_ pitchClass: Int, preferring preference: AccidentalPreference = .sharps, unicode: Bool = false) -> String {
        let pc = normalize(pitchClass)
        let ascii = preference == .sharps ? sharpNames[pc] : flatNames[pc]
        guard unicode else { return ascii }
        return ascii.replacingOccurrences(of: "#", with: "♯").replacingOccurrences(of: "b", with: "♭")
    }

    /// Parses a key name such as "C", "c#", "C♯", "Db", "D♭", "C♯/D♭" or "Cb" to 0...11; nil if unparseable.
    ///
    /// For dual spellings ("C♯/D♭", "C# / Db") every part must parse and agree.
    public static func parse(_ text: String) -> Int? {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        let values = parts.map { parseSingle(String($0)) }
        guard let first = values.first, let value = first else { return nil }
        return values.allSatisfy({ $0 == value }) ? value : nil
    }

    private static func parseSingle(_ raw: String) -> Int? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let letter = text.first, let base = naturals[Character(letter.uppercased())] else { return nil }
        var offset = 0
        for ch in text.dropFirst() {
            switch ch {
            case "#", "♯", "＃": offset += 1
            case "b", "♭": offset -= 1
            case "♮": continue
            case "𝄪": offset += 2
            case "𝄫": offset -= 2
            default: return nil
            }
        }
        return normalize(base + offset)
    }
}
