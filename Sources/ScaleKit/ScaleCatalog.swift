import Foundation

/// How sure the catalog is about one aspect of an entry.
public enum Confidence: String, Sendable, Hashable, Codable, CaseIterable {
    /// Standard, unambiguous; expected to be correct.
    case high
    /// Plausible reconstruction; verify against Logic.
    case medium
    /// Best guess; likely needs correcting against Logic.
    case low
}

/// The scales offered by Logic Pro's piano-roll Scale Quantize menu, plus name matching.
public enum ScaleCatalog {
    /// One catalog row: the scale plus how sure we are about it.
    public struct Entry: Sendable, Hashable {
        /// The scale itself.
        public let scale: Scale
        /// Confidence that the interval set is the textbook-correct one for this name.
        public let intervals: Confidence
        /// Confidence that Logic lists this scale, under this English name, at this position.
        public let listing: Confidence
        /// Free-text note about the scale (alternate names, what to double-check).
        public let note: String
    }

    private static func row(
        _ id: String, _ name: String, _ intervals: [Int],
        intervals ic: Confidence, listing lc: Confidence, note: String = "",
        aliases: [String] = []
    ) -> Entry {
        Entry(scale: Scale(id: id, name: name, intervals: intervals, aliases: aliases), intervals: ic, listing: lc, note: note)
    }

    // MARK: - The table
    //
    // EDIT HERE. Order and names = Logic Pro 12.4's Scale Quantize menu, read from the live menu via AX.
    // `id` is persisted: never change an existing id, only add new ones.
    // Aliases are matched after normalisation (case, diacritics, punctuation, spacing and
    // abbreviations such as "nat."/"harm."/"maj" are ignored), so list each wording once.
    // Localised aliases are standard music-theory terms in those languages, NOT verified Logic strings.

    /// Every catalog row, in menu order.
    public static let entries: [Entry] = [
        row("chromatic", "Chromatic", [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11],
            intervals: .high, listing: .high,
            aliases: ["Chromatisch", "Chromatique", "Cromática", "Cromatica", "クロマチック", "半音階", "半音阶"]),
        row("major", "Major (Ionian)", [0, 2, 4, 5, 7, 9, 11],
            intervals: .high, listing: .high,
            aliases: ["Major", "Ionian", "Major Scale", "Dur", "Ionisch", "Majeur", "Ionien", "Mayor", "Jónico", "Maggiore", "Ionico", "メジャー", "長調", "アイオニアン", "大调", "大調", "伊奥尼亚"]),
        row("major-pentatonic", "Major Pentatonic", [0, 2, 4, 7, 9],
            intervals: .high, listing: .high,
            aliases: ["Pentatonic Major", "Dur-Pentatonik", "Pentatonik Dur", "Pentatonique majeure", "Pentatonique majeur", "Pentatónica mayor", "Pentatonica maggiore", "メジャーペンタトニック", "大调五声音阶", "大調五聲音階"]),
        row("major-blues", "Major Blues", [0, 2, 3, 4, 7, 9],
            intervals: .high, listing: .high,
            aliases: ["Blues Major"]),
        row("lydian", "Lydian", [0, 2, 4, 6, 7, 9, 11],
            intervals: .high, listing: .high,
            aliases: ["Lydisch", "Lydien", "Lidio", "リディアン", "利底亚", "利底亞"]),
        row("mixolydian", "Mixolydian", [0, 2, 4, 5, 7, 9, 10],
            intervals: .high, listing: .high,
            aliases: ["Mixolydisch", "Mixolydien", "Mixolidio", "Misolidio", "ミクソリディアン", "混合利底亚", "混合利底亞"]),
        row("mixolydian-sharp-11", "Mixolydian ♯11", [0, 2, 4, 6, 7, 9, 10],
            intervals: .high, listing: .high, note: "Lydian dominant.",
            aliases: ["Mixolydian #11", "Mixolydian Sharp 11", "Lydian Dominant"]),
        row("bebop-major", "Bebop Major", [0, 2, 4, 5, 7, 8, 9, 11],
            intervals: .high, listing: .high, note: "Major + passing ♯5.",
            aliases: ["Major Bebop"]),
        row("bebop-dominant", "Bebop Dominant", [0, 2, 4, 5, 7, 9, 10, 11],
            intervals: .high, listing: .high, note: "Mixolydian + passing major 7.",
            aliases: ["Dominant Bebop", "Bebop"]),
        row("diminished-half-whole", "Half-Whole Diminished", [0, 1, 3, 4, 6, 7, 9, 10],
            intervals: .high, listing: .high,
            aliases: ["Diminished (Half-Whole)", "Dominant Diminished", "Diminished H-W", "Half Whole"]),
        row("super-locrian", "Super Locrian (Altered)", [0, 1, 3, 4, 6, 8, 10],
            intervals: .high, listing: .high,
            aliases: ["Super Locrian", "Altered", "Altered Scale"]),
        row("phrygian-dominant", "Phrygian Dominant", [0, 1, 4, 5, 7, 8, 10],
            intervals: .high, listing: .high,
            aliases: ["Spanish Phrygian", "Phrygian Major", "Spanish", "Spanish Gypsy", "Freygish"]),
        row("natural-minor", "Natural Minor (Aeolian)", [0, 2, 3, 5, 7, 8, 10],
            intervals: .high, listing: .high,
            aliases: ["Natural Minor", "Minor", "Aeolian", "Moll", "Natürliches Moll", "Natürlich Moll", "Äolisch", "Mineur", "Mineur naturel", "Éolien", "Menor", "Menor natural", "Eólico", "Minore", "Minore naturale", "Eolio", "ナチュラルマイナー", "マイナー", "短調", "エオリアン", "自然小调", "自然小調", "小调", "小調"]),
        row("minor-pentatonic", "Minor Pentatonic", [0, 3, 5, 7, 10],
            intervals: .high, listing: .high,
            aliases: ["Pentatonic Minor", "Moll-Pentatonik", "Pentatonik Moll", "Pentatonique mineure", "Pentatonique mineur", "Pentatónica menor", "Pentatonica minore", "マイナーペンタトニック", "小调五声音阶", "小調五聲音階"]),
        row("melodic-minor", "Melodic Minor", [0, 2, 3, 5, 7, 9, 11],
            intervals: .high, listing: .high, note: "Ascending form.",
            aliases: ["Melodic Minor Ascending", "Jazz Minor", "Melodisch Moll", "Melodisches Moll", "Mineur mélodique", "Menor melódica", "Menor melódico", "Minore melodica", "メロディックマイナー", "旋律的短音階", "旋律小调", "旋律小調"]),
        row("harmonic-minor", "Harmonic Minor", [0, 2, 3, 5, 7, 8, 11],
            intervals: .high, listing: .high,
            aliases: ["Harmonisch Moll", "Harmonisches Moll", "Mineur harmonique", "Menor armónica", "Menor armónico", "Minore armonica", "ハーモニックマイナー", "和声的短音階", "和声小调", "和聲小調"]),
        row("blues", "Minor Blues", [0, 3, 5, 6, 7, 10],
            intervals: .high, listing: .high,
            aliases: ["Blues", "Blues Minor", "Blues Scale", "Blues-Tonleiter", "Gamme blues", "Escala de blues", "ブルース", "ブルーススケール", "布鲁斯", "藍調"]),
        row("dorian", "Dorian", [0, 2, 3, 5, 7, 9, 10],
            intervals: .high, listing: .high,
            aliases: ["Dorisch", "Dorien", "Dórico", "Dorico", "ドリアン", "多利亚", "多利亞"]),
        row("phrygian", "Phrygian", [0, 1, 3, 5, 7, 8, 10],
            intervals: .high, listing: .high,
            aliases: ["Phrygisch", "Phrygien", "Frigio", "フリジアン", "弗里几亚", "弗里幾亞"]),
        row("locrian", "Locrian", [0, 1, 3, 5, 6, 8, 10],
            intervals: .high, listing: .high,
            aliases: ["Lokrisch", "Locrien", "Locrio", "ロクリアン", "洛克里亚", "洛克里亞"]),
        row("locrian-9", "Locrian 9", [0, 2, 3, 5, 6, 8, 10],
            intervals: .medium, listing: .high, note: "Read as Locrian with a natural 2 (9).",
            aliases: ["Locrian Natural 2", "Locrian ♮2", "Half Diminished"]),
        row("bebop-melodic-minor", "Bebop Melodic Minor", [0, 2, 3, 5, 7, 8, 9, 11],
            intervals: .medium, listing: .high, note: "Melodic minor + passing ♭6.",
            aliases: []),
        row("bebop-harmonic-minor", "Bebop Harmonic Minor", [0, 2, 3, 5, 7, 8, 10, 11],
            intervals: .medium, listing: .high, note: "Harmonic minor + passing ♭7.",
            aliases: []),
        row("diminished-whole-half", "Whole-Half Diminished", [0, 2, 3, 5, 6, 8, 9, 11],
            intervals: .high, listing: .high,
            aliases: ["Diminished (Whole-Half)", "Diminished", "Octatonic", "Diminished W-H", "Whole Half"]),
        row("major-minor", "Major / Minor", [0, 2, 3, 4, 5, 7, 8, 9, 10, 11],
            intervals: .low, listing: .high, note: "UNVERIFIED GUESS: union of major and natural minor. Logic does not document the note set.",
            aliases: []),
        row("south-east-asian", "South-East Asian", [0, 1, 3, 7, 8],
            intervals: .low, listing: .high, note: "UNVERIFIED GUESS: pelog-style pentatonic. Logic does not document the note set.",
            aliases: ["South East Asian", "Southeast Asian"]),
        row("miyako-bushi", "Miyako-Bushi (Japanese)", [0, 1, 5, 7, 8],
            intervals: .medium, listing: .high, note: "In scale.",
            aliases: ["Miyako-Bushi", "Miyako Bushi", "Japanese"]),
        row("double-harmonic", "Double Harmonic (Byzantine)", [0, 1, 4, 5, 7, 8, 11],
            intervals: .high, listing: .high,
            aliases: ["Double Harmonic", "Byzantine", "Double Harmonic Major"]),
    ]

    /// All scales, in Logic's menu order (best reconstruction).
    public static let all: [Scale] = entries.map(\.scale)

    /// Looks up a scale by its persistent id.
    public static func scale(id: String) -> Scale? {
        byID[id]
    }

    /// Matches a scale name as displayed by Logic (any supported language/formatting) to a catalog scale.
    public static func match(displayedName: String) -> Scale? {
        let key = normalizedKey(displayedName)
        guard !key.isEmpty else { return nil }
        return byKey[key]
    }

    /// Normalisation used for matching: folds case/diacritics/width, drops punctuation, whitespace and
    /// filler words, and expands common abbreviations. Exposed for tests and diagnostics.
    public static func normalizedKey(_ text: String) -> String {
        let folded = text.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        var spaced = String.UnicodeScalarView()
        for scalar in folded.unicodeScalars {
            spaced.append(CharacterSet.alphanumerics.contains(scalar) ? scalar : " ")
        }
        return String(spaced)
            .split(separator: " ")
            .compactMap { token -> String? in
                let t = String(token)
                if fillerWords.contains(t) { return nil }
                return abbreviations[t] ?? t
            }
            .joined()
    }

    private static let abbreviations: [String: String] = [
        "nat": "natural", "harm": "harmonic", "mel": "melodic",
        "maj": "major", "min": "minor", "dim": "diminished", "dom": "dominant",
        "pent": "pentatonic", "penta": "pentatonic", "asc": "ascending",
        "h": "half", "w": "whole",
    ]

    private static let fillerWords: Set<String> = ["scale", "mode"]

    private static let byID: [String: Scale] = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    private static let byKey: [String: Scale] = {
        var map: [String: Scale] = [:]
        for scale in all {
            for name in [scale.name] + scale.aliases {
                let key = normalizedKey(name)
                if !key.isEmpty, map[key] == nil { map[key] = scale }
            }
        }
        return map
    }()
}
