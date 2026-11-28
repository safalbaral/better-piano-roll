import CoreGraphics
import PianoRollModel
import XCTest
@testable import LogicBridge

// MARK: - Fakes

final class ManualScheduler: TrackerScheduling {
    final class Task: TrackerTask {
        let fire: TimeInterval; let block: () -> Void; var cancelled = false
        init(_ fire: TimeInterval, _ block: @escaping () -> Void) { self.fire = fire; self.block = block }
        func cancel() { cancelled = true }
    }
    var now: TimeInterval = 100
    var tasks: [Task] = []
    var pending: [Task] { tasks.filter { !$0.cancelled } }

    func schedule(after seconds: TimeInterval, _ block: @escaping () -> Void) -> TrackerTask {
        let t = Task(now + seconds, block); tasks.append(t); return t
    }

    func advance(by dt: TimeInterval) {
        let end = now + dt
        while let next = pending.filter({ $0.fire <= end }).min(by: { $0.fire < $1.fire }) {
            now = max(now, next.fire)
            next.cancelled = true
            next.block()
        }
        now = end
        tasks.removeAll { $0.cancelled }
    }
}

final class FakeConnection: PianoRollHostConnection {
    let host: RunningHost
    var onEvents: ((HostEventKinds) -> Void)?
    var windows: [AXNode] = [AXNode(role: "AXWindow", title: "Song")]
    var watched: [AXNode] = []
    var closed = false
    init(host: RunningHost) { self.host = host }
    func candidateWindows() -> [AXNode] { windows }
    func windowInfo(for window: AXNode) -> HostWindowInfo { HostWindowInfo(windowID: 42, projectIdentifier: window.title) }
    func watch(_ elements: [AXNode]) { watched = elements }
    func close() { closed = true }
}

final class FakeBackend: PianoRollHostBackend {
    var trusted = true
    var hosts: [RunningHost] = []
    var onHostsChanged: (() -> Void)?
    var observing = false
    var connections: [FakeConnection] = []
    var current: FakeConnection? { connections.last }
    func isTrusted() -> Bool { trusted }
    func runningHosts() -> [RunningHost] { hosts }
    func startObservingHosts() { observing = true }
    func stopObservingHosts() { observing = false }
    func connect(to host: RunningHost) -> FakeConnection? {
        let c = FakeConnection(host: host); connections.append(c); return c
    }
    /// Simulates an NSWorkspace notification.
    func setHosts(_ h: [RunningHost]) { hosts = h; onHostsChanged?() }
}

final class FakeLocator: PianoRollLocator {
    var finds = false
    var readResult: Result<PianoRollReading, PianoRollReadError> = .success(FakeLocator.reading(rowTop: 500))
    var locateCalls = 0
    var readCalls = 0

    static func reading(rowTop: CGFloat, visible: Bool = true) -> PianoRollReading {
        PianoRollReading(geometry: PianoRollGeometry(gridFrame: CGRect(x: 60, y: 420, width: 940, height: 380), keyboardFrame: nil,
                                                     pitch: PitchMapping(rowHeight: 10, referencePitch: 60, referenceRowTopY: rowTop), time: nil),
                         notes: [], scale: LogicScaleSetting(isOn: false, rootPitchClass: nil, displayedScaleName: nil), isVisible: visible)
    }

    func locate<E: AXTreeReadable>(in window: E) -> LocatedPianoRoll<E>? {
        locateCalls += 1
        guard finds else { return nil }
        return LocatedPianoRoll(window: window, grid: window, keyboard: window)
    }

    func read<E: AXTreeReadable>(_ located: LocatedPianoRoll<E>) throws -> PianoRollReading {
        readCalls += 1
        return try readResult.get()
    }
}

let logicHost = RunningHost(pid: 500, bundleID: HostCatalog.logicProCreatorStudio, kind: .logicPro, name: "Logic Pro", isActive: true)
let gbHost = RunningHost(pid: 600, bundleID: HostCatalog.garageBand, kind: .garageBand, name: "GarageBand", isActive: false)

// MARK: - Tests

final class PianoRollTrackerTests: XCTestCase {
    var backend: FakeBackend!
    var locator: FakeLocator!
    var scheduler: ManualScheduler!
    var tracker: PianoRollTracker<FakeBackend>!
    var changes = 0

    override func setUp() {
        backend = FakeBackend(); locator = FakeLocator(); scheduler = ManualScheduler(); changes = 0
        tracker = PianoRollTracker(backend: backend, locator: locator, scheduler: scheduler)
        tracker.onChange = { [unowned self] in self.changes += 1 }
    }

    func testNoHostMeansNoTimers() {
        tracker.start()
        XCTAssertTrue(backend.observing)
        XCTAssertEqual(tracker.status, .hostNotRunning)
        XCTAssertNil(tracker.snapshot)
        XCTAssertEqual(tracker.armedTimerCount, 0)
        XCTAssertTrue(scheduler.pending.isEmpty)
        XCTAssertEqual(changes, 0, "status did not change")
    }

    func testPermissionMissingPollsThenConnects() {
        backend.trusted = false
        backend.hosts = [logicHost]
        tracker.start()
        XCTAssertEqual(tracker.status, .accessibilityPermissionMissing)
        XCTAssertEqual(changes, 1)
        XCTAssertTrue(backend.connections.isEmpty, "never touch AX while untrusted")
        XCTAssertEqual(scheduler.pending.count, 1)

        scheduler.advance(by: 2)
        XCTAssertEqual(tracker.status, .accessibilityPermissionMissing)
        XCTAssertEqual(changes, 1, "unchanged status is not re-published")

        backend.trusted = true
        locator.finds = true
        scheduler.advance(by: 2)
        XCTAssertEqual(tracker.status, .tracking)
        XCTAssertEqual(backend.connections.count, 1)
    }

    func testNotFoundRetriesWithBackoffThenTracks() {
        backend.hosts = [logicHost]
        tracker.start()
        XCTAssertEqual(tracker.status, .pianoRollNotFound)
        XCTAssertEqual(locator.locateCalls, 1)
        scheduler.advance(by: 0.5)
        XCTAssertEqual(locator.locateCalls, 2)
        scheduler.advance(by: 0.5)
        XCTAssertEqual(locator.locateCalls, 2, "backoff doubled to 1 s")
        scheduler.advance(by: 0.5)
        XCTAssertEqual(locator.locateCalls, 3)

        locator.finds = true
        scheduler.advance(by: 2)
        XCTAssertEqual(tracker.status, .tracking)
        let snap = tracker.snapshot
        XCTAssertEqual(snap?.host, .logicPro)
        XCTAssertEqual(snap?.isDrawable, true)
        XCTAssertEqual(snap?.windowID, 42)
        XCTAssertEqual(snap?.projectIdentifier, "Song")
        XCTAssertEqual(backend.current?.watched.count, 2, "grid + keyboard watched")
    }

    func testGeometryEventsUseCheapReadAndPublishOnlyOnChange() {
        backend.hosts = [logicHost]; locator.finds = true
        tracker.start()
        XCTAssertEqual(tracker.status, .tracking)
        let locates = locator.locateCalls, published = changes

        backend.current?.onEvents?(.geometry)
        XCTAssertEqual(changes, published, "same reading → no publish")
        locator.readResult = .success(FakeLocator.reading(rowTop: 480))
        backend.current?.onEvents?(.geometry)
        XCTAssertEqual(changes, published + 1)
        XCTAssertEqual(tracker.snapshot?.geometry.pitch.referenceRowTopY, 480)
        XCTAssertEqual(locator.locateCalls, locates, "no tree walk for geometry events")
        XCTAssertEqual(locator.readCalls, 3)
    }

    func testFallbackTimerRefreshesWhileIdle() {
        backend.hosts = [logicHost]; locator.finds = true
        tracker.start()
        let reads = locator.readCalls
        XCTAssertEqual(scheduler.pending.count, 1)
        scheduler.advance(by: 1.0)
        XCTAssertEqual(locator.readCalls, reads + 1)
        scheduler.advance(by: 10)
        XCTAssertEqual(locator.readCalls, reads + 11, "one cheap read per second, nothing else")
        XCTAssertEqual(locator.locateCalls, 1)
    }

    func testStaleReadTriggersThrottledRelocate() {
        backend.hosts = [logicHost]; locator.finds = true
        tracker.start()
        XCTAssertEqual(locator.locateCalls, 1)
        locator.readResult = .failure(.stale)
        backend.current?.onEvents?(.geometry)
        // Last locate was "now": relocation deferred by minRelocateInterval.
        XCTAssertEqual(locator.locateCalls, 1)
        locator.readResult = .success(FakeLocator.reading(rowTop: 400))
        scheduler.advance(by: 0.25)
        XCTAssertEqual(locator.locateCalls, 2)
        XCTAssertEqual(tracker.status, .tracking)
        XCTAssertEqual(tracker.snapshot?.geometry.pitch.referenceRowTopY, 400)
    }

    func testTransientReadKeepsCache() {
        backend.hosts = [logicHost]; locator.finds = true
        tracker.start()
        locator.readResult = .failure(.transient)
        backend.current?.onEvents?(.geometry)
        XCTAssertTrue(tracker.hasCachedPianoRoll)
        XCTAssertEqual(tracker.status, .tracking)
        XCTAssertEqual(locator.locateCalls, 1)
    }

    func testStructureEventsAreDebouncedIntoOneRelocate() {
        backend.hosts = [logicHost]; locator.finds = true
        tracker.start()
        for _ in 0..<5 { backend.current?.onEvents?(.structure); scheduler.advance(by: 0.1) }
        XCTAssertEqual(locator.locateCalls, 1)
        scheduler.advance(by: 0.4)
        XCTAssertEqual(locator.locateCalls, 2)
    }

    func testFreshLocateThatCannotBeReadDoesNotLoop() {
        backend.hosts = [logicHost]; locator.finds = true
        locator.readResult = .failure(.stale)
        tracker.start()
        XCTAssertEqual(tracker.status, .pianoRollNotFound)
        XCTAssertEqual(locator.locateCalls, 1)
        XCTAssertEqual(locator.readCalls, 1)
    }

    func testDeactivationClearsDrawable() {
        backend.hosts = [logicHost]; locator.finds = true
        tracker.start()
        XCTAssertEqual(tracker.snapshot?.isDrawable, true)
        var bg = logicHost; bg.isActive = false
        backend.setHosts([bg])
        XCTAssertEqual(tracker.snapshot?.isDrawable, false)
        XCTAssertEqual(tracker.status, .tracking)
        XCTAssertEqual(backend.connections.count, 1, "same pid, no reconnect")
    }

    func testLocatorVisibilityIsRespected() {
        backend.hosts = [logicHost]; locator.finds = true
        locator.readResult = .success(FakeLocator.reading(rowTop: 500, visible: false))
        tracker.start()
        XCTAssertEqual(tracker.snapshot?.isDrawable, false)
    }

    func testHostQuitTearsDownAndStopsTimers() {
        backend.hosts = [logicHost]; locator.finds = true
        tracker.start()
        let conn = backend.current!
        backend.setHosts([])
        XCTAssertEqual(tracker.status, .hostNotRunning)
        XCTAssertNil(tracker.snapshot)
        XCTAssertTrue(conn.closed)
        XCTAssertEqual(tracker.armedTimerCount, 0)
        let reads = locator.readCalls
        scheduler.advance(by: 60)
        XCTAssertEqual(locator.readCalls, reads, "nothing runs while no host")
    }

    func testSwitchesToFrontmostHost() {
        backend.hosts = [logicHost, gbHost]; locator.finds = true
        tracker.start()
        XCTAssertEqual(tracker.snapshot?.host, .logicPro)
        var lp = logicHost; lp.isActive = false
        var gb = gbHost; gb.isActive = true
        backend.setHosts([lp, gb])
        XCTAssertEqual(tracker.currentHost?.pid, 600)
        XCTAssertEqual(tracker.snapshot?.host, .garageBand)
        XCTAssertTrue(backend.connections[0].closed)
    }

    func testTerminatedEventReevaluates() {
        backend.hosts = [logicHost]; locator.finds = true
        tracker.start()
        backend.hosts = []
        backend.current?.onEvents?(.terminated)
        XCTAssertEqual(tracker.status, .hostNotRunning)
    }

    func testStopClearsEverything() {
        backend.hosts = [logicHost]; locator.finds = true
        tracker.start()
        tracker.stop()
        XCTAssertFalse(backend.observing)
        XCTAssertNil(tracker.snapshot)
        XCTAssertEqual(tracker.armedTimerCount, 0)
        XCTAssertTrue(backend.current!.closed)
    }

    func testLiveProviderSurfaceCompiles() {
        // Only checks the public surface; does not start (no live AX in tests).
        let p: PianoRollProvider = LogicPianoRollProvider()
        XCTAssertEqual(p.status, .hostNotRunning)
        XCTAssertNil(p.snapshot)
    }
}

// MARK: - Example of a fixture-driven locator (how phase-2 heuristics are meant to be tested)

/// Toy locator over `Fixtures.window`; NOT a Logic heuristic.
struct ExampleFixtureLocator: PianoRollLocator {
    func locate<E: AXTreeReadable>(in window: E) -> LocatedPianoRoll<E>? {
        guard let grid = window.firstMatch(where: { $0.axDescription == "Grid" }) else { return nil }
        let keyboard = window.firstDescendant(where: { $0.axDescription == "Keyboard" })
        let scale = window.firstDescendant(where: AXPredicate.text(contains: "Scale Quantize"))
        return LocatedPianoRoll(window: window, grid: grid.element, viewport: grid.parent, keyboard: keyboard,
                                noteContainer: grid.element, notes: grid.element.children,
                                scaleQuantize: ScaleQuantizeControls(enabledControl: scale))
    }

    func read<E: AXTreeReadable>(_ l: LocatedPianoRoll<E>) throws -> PianoRollReading {
        guard let vp = l.viewport?.frame, let grid = l.grid.frame else { throw PianoRollReadError.stale }
        let visible = vp.intersection(grid)
        let pitch = PitchMapping(rowHeight: 10, referencePitch: 60, referenceRowTopY: 500)
        let notes = (l.noteContainer?.children ?? []).compactMap { n -> NoteRect? in
            guard let f = n.frame else { return nil }
            return NoteRect(pitch: pitch.pitch(atY: f.midY), frame: f)
        }
        let on = l.scaleQuantize?.enabledControl?.stringValue.map { $0 != "Off" } ?? false
        return PianoRollReading(geometry: PianoRollGeometry(gridFrame: visible, keyboardFrame: l.keyboard?.frame, pitch: pitch, time: nil),
                                notes: notes, scale: LogicScaleSetting(isOn: on, rootPitchClass: nil, displayedScaleName: nil))
    }
}

final class LocatorSeamTests: XCTestCase {
    func testExampleLocatorOnFixture() throws {
        let loc = ExampleFixtureLocator()
        let located = try XCTUnwrap(loc.locate(in: Fixtures.window))
        XCTAssertEqual(located.grid.role, "AXLayoutArea")
        XCTAssertEqual(located.viewport?.role, "AXScrollArea")
        XCTAssertEqual(located.notes.count, 3)
        XCTAssertEqual(located.elementsToWatch.count, 5)
        let r = try loc.read(located)
        XCTAssertEqual(r.geometry.gridFrame, CGRect(x: 60, y: 420, width: 940, height: 380))
        XCTAssertEqual(r.notes.map(\.pitch), [60, 62, 64])
        XCTAssertEqual(r.scale?.isOn, false)
        XCTAssertNil(UnimplementedPianoRollLocator().locate(in: Fixtures.window))
    }

    func testExampleLocatorOnFixtureRoundTrippedThroughJSON() throws {
        let data = try JSONEncoder().encode(AXCapture.capture(Fixtures.window, limits: AXCaptureLimits()))
        let dump = try JSONDecoder().decode(AXCaptureResult.self, from: data)
        XCTAssertNotNil(ExampleFixtureLocator().locate(in: dump.root))
    }

    func testTrackerWithExampleLocatorEndToEnd() {
        let backend = FakeBackend()
        backend.hosts = [logicHost]
        let scheduler = ManualScheduler()
        let tracker = PianoRollTracker(backend: backend, locator: ExampleFixtureLocator(), scheduler: scheduler)
        tracker.start()
        XCTAssertEqual(tracker.status, .pianoRollNotFound, "fake window has no grid")
        backend.current?.windows = [Fixtures.window]
        backend.current?.onEvents?(.structure)
        scheduler.advance(by: 1)
        XCTAssertEqual(tracker.status, .tracking)
        XCTAssertEqual(tracker.snapshot?.notes.count, 3)
        XCTAssertEqual(tracker.snapshot?.projectIdentifier, "Song - Tracks")
    }
}
