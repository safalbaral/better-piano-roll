import XCTest
@testable import ScaleKit

final class PitchClassTests: XCTestCase {
    private let sharps = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    private let flats = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]

    func testParseAllSharpSpellings() {
        for (pc, name) in sharps.enumerated() {
            XCTAssertEqual(PitchClass.parse(name), pc, name)
            XCTAssertEqual(PitchClass.parse(name.replacingOccurrences(of: "#", with: "♯")), pc, name)
            XCTAssertEqual(PitchClass.parse(name.lowercased()), pc, name)
        }
    }

    func testParseAllFlatSpellings() {
        for (pc, name) in flats.enumerated() {
            XCTAssertEqual(PitchClass.parse(name), pc, name)
            XCTAssertEqual(PitchClass.parse(name.replacingOccurrences(of: "b", with: "♭")), pc, name)
        }
    }

    func testParseDualSpellings() {
        for pc in 0..<12 where sharps[pc] != flats[pc] {
            let unicode = "\(PitchClass.name(pc, preferring: .sharps, unicode: true))/\(PitchClass.name(pc, preferring: .flats, unicode: true))"
            XCTAssertEqual(PitchClass.parse(unicode), pc, unicode)
            XCTAssertEqual(PitchClass.parse("\(sharps[pc]) / \(flats[pc])"), pc)
        }
        XCTAssertNil(PitchClass.parse("C#/Eb"))  // parts disagree
        XCTAssertNil(PitchClass.parse("C#/"))
    }

    func testParseEnharmonicEdgeCases() {
        XCTAssertEqual(PitchClass.parse("B#"), 0)
        XCTAssertEqual(PitchClass.parse("Cb"), 11)
        XCTAssertEqual(PitchClass.parse("E#"), 5)
        XCTAssertEqual(PitchClass.parse("Fb"), 4)
        XCTAssertEqual(PitchClass.parse("bb"), 10)
        XCTAssertEqual(PitchClass.parse("C##"), 2)
        XCTAssertEqual(PitchClass.parse("  F♯ "), 6)
    }

    func testParseNegativeCases() {
        for text in ["", " ", "H", "X", "#", "♭", "C3", "Cmaj", "Do", "C# major", "/", "C-"] {
            XCTAssertNil(PitchClass.parse(text), text)
        }
    }

    func testFormat() {
        for pc in 0..<12 {
            XCTAssertEqual(PitchClass.name(pc, preferring: .sharps), sharps[pc])
            XCTAssertEqual(PitchClass.name(pc, preferring: .flats), flats[pc])
            XCTAssertEqual(PitchClass.parse(PitchClass.name(pc, preferring: .sharps, unicode: true)), pc)
            XCTAssertEqual(PitchClass.parse(PitchClass.name(pc, preferring: .flats, unicode: true)), pc)
        }
        XCTAssertEqual(PitchClass.name(1, preferring: .sharps, unicode: true), "C♯")
        XCTAssertEqual(PitchClass.name(10, preferring: .flats, unicode: true), "B♭")
        XCTAssertEqual(PitchClass.name(11, preferring: .flats, unicode: true), "B")
        XCTAssertEqual(PitchClass.name(13), "C#")
        XCTAssertEqual(PitchClass.name(-1), "B")
    }

    func testNormalize() {
        XCTAssertEqual(PitchClass.normalize(-13), 11)
        XCTAssertEqual(PitchClass.normalize(127), 7)
        XCTAssertEqual(PitchClass.normalize(0), 0)
    }
}
