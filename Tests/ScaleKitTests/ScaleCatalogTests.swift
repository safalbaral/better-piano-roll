import XCTest
@testable import ScaleKit

final class ScaleCatalogTests: XCTestCase {
    // MARK: Table validity

    func testCatalogSize() {
        XCTAssertEqual(ScaleCatalog.all.count, ScaleCatalog.entries.count)
        XCTAssertGreaterThanOrEqual(ScaleCatalog.all.count, 20)
        XCTAssertLessThanOrEqual(ScaleCatalog.all.count, 28)
    }

    func testEveryEntryIsValid() {
        for scale in ScaleCatalog.all {
            XCTAssertEqual(scale.intervals, scale.intervals.sorted(), scale.id)
            XCTAssertEqual(Set(scale.intervals).count, scale.intervals.count, scale.id)
            XCTAssertEqual(scale.intervals.first, 0, scale.id)
            XCTAssertTrue(scale.intervals.allSatisfy { (0...11).contains($0) }, scale.id)
            XCTAssertGreaterThanOrEqual(scale.intervals.count, 5, scale.id)
            XCTAssertFalse(scale.name.isEmpty, scale.id)
        }
    }

    func testIDsAreUniqueSlugs() {
        let ids = ScaleCatalog.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        for id in ids {
            XCTAssertFalse(id.isEmpty)
            XCTAssertTrue(id.unicodeScalars.allSatisfy(allowed.contains), id)
        }
    }

    func testNamesAreUnique() {
        let names = ScaleCatalog.all.map(\.name)
        XCTAssertEqual(Set(names).count, names.count)
    }

    func testIntervalSetsAreUnique() {
        let sets = ScaleCatalog.all.map(\.intervals)
        XCTAssertEqual(Set(sets).count, sets.count, "two catalog entries have identical intervals")
    }

    func testNoAliasMapsToTwoDifferentScales() {
        var owner: [String: String] = [:]
        for scale in ScaleCatalog.all {
            for name in [scale.name] + scale.aliases {
                let key = ScaleCatalog.normalizedKey(name)
                XCTAssertFalse(key.isEmpty, "\(scale.id): alias \(name) normalises to empty")
                if let other = owner[key] {
                    XCTAssertEqual(other, scale.id, "\(name) is claimed by \(other) and \(scale.id)")
                }
                owner[key] = scale.id
            }
        }
    }

    func testLookupByID() {
        for scale in ScaleCatalog.all {
            XCTAssertEqual(ScaleCatalog.scale(id: scale.id), scale)
        }
        XCTAssertNil(ScaleCatalog.scale(id: "nope"))
    }

    // MARK: Name matching

    func testEveryNameAndAliasRoundTrips() {
        for scale in ScaleCatalog.all {
            XCTAssertEqual(ScaleCatalog.match(displayedName: scale.name)?.id, scale.id, scale.name)
            for alias in scale.aliases {
                XCTAssertEqual(ScaleCatalog.match(displayedName: alias)?.id, scale.id, alias)
            }
        }
    }

    func testMatchingSurvivesNoise() {
        for scale in ScaleCatalog.all {
            let variants = [
                scale.name.uppercased(),
                scale.name.lowercased(),
                "  \(scale.name)\t\n",
                scale.name.replacingOccurrences(of: " ", with: "   "),
                scale.name.replacingOccurrences(of: " ", with: "-"),
                scale.name.replacingOccurrences(of: " ", with: ""),
                "\(scale.name).",
            ]
            for variant in variants {
                XCTAssertEqual(ScaleCatalog.match(displayedName: variant)?.id, scale.id, "\(variant)")
            }
        }
    }

    func testMatchingAbbreviationsAndDiacritics() {
        let cases: [(String, String)] = [
            ("Nat. Minor", "natural-minor"),
            ("nat minor", "natural-minor"),
            ("Harm. Minor", "harmonic-minor"),
            ("Harm Min", "harmonic-minor"),
            ("Mel. Minor", "melodic-minor"),
            ("Maj Pent", "major-pentatonic"),
            ("Min. Pentatonic", "minor-pentatonic"),
            ("Dim (H-W)", "diminished-half-whole"),
            ("Diminished W/H", "diminished-whole-half"),
            ("Diminished", "diminished-whole-half"),
            ("Bebop Dom.", "bebop-dominant"),
            ("Melodic Minor (ascending)", "melodic-minor"),
            ("Major Scale", "major"),
            ("Dorian Mode", "dorian"),
            ("Minor", "natural-minor"),
            ("Aeolian", "natural-minor"),
            ("Ionian", "major"),
            ("NATURLICHES MOLL", "natural-minor"),
            ("natürliches moll", "natural-minor"),
            ("Mineur Melodique", "melodic-minor"),
            ("Menor armonica", "harmonic-minor"),
            ("Pentatonica Mayor", "major-pentatonic"),
            ("Dur", "major"),
            ("Moll", "natural-minor"),
            ("Dorisch", "dorian"),
            ("ドリアン", "dorian"),
            ("ハーモニック・マイナー", "harmonic-minor"),
            ("ＭＡＪＯＲ", "major"),
            ("和声小调", "harmonic-minor"),
            ("Major (Ionian)", "major"),
            ("Natural Minor (Aeolian)", "natural-minor"),
            ("Mixolydian #11", "mixolydian-sharp-11"),
            ("Mixolydian ♯11", "mixolydian-sharp-11"),
            ("Major / Minor", "major-minor"),
            ("Miyako-Bushi (Japanese)", "miyako-bushi"),
            ("Double Harmonic (Byzantine)", "double-harmonic"),
            ("Super Locrian (Altered)", "super-locrian"),
        ]
        for (text, id) in cases {
            XCTAssertEqual(ScaleCatalog.match(displayedName: text)?.id, id, text)
        }
    }

    func testMatchingNegativeCases() {
        for text in ["", "   ", "---", "Majorr", "Whole Tone", "C Major", "Scale", "Mode", "Minor Major", "Pentatonic", "12345"] {
            XCTAssertNil(ScaleCatalog.match(displayedName: text), text)
        }
    }

    func testNormalizedKey() {
        XCTAssertEqual(ScaleCatalog.normalizedKey("  Nat.  Minor "), "naturalminor")
        XCTAssertEqual(ScaleCatalog.normalizedKey("Diminished (Half-Whole)"), "diminishedhalfwhole")
        XCTAssertEqual(ScaleCatalog.normalizedKey("Mélodique"), "melodique")
        XCTAssertEqual(ScaleCatalog.normalizedKey(""), "")
    }
}

final class LogicMenuTests: XCTestCase {
    /// Names read from Logic Pro 12.4's Scale Quantize menu (AX dump, 2026-11-14), in menu order.
    func testCatalogMatchesLogicMenuExactly() {
        let menu = ["Chromatic", "Major (Ionian)", "Major Pentatonic", "Major Blues", "Lydian", "Mixolydian", "Mixolydian ♯11",
                    "Bebop Major", "Bebop Dominant", "Half-Whole Diminished", "Super Locrian (Altered)", "Phrygian Dominant",
                    "Natural Minor (Aeolian)", "Minor Pentatonic", "Melodic Minor", "Harmonic Minor", "Minor Blues", "Dorian",
                    "Phrygian", "Locrian", "Locrian 9", "Bebop Melodic Minor", "Bebop Harmonic Minor", "Whole-Half Diminished",
                    "Major / Minor", "South-East Asian", "Miyako-Bushi (Japanese)", "Double Harmonic (Byzantine)"]
        XCTAssertEqual(menu.count, 28)
        XCTAssertEqual(ScaleCatalog.all.map(\.name), menu)
        for name in menu { XCTAssertEqual(ScaleCatalog.match(displayedName: name)?.name, name) }
    }
}
