import CoreGraphics
import XCTest
@testable import OverlayKit

final class ScreenCoordinatesTests: XCTestCase {
    // Primary display 1512x982 at Quartz (0,0)-(1512,982).
    let h: CGFloat = 982

    func testPrimaryDisplayRect() {
        let tl = CGRect(x: 100, y: 50, width: 200, height: 30)
        XCTAssertEqual(ScreenCoordinates.appKitRect(fromTopLeft: tl, primaryScreenHeight: h),
                       CGRect(x: 100, y: 982 - 80, width: 200, height: 30))
    }

    func testFullPrimaryScreenMapsToItself() {
        let full = CGRect(x: 0, y: 0, width: 1512, height: 982)
        XCTAssertEqual(ScreenCoordinates.appKitRect(fromTopLeft: full, primaryScreenHeight: h), full)
    }

    func testSecondaryDisplayAbovePrimary() {
        // 2560x1440 display arranged directly above: Quartz y in -1440...0, AppKit y in 982...2422.
        let tl = CGRect(x: 10, y: -1440, width: 2560, height: 1440)
        XCTAssertEqual(ScreenCoordinates.appKitRect(fromTopLeft: tl, primaryScreenHeight: h),
                       CGRect(x: 10, y: 982, width: 2560, height: 1440))
    }

    func testSecondaryDisplayBelowAndLeftOfPrimary() {
        // 1920x1080 display below-left: Quartz origin (-1920, 982), AppKit origin (-1920, -1080).
        let tl = CGRect(x: -1920, y: 982, width: 1920, height: 1080)
        XCTAssertEqual(ScreenCoordinates.appKitRect(fromTopLeft: tl, primaryScreenHeight: h),
                       CGRect(x: -1920, y: -1080, width: 1920, height: 1080))
    }

    func testTallerSecondaryDisplayToTheRight() {
        // A window near the bottom of a 1600-tall display to the right, top-aligned with primary.
        let tl = CGRect(x: 1600, y: 1500, width: 300, height: 80)
        XCTAssertEqual(ScreenCoordinates.appKitRect(fromTopLeft: tl, primaryScreenHeight: h),
                       CGRect(x: 1600, y: 982 - 1580, width: 300, height: 80))
    }

    func testRoundTrip() {
        let rects = [CGRect(x: 1.5, y: -33.25, width: 640.5, height: 0.5),
                     CGRect(x: -800, y: 1200, width: 10, height: 999)]
        for r in rects {
            let back = ScreenCoordinates.topLeftRect(
                fromAppKit: ScreenCoordinates.appKitRect(fromTopLeft: r, primaryScreenHeight: h), primaryScreenHeight: h)
            XCTAssertEqual(back, r)
        }
    }

    func testNonStandardRectIsStandardized() {
        let flipped = CGRect(x: 300, y: 80, width: -200, height: -30) // same as (100,50,200,30)
        XCTAssertEqual(ScreenCoordinates.appKitRect(fromTopLeft: flipped, primaryScreenHeight: h),
                       CGRect(x: 100, y: 902, width: 200, height: 30))
    }

    func testPoints() {
        XCTAssertEqual(ScreenCoordinates.appKitPoint(fromTopLeft: CGPoint(x: 5, y: 0), primaryScreenHeight: h),
                       CGPoint(x: 5, y: 982))
        XCTAssertEqual(ScreenCoordinates.topLeftPoint(fromAppKit: CGPoint(x: 5, y: -10), primaryScreenHeight: h),
                       CGPoint(x: 5, y: 992))
    }

    func testLivePrimaryHeightMatchesMainDisplay() {
        XCTAssertGreaterThan(ScreenCoordinates.primaryScreenHeight, 0)
        XCTAssertEqual(ScreenCoordinates.primaryScreenHeight, CGDisplayBounds(CGMainDisplayID()).height)
    }
}
