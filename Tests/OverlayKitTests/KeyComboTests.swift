import Carbon.HIToolbox
import XCTest
@testable import OverlayKit

final class KeyComboTests: XCTestCase {
    func testDisplayStringOrder() {
        let c = KeyCombo(keyCode: UInt16(kVK_ANSI_O), modifiers: [.command, .option, .control])
        // Layout-dependent letter; on any Latin layout O is O.
        XCTAssertEqual(c.displayString, "⌃⌥⌘O")
        XCTAssertEqual(KeyCombo(keyCode: UInt16(kVK_F5), modifiers: [.shift, .command]).displayString, "⇧⌘F5")
        XCTAssertEqual(KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.control]).displayString, "⌃Space")
        XCTAssertEqual(KeyCombo(keyCode: UInt16(kVK_LeftArrow), modifiers: [.option]).displayString, "⌥←")
    }

    func testUnknownKeyFallsBack() {
        XCTAssertFalse(KeyCombo.keyName(for: 0x7F).isEmpty)
    }

    func testCodableRoundTrip() throws {
        let c = KeyCombo(keyCode: 31, modifiers: [.control, .shift])
        let data = try JSONEncoder().encode(c)
        XCTAssertEqual(try JSONDecoder().decode(KeyCombo.self, from: data), c)
    }

    func testCarbonFlags() {
        let m: KeyCombo.Modifiers = [.control, .option, .shift, .command]
        XCTAssertEqual(m.carbonFlags, UInt32(controlKey | optionKey | shiftKey | cmdKey))
        XCTAssertEqual(KeyCombo.Modifiers(m.nsFlags), m)
    }

    func testValidity() {
        XCTAssertFalse(KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: []).isValidGlobalShortcut)
        XCTAssertFalse(KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [.shift]).isValidGlobalShortcut)
        XCTAssertTrue(KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [.option]).isValidGlobalShortcut)
        XCTAssertTrue(KeyCombo(keyCode: UInt16(kVK_F13), modifiers: []).isValidGlobalShortcut)
    }
}

@MainActor
final class HotKeyCenterTests: XCTestCase {
    // Obscure combos unlikely to be used by anything else on the machine.
    let a = KeyCombo(keyCode: UInt16(kVK_F19), modifiers: [.control, .option, .shift, .command])
    let b = KeyCombo(keyCode: UInt16(kVK_F18), modifiers: [.control, .option, .shift, .command])

    override func tearDown() async throws {
        await MainActor.run { HotKeyCenter.shared.unregisterAll() }
    }

    func testRegisterFireAndUnregister() throws {
        let center = HotKeyCenter.shared
        var fired = 0
        try center.register(a, for: "test.a") { fired += 1 }
        XCTAssertTrue(center.isActive("test.a"))
        XCTAssertFalse(center.isAvailable(a), "combo is held by us")
        center._simulatePress("test.a")
        XCTAssertEqual(fired, 1)
        center.unregister("test.a")
        XCTAssertNil(center.combo(for: "test.a"))
        XCTAssertTrue(center.isAvailable(a), "released to the system")
    }

    func testDuplicateComboIsRejected() throws {
        let center = HotKeyCenter.shared
        try center.register(a, for: "test.a") {}
        XCTAssertThrowsError(try center.register(a, for: "test.other") {}) { error in
            XCTAssertEqual(error as? HotKeyError, .alreadyTaken(a))
        }
    }

    func testInvalidComboIsRejected() {
        let bad = KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [.shift])
        XCTAssertThrowsError(try HotKeyCenter.shared.register(bad, for: "test.bad") {}) { error in
            XCTAssertEqual(error as? HotKeyError, .invalidCombo(bad))
        }
    }

    func testRebindKeepsHandlerAndIsAtomic() throws {
        let center = HotKeyCenter.shared
        var fired = 0
        try center.register(a, for: "test.a") { fired += 1 }
        try center.register(b, for: "test.b") {}
        // Rebinding onto a taken combo fails and leaves the old binding in place.
        XCTAssertThrowsError(try center.rebind("test.a", to: b))
        XCTAssertEqual(center.combo(for: "test.a"), a)
        XCTAssertTrue(center.isActive("test.a"))
        center.unregister("test.b")
        try center.rebind("test.a", to: b)
        XCTAssertEqual(center.combo(for: "test.a"), b)
        XCTAssertTrue(center.isAvailable(a), "old combo released")
        center._simulatePress("test.a")
        XCTAssertEqual(fired, 1)
    }

    func testSuspendReleasesAndResumeRestores() throws {
        let center = HotKeyCenter.shared
        var fired = 0
        try center.register(a, for: "test.a") { fired += 1 }
        center.suspend()
        XCTAssertFalse(center.isActive("test.a"))
        XCTAssertFalse(center.isAvailable(a), "still bound to an action, just released to the system")
        center._simulatePress("test.a")
        XCTAssertEqual(fired, 0, "suspended hot keys don't fire")
        center.resume()
        XCTAssertTrue(center.isActive("test.a"))
        center._simulatePress("test.a")
        XCTAssertEqual(fired, 1)
    }
}
