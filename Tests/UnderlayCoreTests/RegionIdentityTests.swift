import XCTest
@testable import UnderlayCore

final class RegionIdentityTests: XCTestCase {
    func testSameRegionAcrossZoomJitter() {
        let b = RegionBucket(id: "x", name: "Inst 2", unitRange: 0.0001...0.0079, notes: [], lastSeen: Date())
        XCTAssertTrue(RegionBucket.isSameRegion(b, name: "Inst 2", unitRange: 0.0005...0.0083))
        XCTAssertFalse(RegionBucket.isSameRegion(b, name: "Inst 2", unitRange: 0.0079...0.0157))   // next bar
        XCTAssertFalse(RegionBucket.isSameRegion(b, name: "Other", unitRange: 0.0001...0.0079))
        XCTAssertFalse(RegionBucket.isSameRegion(b, name: "Inst 2", unitRange: nil))
    }
}
