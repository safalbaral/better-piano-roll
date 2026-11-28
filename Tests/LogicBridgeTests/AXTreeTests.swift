import ApplicationServices
import CoreGraphics
import XCTest
@testable import LogicBridge

final class AXNodeCodingTests: XCTestCase {
    func testJSONRoundTrip() throws {
        var root = Fixtures.window
        root.attributes = ["AXEnabled": "true"]
        root.actions = ["AXRaise"]
        root.truncation = .childLimit
        root.error = "elementGone"
        let data = try JSONEncoder().encode(root)
        let back = try JSONDecoder().decode(AXNode.self, from: data)
        XCTAssertEqual(back, root)
    }

    func testCompactEncoding() throws {
        let n = AXNode(role: "AXButton", axDescription: "Play", frame: CGRect(x: 1, y: 2, width: 3, height: 4), childCount: 0)
        let json = String(decoding: try JSONEncoder().encode(n), as: UTF8.self)
        XCTAssertTrue(json.contains("\"description\":\"Play\""))
        XCTAssertTrue(json.contains("\"frame\":{"))
        XCTAssertFalse(json.contains("children"), "empty children omitted")
        XCTAssertFalse(json.contains("title"), "nil fields omitted")
    }

    func testDecodeHandWrittenFixture() throws {
        let json = """
        {"role":"AXWindow","title":"W","frame":{"x":0,"y":0,"w":100,"h":50},"childCount":5,"truncation":"childLimit",
         "children":[{"role":"AXButton","description":"OK"}]}
        """
        let n = try JSONDecoder().decode(AXNode.self, from: Data(json.utf8))
        XCTAssertEqual(n.frame, CGRect(x: 0, y: 0, width: 100, height: 50))
        XCTAssertEqual(n.children.first?.axDescription, "OK")
        XCTAssertEqual(n.omittedChildCount, 4)
        XCTAssertEqual(n.truncation, .childLimit)
    }

    func testCaptureResultRoundTrip() throws {
        let r = AXCapture.capture(Fixtures.window, limits: AXCaptureLimits(maxDepth: 2))
        var withMeta = r
        withMeta.metadata = ["app": "Test"]
        let back = try JSONDecoder().decode(AXCaptureResult.self, from: JSONEncoder().encode(withMeta))
        XCTAssertEqual(back, withMeta)
    }

    func testIndexPathSubscript() {
        XCTAssertEqual(Fixtures.window[path: [1, 1, 0]]?.axDescription, "Keyboard")
        XCTAssertNil(Fixtures.window[path: [9]])
        XCTAssertEqual(Fixtures.window.subtreeNodeCount, 12)
    }
}

final class AXCaptureTests: XCTestCase {
    func testCompleteCaptureOfFixture() {
        let r = AXCapture.capture(Fixtures.window, limits: AXCaptureLimits())
        XCTAssertFalse(r.isTruncated)
        XCTAssertEqual(r.nodeCount, 12)
        XCTAssertEqual(r.root.children[1].children[1].axDescription, "Editor")
        XCTAssertEqual(r.root.childCount, 2)
    }

    func testDepthLimitRecordsCountsButDoesNotFetch() {
        let c = FakeElement.Counter()
        let tree = Fixtures.fakeTree(depth: 4, fanout: 2, counter: c)
        let r = AXCapture.capture(tree, limits: AXCaptureLimits(maxDepth: 2, timeBudget: nil))
        XCTAssertEqual(r.nodeCount, 1 + 2 + 4)
        XCTAssertEqual(r.truncationReasons, [.depthLimit])
        let leaf = r.root.children[0].children[0]
        XCTAssertEqual(leaf.childCount, 2, "child count known at the depth limit")
        XCTAssertTrue(leaf.children.isEmpty)
        XCTAssertEqual(leaf.truncation, .depthLimit)
        XCTAssertEqual(c.childFetches, 3, "only root and depth-1 nodes fetched children")
    }

    func testMaxChildrenPerNodeOnlyFetchesThatMany() {
        let c = FakeElement.Counter()
        let notes = (0..<5000).map { FakeElement("AXLayoutItem", title: "n\($0)", counter: c) }
        let grid = FakeElement("AXLayoutArea", counter: c, notes)
        let r = AXCapture.capture(grid, limits: AXCaptureLimits(maxChildrenPerNode: 50, timeBudget: nil))
        XCTAssertEqual(r.root.children.count, 50)
        XCTAssertEqual(r.root.childCount, 5000)
        XCTAssertEqual(r.root.omittedChildCount, 4950)
        XCTAssertEqual(r.root.truncation, .childLimit)
        XCTAssertEqual(c.maxLimitRequested, 50)
        XCTAssertEqual(c.fieldReads, 51)
    }

    func testNodeLimitIsBreadthFirst() {
        let c = FakeElement.Counter()
        let tree = Fixtures.fakeTree(depth: 3, fanout: 3, counter: c)   // 1 + 3 + 9 + 27
        let r = AXCapture.capture(tree, limits: AXCaptureLimits(maxNodes: 10, timeBudget: nil))
        XCTAssertEqual(r.nodeCount, 10)
        XCTAssertTrue(r.truncationReasons.contains(.nodeLimit))
        XCTAssertEqual(r.root.children.count, 3, "upper level complete")
        XCTAssertEqual(r.root.children.map { $0.children.count }, [3, 3, 0])
        XCTAssertEqual(r.root.children[2].truncation, .nodeLimit)
        XCTAssertEqual(r.root.subtreeNodeCount, r.nodeCount)
    }

    func testTimeBudgetStopsCapture() {
        let c = FakeElement.Counter()
        let tree = Fixtures.fakeTree(depth: 3, fanout: 4, counter: c)
        var t: UInt64 = 0
        // Each clock read advances 0.1 s; budget 1 s.
        let r = AXCapture.capture(tree, limits: AXCaptureLimits(timeBudget: 1.0), clock: { t += 100_000_000; return t })
        XCTAssertTrue(r.truncationReasons.contains(.timeBudget))
        XCTAssertLessThan(r.nodeCount, 1 + 4 + 16 + 64)
        XCTAssertGreaterThan(r.nodeCount, 1)
        XCTAssertGreaterThan(r.elapsedSeconds, 0.9)
    }

    func testSkippedRole() {
        let c = FakeElement.Counter()
        let app = FakeElement("AXApplication", counter: c, [
            FakeElement("AXMenuBar", counter: c, [FakeElement("AXMenuBarItem", counter: c)]),
            FakeElement("AXWindow", counter: c, [FakeElement("AXButton", counter: c)]),
        ])
        let r = AXCapture.capture(app, limits: AXCaptureLimits(timeBudget: nil, skipChildrenOfRoles: ["AXMenuBar"]))
        XCTAssertEqual(r.root.children[0].truncation, .skippedRole)
        XCTAssertEqual(r.root.children[0].childCount, 1)
        XCTAssertEqual(r.root.children[1].children.count, 1)
        XCTAssertEqual(r.truncationReasons, [.skippedRole])
    }

    func testUnresponsiveHostAbortsWalk() {
        let c = FakeElement.Counter()
        let tree = FakeElement("AXWindow", counter: c, [
            FakeElement("AXGroup", counter: c, [FakeElement("AXButton", counter: c)]),
            FakeElement("AXGroup", error: .hostUnresponsive, counter: c),
            FakeElement("AXGroup", counter: c, [FakeElement("AXButton", counter: c)]),
        ])
        let r = AXCapture.capture(tree, limits: AXCaptureLimits(timeBudget: nil))
        XCTAssertEqual(r.truncationReasons, [.hostUnresponsive])
        XCTAssertEqual(r.root.children.count, 2, "stopped right after the unresponsive element")
        XCTAssertEqual(r.root.children[1].error, "hostUnresponsive")
        XCTAssertTrue(r.root.children[0].children.isEmpty)
        XCTAssertEqual(c.childFetches, 1)
    }

    func testGoneElementIsRecordedButNotExpanded() {
        let c = FakeElement.Counter()
        let tree = FakeElement("AXWindow", counter: c, [
            FakeElement("AXGroup", error: .elementGone, counter: c, [FakeElement("AXButton", counter: c)]),
            FakeElement("AXGroup", counter: c, [FakeElement("AXButton", counter: c)]),
        ])
        let r = AXCapture.capture(tree, limits: AXCaptureLimits(timeBudget: nil))
        XCTAssertFalse(r.isTruncated)
        XCTAssertEqual(r.root.children[0].error, "elementGone")
        XCTAssertEqual(r.root.children[1].children.count, 1)
    }
}

final class AXQueryTests: XCTestCase {
    let root = Fixtures.window

    func testFirstAndAllDescendantsBreadthFirst() {
        let groups = root.descendants(where: AXPredicate.role("AXGroup"))
        XCTAssertEqual(groups.map(\.axDescription), ["Toolbar", "Tracks", "Editor", "Keyboard"])
        XCTAssertEqual(root.firstDescendant(where: AXPredicate.text(contains: "grid"))?.role, "AXLayoutArea")
        XCTAssertNil(root.firstDescendant(where: { $0 == root }), "root is not its own descendant")
    }

    func testMaxResultsAndDepthAndVisitedLimits() {
        XCTAssertEqual(root.descendants(maxResults: 2, where: { _ in true }).count, 2)
        XCTAssertNil(root.firstDescendant(limits: AXQueryLimits(maxDepth: 3), where: AXPredicate.role("AXLayoutItem")))
        XCTAssertNotNil(root.firstDescendant(limits: AXQueryLimits(maxDepth: 5), where: AXPredicate.role("AXLayoutItem")))
        XCTAssertEqual(root.descendants(limits: AXQueryLimits(maxVisited: 4), where: { _ in true }).count, 4)
    }

    func testMaxChildrenPerNodeOnLiveLikeTree() {
        let c = FakeElement.Counter()
        let big = FakeElement("AXLayoutArea", counter: c, (0..<1000).map { FakeElement("AXLayoutItem", title: "\($0)", counter: c) })
        let found = big.descendants(limits: AXQueryLimits(maxChildrenPerNode: 10), where: { _ in true })
        XCTAssertEqual(found.count, 10)
        XCTAssertEqual(c.maxLimitRequested, 10)
    }

    func testMatchCarriesAncestorsAndPath() throws {
        let m = try XCTUnwrap(root.firstMatch(where: AXPredicate.text(contains: "E3")))
        XCTAssertEqual(m.indexPath, [1, 1, 1, 0, 1])
        XCTAssertEqual(m.ancestors.map(\.role), ["AXWindow", "AXSplitGroup", "AXGroup", "AXScrollArea", "AXLayoutArea"])
        XCTAssertEqual(m.parent?.axDescription, "Grid")
        XCTAssertEqual(root[path: m.indexPath], m.element)
    }

    func testDescendIntoPrunes() {
        let found = root.descendants(descendInto: { $0.role != "AXSplitGroup" }, where: AXPredicate.role("AXGroup"))
        XCTAssertEqual(found.map(\.axDescription), ["Toolbar"])
    }

    func testNearestSiblingByGeometry() throws {
        let scroll = try XCTUnwrap(root.firstMatch(where: AXPredicate.role("AXScrollArea")))
        XCTAssertEqual(scroll.nearestSibling(.left)?.axDescription, "Keyboard")
        XCTAssertNil(scroll.nearestSibling(.right))
        let c3 = try XCTUnwrap(root.firstMatch(where: AXPredicate.text(contains: "C3")))
        // E3 is to the right but above (no vertical overlap) → no strict "right" neighbour.
        XCTAssertNil(c3.nearestSibling(.right))
        XCTAssertEqual(c3.nearestSibling(.above)?.axDescription, nil)
        XCTAssertEqual(c3.nearestSibling(.any)?.axDescription, "E3")
    }

    func testGeometryGap() {
        let ref = CGRect(x: 100, y: 100, width: 100, height: 100)
        XCTAssertEqual(AXGeometry.gap(from: ref, to: CGRect(x: 0, y: 120, width: 90, height: 10), direction: .left), 10)
        XCTAssertNil(AXGeometry.gap(from: ref, to: CGRect(x: 0, y: 300, width: 90, height: 10), direction: .left))
        XCTAssertEqual(AXGeometry.gap(from: ref, to: CGRect(x: 0, y: 300, width: 90, height: 10), direction: .left, requireOverlap: false), 10)
        XCTAssertEqual(AXGeometry.gap(from: ref, to: CGRect(x: 120, y: 40, width: 10, height: 50), direction: .above), 10)
        XCTAssertEqual(AXGeometry.gap(from: ref, to: CGRect(x: 120, y: 230, width: 10, height: 50), direction: .below), 30)
        XCTAssertEqual(AXGeometry.gap(from: ref, to: CGRect(x: 230, y: 240, width: 10, height: 10), direction: .any), 50)
        XCTAssertEqual(AXGeometry.gap(from: ref, to: CGRect(x: 150, y: 150, width: 10, height: 10), direction: .any), 0)
    }
}

final class AXTreeReportTests: XCTestCase {
    func testFindIsCaseInsensitiveAndReturnsPaths() {
        let found = AXTreeReport.find("scale quantize", in: Fixtures.window)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].indexPath, [0, 0])
        XCTAssertEqual(found[0].chain.map(\.role), ["AXWindow", "AXGroup", "AXPopUpButton"])
        let text = AXTreeReport.formatFound(found, query: "scale quantize")
        XCTAssertTrue(text.contains("desc=\"Scale Quantize\""))
        XCTAssertTrue(text.contains("(500,5 80x30)"))
        XCTAssertTrue(AXTreeReport.find("nothing-here", in: Fixtures.window).isEmpty)
        XCTAssertEqual(AXTreeReport.find("off", in: Fixtures.window).count, 1, "matches values too")
    }

    func testHistogram() {
        let h = AXTreeReport.roleHistogram(Fixtures.window)
        XCTAssertEqual(h.first?.role, "AXGroup")
        XCTAssertEqual(h.first?.count, 4)
        XCTAssertEqual(h.first?.examples.count, 3)
        let items = h.first { $0.role == "AXLayoutItem" }
        XCTAssertEqual(items?.count, 3)
        XCTAssertEqual(items?.maxSize, CGSize(width: 40, height: 10))
        XCTAssertTrue(AXTreeReport.formatHistogram(h).contains("AXLayoutItem"))
    }

    func testOutlineShowsFramesCountsAndTruncation() {
        var n = Fixtures.window
        n.children[1].childCount = 7
        n.children[1].truncation = .childLimit
        let o = AXTreeReport.outline(n)
        let lines = o.split(separator: "\n")
        XCTAssertEqual(lines.count, 12)
        XCTAssertTrue(lines[0].hasPrefix("AXWindow \"Song - Tracks\" (0,0 1000x800) [2 ch]"))
        XCTAssertTrue(o.contains("✂︎+5 childLimit"))
        XCTAssertTrue(lines[2].hasPrefix("    AXPopUpButton"))
        let cut = AXTreeReport.outline(n, maxLines: 3)
        XCTAssertTrue(cut.contains("outline cut at 3 lines"))
    }
}

final class AXMiscTests: XCTestCase {
    func testErrorMapping() {
        XCTAssertNil(AXReadError(.noValue))
        XCTAssertNil(AXReadError(.attributeUnsupported))
        XCTAssertNil(AXReadError(.success))
        XCTAssertEqual(AXReadError(.apiDisabled), .notTrusted)
        XCTAssertEqual(AXReadError(.invalidUIElement), .elementGone)
        XCTAssertEqual(AXReadError(.cannotComplete), .hostUnresponsive)
        XCTAssertEqual(AXReadError(serialized: AXReadError.elementGone.description), .elementGone)
    }

    func testValueFormatting() {
        XCTAssertEqual(AXValueFormatting.describe("hi" as CFString), "hi")
        XCTAssertEqual(AXValueFormatting.describe(kCFBooleanTrue), "true")
        XCTAssertEqual(AXValueFormatting.describe(NSNumber(value: 3)), "3")
        XCTAssertEqual(AXValueFormatting.describe(NSNumber(value: 0.25)), "0.25")
        XCTAssertEqual(AXValueFormatting.describe(AXElement.axValue(CGRect(x: 1, y: 2, width: 3, height: 4))), "(1,2 3x4)")
        XCTAssertEqual(AXValueFormatting.describe(AXElement.axValue(CGPoint(x: 5, y: 6))), "{5, 6}")
        XCTAssertEqual(AXValueFormatting.describe([1, 2] as CFArray), "<array 2>")
        XCTAssertEqual(CGPoint.fromAX(AXElement.axValue(CGPoint(x: 5, y: 6))), CGPoint(x: 5, y: 6))
        XCTAssertNil(CGSize.fromAX(AXElement.axValue(CGPoint(x: 5, y: 6))))
        XCTAssertEqual([String].fromAX(["a", "b"] as CFArray), ["a", "b"])
    }

    func testHostCatalog() {
        XCTAssertEqual(HostCatalog.kind(forBundleID: "com.apple.mobilelogic"), .logicPro)
        XCTAssertEqual(HostCatalog.kind(forBundleID: "com.apple.logic10"), .logicPro)
        XCTAssertEqual(HostCatalog.kind(forBundleID: "com.apple.garageband10"), .garageBand)
        XCTAssertNil(HostCatalog.kind(forBundleID: "com.apple.finder"))
        XCTAssertEqual(HostCatalog.bundleIDs(forQuery: "Logic"), ["com.apple.mobilelogic", "com.apple.logic10"])
        XCTAssertEqual(HostCatalog.bundleIDs(forQuery: "com.x.y"), ["com.x.y"])
    }

    func testPreferredHost() {
        let lp = RunningHost(pid: 1, bundleID: HostCatalog.logicProClassic, kind: .logicPro, isActive: false)
        let gb = RunningHost(pid: 2, bundleID: HostCatalog.garageBand, kind: .garageBand, isActive: false)
        let cs = RunningHost(pid: 3, bundleID: HostCatalog.logicProCreatorStudio, kind: .logicPro, isActive: false)
        XCTAssertEqual(RunningHost.preferred(among: [gb, lp, cs], currentPID: nil)?.pid, 3)
        XCTAssertEqual(RunningHost.preferred(among: [gb, lp, cs], currentPID: 2)?.pid, 2)
        var gbActive = gb; gbActive.isActive = true
        XCTAssertEqual(RunningHost.preferred(among: [lp, gbActive], currentPID: 1)?.pid, 2)
        XCTAssertNil(RunningHost.preferred(among: [], currentPID: 1))
    }

    func testWindowIDMatcher() {
        let cands = [
            WindowIDMatcher.Candidate(id: 10, bounds: CGRect(x: 0, y: 25, width: 1000, height: 775)),
            WindowIDMatcher.Candidate(id: 11, bounds: CGRect(x: 0, y: 24, width: 1000, height: 776)),
            WindowIDMatcher.Candidate(id: 12, bounds: CGRect(x: 0, y: 24, width: 1000, height: 776), layer: 3),
        ]
        XCTAssertEqual(WindowIDMatcher.bestMatch(for: CGRect(x: 0, y: 24, width: 1000, height: 776), among: cands), 11)
        XCTAssertNil(WindowIDMatcher.bestMatch(for: CGRect(x: 500, y: 24, width: 100, height: 100), among: cands))
    }

    func testNotificationClassification() {
        XCTAssertEqual(LiveHostConnection.kinds(for: [.moved, .valueChanged]), .geometry)
        XCTAssertEqual(LiveHostConnection.kinds(for: [.layoutChanged, .uiElementDestroyed]), .structure)
        XCTAssertEqual(LiveHostConnection.kinds(for: [.applicationActivated, .windowResized]), [.activation, .geometry])
        XCTAssertFalse(AXNotificationName.defaultApplicationLevel.contains(.valueChanged))
    }

    func testHostActionsGateIsClosed() {
        XCTAssertFalse(HostActions.isEnabled)
    }
}
