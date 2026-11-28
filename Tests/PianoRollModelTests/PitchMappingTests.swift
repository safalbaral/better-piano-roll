import XCTest
@testable import PianoRollModel

final class PitchMappingTests: XCTestCase {
    func testRoundTrip() {
        let m = PitchMapping(rowHeight: 12, referencePitch: 60, referenceRowTopY: 500)
        XCTAssertEqual(m.rowTopY(forPitch: 61), 488)
        XCTAssertEqual(m.pitch(atY: 500), 60)
        XCTAssertEqual(m.pitch(atY: 511.9), 60)
        XCTAssertEqual(m.pitch(atY: 512), 59)
        XCTAssertEqual(m.pitch(atY: 499.9), 61)
    }
    func testVisiblePitches() {
        let g = PianoRollGeometry(gridFrame: CGRect(x: 100, y: 440, width: 800, height: 120), keyboardFrame: nil,
                                  pitch: PitchMapping(rowHeight: 12, referencePitch: 60, referenceRowTopY: 500), time: nil)
        XCTAssertEqual(g.visiblePitches, 56...65)
        XCTAssertEqual(g.rowRect(forPitch: 60), CGRect(x: 100, y: 500, width: 800, height: 12))
        XCTAssertNil(g.rowRect(forPitch: 70))
    }
}
