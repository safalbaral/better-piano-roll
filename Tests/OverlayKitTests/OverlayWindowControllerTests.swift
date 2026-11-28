import AppKit
import PianoRollModel
import XCTest
@testable import OverlayKit

@MainActor
final class OverlayWindowControllerTests: XCTestCase {
    func testPanelConfiguration() {
        let c = OverlayWindowController()
        let p = c.panel
        XCTAssertFalse(p.canBecomeKey)
        XCTAssertFalse(p.canBecomeMain)
        XCTAssertTrue(p.ignoresMouseEvents)
        XCTAssertFalse(p.isOpaque)
        XCTAssertFalse(p.hasShadow)
        XCTAssertFalse(p.hidesOnDeactivate)
        XCTAssertTrue(p.isExcludedFromWindowsMenu)
        XCTAssertTrue(p.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(p.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]))
        c.invalidate()
    }

    func testUpdateConvertsFrameAndIsIdempotent() {
        let c = OverlayWindowController()
        let tl = CGRect(x: 120, y: 200, width: 400, height: 300)
        c.update(frame: tl, hostWindowID: nil)
        let expected = ScreenCoordinates.appKitRect(fromTopLeft: tl)
        XCTAssertEqual(c.panel.frame, expected)
        XCTAssertEqual(c.localRect(fromGlobal: CGRect(x: 130, y: 210, width: 5, height: 5)),
                       CGRect(x: 10, y: 10, width: 5, height: 5))
        // Same frame again: no change; content view still sized to panel.
        c.update(frame: tl, hostWindowID: nil)
        XCTAssertEqual(c.panel.frame, expected)
        XCTAssertEqual(c.panel.contentView?.frame.size, expected.size)
        c.invalidate()
    }

    func testShowHideAndFallbackLevel() {
        let c = OverlayWindowController()
        c.update(frame: CGRect(x: 0, y: 100, width: 50, height: 50), hostWindowID: nil)
        c.show()
        XCTAssertTrue(c.panel.isVisible)
        XCTAssertEqual(c.panel.level, .floating)
        XCTAssertEqual(c.orderingMode, .fallbackLevel)
        c.hide()
        XCTAssertFalse(c.panel.isVisible)
        c.invalidate()
    }

    func testRegionHitTestingLastWins() {
        let c = OverlayWindowController()
        c.update(frame: CGRect(x: 0, y: 0, width: 500, height: 500), hostWindowID: nil)
        c.setInteractiveRegions([CGRect(x: 10, y: 10, width: 100, height: 100),
                                 CGRect(x: 50, y: 50, width: 100, height: 100)])
        XCTAssertEqual(c.region(at: CGPoint(x: 20, y: 20)), 0)
        XCTAssertEqual(c.region(at: CGPoint(x: 60, y: 60)), 1)
        XCTAssertNil(c.region(at: CGPoint(x: 300, y: 300)))
        XCTAssertNil(c.region(at: CGPoint(x: 600, y: 20)), "outside the overlay frame")
        c.interactiveHitTest = { $0.x > 400 ? 7 : nil }
        XCTAssertEqual(c.region(at: CGPoint(x: 450, y: 450)), 7)
        c.invalidate()
    }

    func testPointerStateMachineTogglesClickThrough() {
        let c = OverlayWindowController()
        c.update(frame: CGRect(x: 0, y: 0, width: 500, height: 500), hostWindowID: nil)
        c.show()
        var events: [OverlayPointerEvent.Kind] = []
        var regions: [Int?] = []
        c.onPointerEvent = { events.append($0.kind); regions.append($0.region) }
        c.setInteractiveRegions([CGRect(x: 10, y: 10, width: 100, height: 100)])
        events.removeAll(); regions.removeAll() // drop whatever the real pointer position produced

        c.evaluatePointer(CGPoint(x: 300, y: 300))
        XCTAssertFalse(c.isCapturingMouse)
        c.evaluatePointer(CGPoint(x: 20, y: 20))
        XCTAssertTrue(c.isCapturingMouse, "pointer over region -> panel takes the mouse")
        c.evaluatePointer(CGPoint(x: 30, y: 30))
        c.evaluatePointer(CGPoint(x: 300, y: 300))
        XCTAssertFalse(c.isCapturingMouse, "pointer left -> click-through again")
        XCTAssertEqual(events.suffix(3), [.entered, .moved, .exited])
        XCTAssertEqual(regions.suffix(3), [0, 0, nil])

        // Clearing regions always restores click-through.
        c.evaluatePointer(CGPoint(x: 20, y: 20))
        XCTAssertTrue(c.isCapturingMouse)
        c.setInteractiveRegions([])
        XCTAssertFalse(c.isCapturingMouse)
        XCTAssertEqual(events.last, .exited)

        // Hiding also restores click-through.
        c.setInteractiveRegions([CGRect(x: 10, y: 10, width: 100, height: 100)])
        c.evaluatePointer(CGPoint(x: 20, y: 20))
        XCTAssertTrue(c.isCapturingMouse)
        c.hide()
        XCTAssertFalse(c.isCapturingMouse)
        c.invalidate()
    }

    func testUnknownHostWindowIsReportedOffScreen() {
        XCTAssertEqual(OverlayWindowController.orderingStatus(of: 1, overlayFrame: .zero, host: 0xFFFF_FFF0),
                       .hostNotOnScreen)
    }

    func testStaleHostWindowParksOverlayInsteadOfFloating() {
        let c = OverlayWindowController()
        c.update(frame: CGRect(x: 0, y: 100, width: 50, height: 50), hostWindowID: 0xFFFF_FFF0)
        c.show()
        XCTAssertTrue(c.isShown)
        XCTAssertTrue(c.isSuspendedForMissingHost)
        XCTAssertFalse(c.panel.isVisible, "must not float over other apps with a host window that isn't on screen")
        // Dropping the host ID falls back to the floating level and becomes visible.
        c.update(frame: CGRect(x: 0, y: 100, width: 50, height: 50), hostWindowID: nil)
        XCTAssertTrue(c.panel.isVisible)
        XCTAssertFalse(c.isSuspendedForMissingHost)
        c.invalidate()
    }

    func testApproximatelyEqual() {
        XCTAssertTrue(OverlayWindowController.approximatelyEqual(CGRect(x: 1, y: 1, width: 1, height: 1),
                                                                 CGRect(x: 1.0001, y: 1, width: 1, height: 1)))
        XCTAssertFalse(OverlayWindowController.approximatelyEqual(CGRect(x: 1, y: 1, width: 1, height: 1),
                                                                  CGRect(x: 1.5, y: 1, width: 1, height: 1)))
        XCTAssertFalse(OverlayWindowController.approximatelyEqual(.null, .zero))
    }
}

@MainActor
final class HostAppMonitorTests: XCTestCase {
    func testBundleIdentifierMapping() {
        XCTAssertEqual(HostAppMonitor.host(forBundleIdentifier: "com.apple.logic10"), .logicPro)
        XCTAssertEqual(HostAppMonitor.host(forBundleIdentifier: "com.apple.mobilelogic"), .logicPro)
        XCTAssertEqual(HostAppMonitor.host(forBundleIdentifier: "com.apple.garageband10"), .garageBand)
        XCTAssertNil(HostAppMonitor.host(forBundleIdentifier: "com.apple.Safari"))
        XCTAssertNil(HostAppMonitor.host(forBundleIdentifier: nil))
    }

    func testStartComputesStateWithoutTimers() {
        let m = HostAppMonitor()
        m.start()
        XCTAssertTrue(m.isMonitoring)
        // Consistency: frontmost (if any) is one of the running hosts.
        if let f = m.state.frontmost { XCTAssertTrue(m.state.running.contains(f)) }
        m.stop()
        XCTAssertFalse(m.isMonitoring)
    }
}

@MainActor
final class LoginItemAndPermissionTests: XCTestCase {
    func testLoginItemUnbundledIsSafe() {
        // xctest runs unbundled from our point of view (bundle is xctest's, not an .app we own),
        // so only assert that calls don't crash and are consistent.
        if !LoginItem.isAvailable {
            XCTAssertEqual(LoginItem.status, .unavailable)
            XCTAssertThrowsError(try LoginItem.setEnabled(true))
        }
    }

    func testAccessibilityObserverStartsAndCancels() {
        let o = AccessibilityPermission.observe(interval: 0.2) { _ in }
        XCTAssertEqual(o.isGranted, AccessibilityPermission.isGranted)
        o.cancel()
    }
}
