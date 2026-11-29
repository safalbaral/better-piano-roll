import Foundation
import ScaleKit
import XCTest
@testable import ScaleHighlighterCore

private final class MemoryStorage: SettingsStorage {
    var values: [String: Any] = [:]
    func data(forKey key: String) -> Data? { values[key] as? Data }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
}

final class SettingsTests: XCTestCase {
    func testDefaults() {
        let d = HighlighterSettings.defaults
        XCTAssertEqual(d.version, HighlighterSettings.currentVersion)
        XCTAssertTrue(d.overlayEnabled)
        XCTAssertEqual(d.source, .followLogic)
        XCTAssertEqual(d.followFallback, .lastFollowedThenManual)
        XCTAssertEqual(d.mode, .tint)
        XCTAssertEqual(d.shortcut, ShortcutSetting(keyCode: 0x01, modifiers: 0b1011))   // ⌃⌥⌘S
        XCTAssertNotNil(ScaleCatalog.scale(id: d.manualScaleID))
        XCTAssertNil(d.lastFollowed)
        // Subtle on a dark grid.
        XCTAssertLessThan(d.inScaleOpacity, 0.3)
        XCTAssertLessThan(d.rootOpacity, 0.35)
        XCTAssertEqual(d, d.sanitized())
    }

    func testRoundTrip() throws {
        var s = HighlighterSettings()
        s.source = .manual
        s.manualRoot = 10
        s.manualScaleID = "blues"
        s.lastFollowed = FollowedScale(rootPitchClass: 3, scaleID: "dorian")
        s.mode = .dim
        s.rootColor = RGBAColor(red: 0.1, green: 0.2, blue: 0.3)
        s.useBlackKeyColor = true
        s.markKeyboard = true
        s.accidentals = .flats
        s.overlayEnabled = false
        let data = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(HighlighterSettings.self, from: data), s)
    }

    func testClearedShortcutSurvives() throws {
        var s = HighlighterSettings()
        s.shortcut = nil
        let decoded = try JSONDecoder().decode(HighlighterSettings.self, from: JSONEncoder().encode(s))
        XCTAssertNil(decoded.shortcut)
    }

    func testMissingVersionAndFieldsUseDefaults() throws {
        let json = #"{"mode":"rootOnly","manualRoot":4}"#
        let s = try JSONDecoder().decode(HighlighterSettings.self, from: Data(json.utf8))
        XCTAssertEqual(s.version, HighlighterSettings.currentVersion)
        XCTAssertEqual(s.mode, .rootOnly)
        XCTAssertEqual(s.manualRoot, 4)
        XCTAssertEqual(s.source, .followLogic)
        XCTAssertEqual(s.shortcut, .defaultToggle)
        XCTAssertEqual(s.inScaleColor, HighlighterSettings.defaults.inScaleColor)
    }

    func testInvalidValuesAreSanitisedIndividually() throws {
        let json = #"""
        {"version":1,"mode":"sparkle","source":"followLogic","manualRoot":-1,"manualScaleID":"no-such-scale",
         "inScaleOpacity":7,"dimStrength":-3,"lastFollowed":{"rootPitchClass":14,"scaleID":"lydian"},
         "rootColor":{"red":2,"green":0.5,"blue":-1},"markKeyboard":"yes"}
        """#
        let s = try JSONDecoder().decode(HighlighterSettings.self, from: Data(json.utf8))
        XCTAssertEqual(s.mode, .tint)                  // unknown enum → default
        XCTAssertEqual(s.manualRoot, 11)               // normalised
        XCTAssertEqual(s.manualScaleID, "major")       // unknown id → default
        XCTAssertEqual(s.inScaleOpacity, 1)
        XCTAssertEqual(s.dimStrength, 0)
        XCTAssertEqual(s.lastFollowed, FollowedScale(rootPitchClass: 2, scaleID: "lydian"))
        XCTAssertEqual(s.rootColor, RGBAColor(red: 1, green: 0.5, blue: 0, alpha: 1))
        XCTAssertFalse(s.markKeyboard)                 // wrong type → default
    }

    func testStaleLastFollowedIsDropped() throws {
        let s = try JSONDecoder().decode(HighlighterSettings.self, from: Data(#"{"lastFollowed":{"rootPitchClass":1,"scaleID":"gone"}}"#.utf8))
        XCTAssertNil(s.lastFollowed)
    }

    func testFutureVersionStillReadsKnownFields() throws {
        let s = try JSONDecoder().decode(HighlighterSettings.self, from: Data(#"{"version":99,"mode":"dim","newThing":true}"#.utf8))
        XCTAssertEqual(s.mode, .dim)
        XCTAssertEqual(s.version, HighlighterSettings.currentVersion)
    }

    func testStoreLoadSaveAndCorruption() {
        let storage = MemoryStorage()
        let store = SettingsStore(storage: storage)
        XCTAssertEqual(store.load(), .defaults)                // nothing stored
        var s = HighlighterSettings()
        s.mode = .dim
        store.save(s)
        XCTAssertEqual(store.load(), s)
        storage.values[SettingsStore.defaultsKey] = Data("garbage".utf8)
        XCTAssertEqual(store.load(), .defaults)                // corrupt → defaults
        storage.values[SettingsStore.defaultsKey] = "not data"
        XCTAssertEqual(store.load(), .defaults)
    }

    func testDiagnosticsStatusProblem() {
        XCTAssertEqual(Diagnostics.statusProblem(status: .tracking, accessibilityGranted: false, snapshot: nil), "Accessibility access needed")
        XCTAssertEqual(Diagnostics.statusProblem(status: .hostNotRunning, accessibilityGranted: true, snapshot: nil), "Logic Pro isn’t running")
        XCTAssertEqual(Diagnostics.statusProblem(status: .pianoRollNotFound, accessibilityGranted: true, snapshot: nil), "Open a piano roll in Logic")
        XCTAssertNotNil(Diagnostics.statusProblem(status: .accessibilityPermissionMissing, accessibilityGranted: true, snapshot: nil))
    }

    func testDiagnosticsReport() {
        let snap = PreviewScene.snapshot(frame: CGRect(x: 0, y: 0, width: 300, height: 100), keyboardWidth: 30, rowHeight: 10,
                                         centerPitch: 60, pointsPerBeat: 20, firstBeat: 0,
                                         scale: .init(isOn: true, rootPitchClass: 0, displayedScaleName: "Major"), windowID: 42)
        let text = Diagnostics.report(status: .tracking, snapshot: snap, resolution: nil, overlayShown: true, planRects: 3)
        XCTAssertTrue(text.contains("status=tracking"))
        XCTAssertTrue(text.contains("windowID=42"))
        XCTAssertTrue(text.contains("name=Major"))
        XCTAssertTrue(Diagnostics.report(status: .hostNotRunning, snapshot: nil, resolution: nil, overlayShown: false, planRects: 0)
            .contains("snapshot: nil"))
    }
}
