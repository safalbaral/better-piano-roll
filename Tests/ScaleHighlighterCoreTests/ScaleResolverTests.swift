import PianoRollModel
import ScaleKit
import XCTest
@testable import ScaleHighlighterCore

final class ScaleResolverTests: XCTestCase {
    private func settings(_ source: ScaleSource = .followLogic, fallback: FollowFallback = .lastFollowedThenManual,
                          manualRoot: Int = 7, manualScale: String = "dorian", last: FollowedScale? = nil) -> HighlighterSettings {
        var s = HighlighterSettings()
        s.source = source
        s.followFallback = fallback
        s.manualRoot = manualRoot
        s.manualScaleID = manualScale
        s.lastFollowed = last
        return s
    }

    private let dMinor = LogicScaleSetting(isOn: true, rootPitchClass: 2, displayedScaleName: "Minor")

    func testManualIgnoresLogic() {
        let r = ScaleResolver.resolve(settings: settings(.manual), logic: dMinor, hasSnapshot: true)
        XCTAssertEqual(r, .show(EffectiveScale(root: 7, scale: ScaleCatalog.scale(id: "dorian")!, origin: .manual)))
        XCTAssertNil(ScaleResolver.followedToRemember(r))
    }

    func testFollowsLogicViaCatalogMatch() {
        let r = ScaleResolver.resolve(settings: settings(), logic: dMinor, hasSnapshot: true)
        XCTAssertEqual(r.effective?.root, 2)
        XCTAssertEqual(r.effective?.scale.id, "natural-minor")
        XCTAssertEqual(r.effective?.origin, .logic)
        XCTAssertEqual(ScaleResolver.followedToRemember(r), FollowedScale(rootPitchClass: 2, scaleID: "natural-minor"))
    }

    func testLocalisedNameMatches() {
        let s = LogicScaleSetting(isOn: true, rootPitchClass: 9, displayedScaleName: "  Harmonisch Moll ")
        XCTAssertEqual(ScaleResolver.resolve(settings: settings(), logic: s, hasSnapshot: true).effective?.scale.id, "harmonic-minor")
    }

    // Every issue × every fallback.
    private let issues: [(LogicScaleSetting?, Bool, FollowIssue)] = [
        (nil, false, .noPianoRoll),
        (LogicScaleSetting(isOn: true, rootPitchClass: 2, displayedScaleName: "Dorian"), false, .noPianoRoll),
        (nil, true, .unreadable),
        (LogicScaleSetting(isOn: false, rootPitchClass: 2, displayedScaleName: "Dorian"), true, .scaleQuantizeOff),
        (LogicScaleSetting(isOn: true, rootPitchClass: nil, displayedScaleName: "Dorian"), true, .unreadable),
        (LogicScaleSetting(isOn: true, rootPitchClass: 2, displayedScaleName: nil), true, .unreadable),
        (LogicScaleSetting(isOn: true, rootPitchClass: 2, displayedScaleName: "   "), true, .unreadable),
        (LogicScaleSetting(isOn: true, rootPitchClass: 2, displayedScaleName: "Mystery"), true, .unknownScaleName("Mystery")),
    ]

    func testFallbackHide() {
        for (logic, has, issue) in issues {
            XCTAssertEqual(ScaleResolver.resolve(settings: settings(fallback: .hide), logic: logic, hasSnapshot: has),
                           .hidden(issue))
        }
    }

    func testFallbackManual() {
        let last = FollowedScale(rootPitchClass: 5, scaleID: "lydian")
        for (logic, has, issue) in issues {
            let r = ScaleResolver.resolve(settings: settings(fallback: .manual, last: last), logic: logic, hasSnapshot: has)
            XCTAssertEqual(r, .show(EffectiveScale(root: 7, scale: ScaleCatalog.scale(id: "dorian")!, origin: .manualFallback(issue))))
            XCTAssertNil(ScaleResolver.followedToRemember(r))
        }
    }

    func testFallbackLastFollowedWhenPresent() {
        let last = FollowedScale(rootPitchClass: 5, scaleID: "lydian")
        for (logic, has, issue) in issues {
            let r = ScaleResolver.resolve(settings: settings(last: last), logic: logic, hasSnapshot: has)
            XCTAssertEqual(r, .show(EffectiveScale(root: 5, scale: ScaleCatalog.scale(id: "lydian")!, origin: .lastFollowed(issue))))
        }
    }

    func testFallbackLastFollowedFallsToManualWhenNone() {
        for (logic, has, issue) in issues {
            let r = ScaleResolver.resolve(settings: settings(last: nil), logic: logic, hasSnapshot: has)
            XCTAssertEqual(r.effective?.origin, .manualFallback(issue))
            XCTAssertEqual(r.effective?.root, 7)
        }
        // Stale id in lastFollowed → manual.
        let stale = settings(last: FollowedScale(rootPitchClass: 1, scaleID: "gone"))
        XCTAssertEqual(ScaleResolver.resolve(settings: stale, logic: nil, hasSnapshot: true).effective?.origin, .manualFallback(.unreadable))
    }

    func testDescriptions() {
        let e = EffectiveScale(root: 1, scale: ScaleCatalog.scale(id: "major")!, origin: .logic)
        XCTAssertEqual(e.title(.sharps), "C♯ Major (Ionian)")
        XCTAssertEqual(e.title(.flats), "D♭ Major (Ionian)")
        XCTAssertEqual(e.originDescription, "From Logic's Scale Quantize")
        XCTAssertTrue(EffectiveScale(root: 0, scale: e.scale, origin: .lastFollowed(.scaleQuantizeOff)).originDescription.contains("Off"))
    }
}
