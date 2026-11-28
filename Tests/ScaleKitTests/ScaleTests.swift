import XCTest
@testable import ScaleKit

final class ScaleTests: XCTestCase {
    private func scale(_ id: String, file: StaticString = #filePath, line: UInt = #line) throws -> Scale {
        try XCTUnwrap(ScaleCatalog.scale(id: id), "missing scale \(id)", file: file, line: line)
    }

    private func pcs(_ names: String...) -> Set<Int> {
        Set(names.compactMap(PitchClass.parse))
    }

    // MARK: Interval sets against hand-written pitch classes

    func testWellKnownScalesInC() throws {
        XCTAssertEqual(try scale("major").pitchClasses(root: 0), pcs("C", "D", "E", "F", "G", "A", "B"))
        XCTAssertEqual(try scale("natural-minor").pitchClasses(root: 0), pcs("C", "D", "Eb", "F", "G", "Ab", "Bb"))
        XCTAssertEqual(try scale("harmonic-minor").pitchClasses(root: 0), pcs("C", "D", "Eb", "F", "G", "Ab", "B"))
        XCTAssertEqual(try scale("melodic-minor").pitchClasses(root: 0), pcs("C", "D", "Eb", "F", "G", "A", "B"))
        XCTAssertEqual(try scale("major-pentatonic").pitchClasses(root: 0), pcs("C", "D", "E", "G", "A"))
        XCTAssertEqual(try scale("minor-pentatonic").pitchClasses(root: 0), pcs("C", "Eb", "F", "G", "Bb"))
        XCTAssertEqual(try scale("blues").pitchClasses(root: 0), pcs("C", "Eb", "F", "Gb", "G", "Bb"))
        XCTAssertEqual(try scale("major-blues").pitchClasses(root: 0), pcs("C", "D", "Eb", "E", "G", "A"))
        XCTAssertEqual(try scale("mixolydian-sharp-11").pitchClasses(root: 0), pcs("C", "D", "E", "F#", "G", "A", "Bb"))
        XCTAssertEqual(try scale("super-locrian").pitchClasses(root: 0), pcs("C", "Db", "Eb", "E", "Gb", "Ab", "Bb"))
        XCTAssertEqual(try scale("diminished-half-whole").pitchClasses(root: 0), pcs("C", "Db", "Eb", "E", "F#", "G", "A", "Bb"))
        XCTAssertEqual(try scale("diminished-whole-half").pitchClasses(root: 0), pcs("C", "D", "Eb", "F", "Gb", "Ab", "A", "B"))
        XCTAssertEqual(try scale("bebop-dominant").pitchClasses(root: 0), pcs("C", "D", "E", "F", "G", "A", "Bb", "B"))
        XCTAssertEqual(try scale("bebop-major").pitchClasses(root: 0), pcs("C", "D", "E", "F", "G", "G#", "A", "B"))
        XCTAssertEqual(try scale("double-harmonic").pitchClasses(root: 0), pcs("C", "Db", "E", "F", "G", "Ab", "B"))
        XCTAssertEqual(try scale("phrygian-dominant").pitchClasses(root: 0), pcs("C", "Db", "E", "F", "G", "Ab", "Bb"))
        XCTAssertEqual(try scale("chromatic").pitchClasses(root: 0), Set(0...11))
    }

    func testChurchModesAreRotationsOfMajor() throws {
        // Each mode of C major starting on its own white key: all white keys.
        let white = pcs("C", "D", "E", "F", "G", "A", "B")
        XCTAssertEqual(try scale("dorian").pitchClasses(root: 2), white)
        XCTAssertEqual(try scale("phrygian").pitchClasses(root: 4), white)
        XCTAssertEqual(try scale("lydian").pitchClasses(root: 5), white)
        XCTAssertEqual(try scale("mixolydian").pitchClasses(root: 7), white)
        XCTAssertEqual(try scale("natural-minor").pitchClasses(root: 9), white)
        XCTAssertEqual(try scale("locrian").pitchClasses(root: 11), white)
    }

    func testWellKnownScalesInOtherKeys() throws {
        XCTAssertEqual(try scale("major").pitchClasses(root: 7), pcs("G", "A", "B", "C", "D", "E", "F#"))
        XCTAssertEqual(try scale("major").pitchClasses(root: 3), pcs("Eb", "F", "G", "Ab", "Bb", "C", "D"))
        XCTAssertEqual(try scale("natural-minor").pitchClasses(root: 4), pcs("E", "F#", "G", "A", "B", "C", "D"))
        XCTAssertEqual(try scale("harmonic-minor").pitchClasses(root: 9), pcs("A", "B", "C", "D", "E", "F", "G#"))
        XCTAssertEqual(try scale("melodic-minor").pitchClasses(root: 9), pcs("A", "B", "C", "D", "E", "F#", "G#"))
        XCTAssertEqual(try scale("minor-pentatonic").pitchClasses(root: 9), pcs("A", "C", "D", "E", "G"))
        XCTAssertEqual(try scale("major-pentatonic").pitchClasses(root: 6), pcs("F#", "G#", "A#", "C#", "D#"))
        XCTAssertEqual(try scale("blues").pitchClasses(root: 4), pcs("E", "G", "A", "Bb", "B", "D"))
        XCTAssertEqual(try scale("dorian").pitchClasses(root: 7), pcs("G", "A", "Bb", "C", "D", "E", "F"))
        XCTAssertEqual(try scale("mixolydian").pitchClasses(root: 10), pcs("Bb", "C", "D", "Eb", "F", "G", "Ab"))
    }

    func testRootIsNormalized() throws {
        let major = try scale("major")
        XCTAssertEqual(major.pitchClasses(root: 14), major.pitchClasses(root: 2))
        XCTAssertEqual(major.pitchClasses(root: -1), major.pitchClasses(root: 11))
    }

    // MARK: contains / isRoot / rowKind

    func testContainsAcrossOctaves() throws {
        let dMajor = try scale("major")
        for octave in 0...9 {
            XCTAssertTrue(dMajor.contains(pitch: 12 * octave + 2, root: 2))   // D
            XCTAssertTrue(dMajor.contains(pitch: 12 * octave + 6, root: 2))   // F#
            XCTAssertFalse(dMajor.contains(pitch: 12 * octave + 5, root: 2))  // F
        }
        XCTAssertTrue(dMajor.contains(pitch: 127, root: 7))   // G9 in G major
        XCTAssertTrue(dMajor.contains(pitch: 0, root: 0))
    }

    func testOutOfRangePitches() throws {
        let chromatic = try scale("chromatic")
        XCTAssertFalse(chromatic.contains(pitch: -1, root: 0))
        XCTAssertFalse(chromatic.contains(pitch: 128, root: 0))
        XCTAssertFalse(chromatic.isRoot(pitch: -12, root: 0))
        XCTAssertFalse(chromatic.isRoot(pitch: 132, root: 0))
        XCTAssertEqual(chromatic.rowKind(pitch: 128, root: 0), .outOfScale)
    }

    func testIsRoot() throws {
        let major = try scale("major")
        XCTAssertTrue(major.isRoot(pitch: 60, root: 0))
        XCTAssertTrue(major.isRoot(pitch: 69, root: 9))
        XCTAssertTrue(major.isRoot(pitch: 69, root: 21))
        XCTAssertFalse(major.isRoot(pitch: 61, root: 0))
    }

    func testRowKind() throws {
        let aMinor = try scale("natural-minor")
        XCTAssertEqual(RowKind.classify(pitch: 57, root: 9, scale: aMinor), .root)
        XCTAssertEqual(RowKind.classify(pitch: 60, root: 9, scale: aMinor), .inScale)
        XCTAssertEqual(RowKind.classify(pitch: 61, root: 9, scale: aMinor), .outOfScale)
        XCTAssertEqual(aMinor.rowKind(pitch: 69, root: 9), .root)
        let kinds = (60...71).map { aMinor.rowKind(pitch: $0, root: 9) }
        XCTAssertEqual(kinds.filter { $0 == .root }.count, 1)
        XCTAssertEqual(kinds.filter { $0 == .inScale }.count, 6)
        XCTAssertEqual(kinds.filter { $0 == .outOfScale }.count, 5)
    }

    func testBlackKeys() {
        let black = (60...71).filter { isBlackKey(pitch: $0) }
        XCTAssertEqual(black, [61, 63, 66, 68, 70])
        XCTAssertTrue(PitchClass.isBlackKey(pitch: 1))
        XCTAssertFalse(PitchClass.isBlackKey(pitch: 0))
        XCTAssertFalse(PitchClass.isBlackKey(pitch: 127))  // G9
        XCTAssertTrue(PitchClass.isBlackKey(pitch: -2))     // A#-ish
    }

    // MARK: Scale init / Codable

    func testInitNormalizesIntervals() {
        let s = Scale(id: "x", name: "X", intervals: [7, 4, 4, 16, -1])
        XCTAssertEqual(s.intervals, [0, 4, 7, 11])
    }

    func testCodableRoundTrip() throws {
        for scale in ScaleCatalog.all {
            let data = try JSONEncoder().encode(scale)
            XCTAssertEqual(try JSONDecoder().decode(Scale.self, from: data), scale)
        }
        let kind = try JSONDecoder().decode(RowKind.self, from: JSONEncoder().encode(RowKind.inScale))
        XCTAssertEqual(kind, .inScale)
    }
}
