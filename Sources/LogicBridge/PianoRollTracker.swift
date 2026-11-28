import CoreGraphics
import Foundation
import PianoRollModel

// MARK: - Dependencies (protocols so the state machine is testable without live AX)

/// Coalesced categories of host notifications.
public struct HostEventKinds: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    /// Something moved/resized/scrolled/changed value: a cheap re-read is enough.
    public static let geometry = HostEventKinds(rawValue: 1 << 0)
    /// Focus/window/layout/selection changed or an element died: the cache may be invalid.
    public static let structure = HostEventKinds(rawValue: 1 << 1)
    /// Host activated/deactivated/hidden/shown.
    public static let activation = HostEventKinds(rawValue: 1 << 2)
    /// Host quit.
    public static let terminated = HostEventKinds(rawValue: 1 << 3)
}

public struct HostWindowInfo: Equatable, Sendable {
    public var windowID: UInt32?
    public var projectIdentifier: String?
    public init(windowID: UInt32? = nil, projectIdentifier: String? = nil) { self.windowID = windowID; self.projectIdentifier = projectIdentifier }
}

/// A live link to one running host process.
public protocol PianoRollHostConnection: AnyObject {
    associatedtype Element: AXTreeReadable
    var host: RunningHost { get }
    /// Coalesced notifications, delivered on the main thread.
    var onEvents: ((HostEventKinds) -> Void)? { get set }
    /// Windows to try the locator on, most likely first (focused, main, others).
    func candidateWindows() -> [Element]
    func windowInfo(for window: Element) -> HostWindowInfo
    /// Replace the set of elements observed for element-level notifications.
    func watch(_ elements: [Element])
    func close()
}

public protocol PianoRollHostBackend: AnyObject {
    associatedtype Connection: PianoRollHostConnection
    func isTrusted() -> Bool
    func runningHosts() -> [RunningHost]
    /// Called on the main thread on host launch/quit/activation changes.
    var onHostsChanged: (() -> Void)? { get set }
    func startObservingHosts()
    func stopObservingHosts()
    func connect(to host: RunningHost) -> Connection?
}

public protocol TrackerTask: AnyObject { func cancel() }

/// One-shot timers on the main thread (no repeating timers anywhere).
public protocol TrackerScheduling: AnyObject {
    /// Monotonic seconds.
    var now: TimeInterval { get }
    func schedule(after seconds: TimeInterval, _ block: @escaping () -> Void) -> TrackerTask
}

public final class MainQueueScheduler: TrackerScheduling {
    private final class Task: TrackerTask {
        let item: DispatchWorkItem
        init(_ item: DispatchWorkItem) { self.item = item }
        func cancel() { item.cancel() }
    }
    public init() {}
    public var now: TimeInterval { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
    public func schedule(after seconds: TimeInterval, _ block: @escaping () -> Void) -> TrackerTask {
        let item = DispatchWorkItem(block: block)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, seconds), execute: item)
        return Task(item)
    }
}

public struct PianoRollTrackerConfiguration: Equatable, Sendable {
    /// While tracking and the host is frontmost: cheap re-read when no notification arrived for this long.
    public var fallbackRefreshInterval: TimeInterval = 1.0
    /// Multiplier for the fallback interval while the host is in the background.
    public var backgroundIntervalMultiplier: Double = 3
    /// Piano roll not found: retry the full locate with exponential backoff between these bounds.
    public var notFoundRetryInitial: TimeInterval = 0.5
    public var notFoundRetryMax: TimeInterval = 8
    /// Host running but Accessibility not granted: re-check trust this often.
    public var permissionPollInterval: TimeInterval = 2
    /// Never run two full locates closer than this.
    public var minRelocateInterval: TimeInterval = 0.25
    /// After structural notifications quiet down for this long, re-run the full locate.
    public var structureRelocateDebounce: TimeInterval = 0.4
    public var relocateOnStructureChange = true
    /// Fast poll: host frontmost, pointer inside the overlay frame and something changed within
    /// `fastPollWindow` → cheap reads at this interval (~30 Hz), so scroll/zoom track even without notifications.
    public var fastPollInterval: TimeInterval = 1.0 / 30
    public var fastPollWindow: TimeInterval = 1.0
    /// Pointer inside the overlay frame but nothing changed recently → this interval (catches the start of a gesture).
    public var hoverPollInterval: TimeInterval = 0.25
    public var pointerPollingEnabled = true

    public init() {}
}

public struct PianoRollTrackerStatistics: Equatable, Sendable {
    public var locateCount = 0
    public var readCount = 0
    public var publishCount = 0
    public var connectCount = 0
    public var lastLocateDuration: TimeInterval = 0
    public var lastReadDuration: TimeInterval = 0
}

// MARK: - Tracker

/// The provider state machine, generic over its backend so tests can drive it with fakes.
/// Main-thread only.
///
/// States → `status`:
///  - no supported host running         → `.hostNotRunning`   (no timers; waits for workspace notifications)
///  - host running, AX not trusted      → `.accessibilityPermissionMissing` (polls trust every 2 s)
///  - connected, locator found nothing  → `.pianoRollNotFound` (re-locates on structure events + backoff timer)
///  - located                           → `.tracking` (cheap `read` on every coalesced notification + 1 s fallback)
public final class PianoRollTracker<Backend: PianoRollHostBackend>: PianoRollProvider {
    public typealias Element = Backend.Connection.Element

    public private(set) var status: ProviderStatus = .hostNotRunning
    public private(set) var snapshot: PianoRollSnapshot?
    public var onChange: (() -> Void)?

    public let backend: Backend
    public var locator: any PianoRollLocator { didSet { invalidateCache() } }
    public var configuration: PianoRollTrackerConfiguration
    public private(set) var statistics = PianoRollTrackerStatistics()
    public private(set) var isRunning = false

    /// The host currently targeted (connected or awaiting permission).
    public private(set) var currentHost: RunningHost?
    public var hasCachedPianoRoll: Bool { located != nil }
    /// Number of one-shot timers currently armed (0 while no host is running).
    public var armedTimerCount: Int { (timer == nil ? 0 : 1) + (relocateTask == nil ? 0 : 1) }

    private let scheduler: TrackerScheduling
    private var connection: Backend.Connection?
    private var located: LocatedPianoRoll<Element>?
    private var windowInfo: HostWindowInfo?
    private var lastLocateTime: TimeInterval = -.infinity
    private var timer: TrackerTask?
    private var relocateTask: TrackerTask?
    private var notFoundBackoff: TimeInterval
    private var lastChangeTime: TimeInterval = -.infinity
    /// Global pointer location (top-left origin), nil if unknown. Drives the fast-poll mode.
    private let pointerLocation: () -> CGPoint?

    public init(backend: Backend, locator: any PianoRollLocator,
                configuration: PianoRollTrackerConfiguration = .init(), scheduler: TrackerScheduling = MainQueueScheduler(),
                pointerLocation: @escaping () -> CGPoint? = { nil }) {
        self.backend = backend; self.locator = locator; self.configuration = configuration; self.scheduler = scheduler
        self.notFoundBackoff = configuration.notFoundRetryInitial
        self.pointerLocation = pointerLocation
    }

    /// Interval the next cheap read will be scheduled at (exposed for tests/diagnostics).
    public var currentPollInterval: TimeInterval {
        let active = currentHost?.isActive ?? false
        let idle = configuration.fallbackRefreshInterval * (active ? 1 : configuration.backgroundIntervalMultiplier)
        guard configuration.pointerPollingEnabled, active, let snap = snapshot, snap.isDrawable,
              let p = pointerLocation(), snap.geometry.overlayFrame.contains(p) else { return idle }
        return scheduler.now - lastChangeTime <= configuration.fastPollWindow ? configuration.fastPollInterval
            : min(idle, configuration.hoverPollInterval)
    }

    deinit {
        timer?.cancel(); relocateTask?.cancel()
        connection?.close()
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        backend.onHostsChanged = { [weak self] in self?.hostsChanged() }
        backend.startObservingHosts()
        hostsChanged()
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        cancelTimer(); cancelRelocateTask()
        disconnect()
        backend.stopObservingHosts()
        backend.onHostsChanged = nil
        currentHost = nil
        publish(.hostNotRunning, nil)
    }

    /// Runs `body` with the cached piano roll elements, if any (main thread).
    public func withLocated<R>(_ body: (LocatedPianoRoll<Element>) -> R) -> R? {
        located.map(body)
    }

    /// Forces a full re-locate on the next opportunity (e.g. after the user asks to "re-detect").
    public func invalidateCache() {
        located = nil
        windowInfo = nil
        if isRunning, connection != nil { requestRelocate() }
    }

    // MARK: Host lifecycle

    /// Re-evaluates which host to track. Driven by workspace notifications (no timers).
    public func hostsChanged() {
        guard isRunning else { return }
        let hosts = backend.runningHosts()
        guard let target = RunningHost.preferred(among: hosts, currentPID: currentHost?.pid) else {
            disconnect(); cancelTimer()
            currentHost = nil
            publish(.hostNotRunning, nil)
            return
        }
        guard backend.isTrusted() else {
            disconnect()
            currentHost = target
            publish(.accessibilityPermissionMissing, nil)
            arm(after: configuration.permissionPollInterval) { [weak self] in self?.hostsChanged() }
            return
        }
        if let c = connection, c.host.pid == target.pid {
            currentHost = target
            if located != nil { refresh() } else { requestRelocate() }
            return
        }
        disconnect()
        currentHost = target
        statistics.connectCount += 1
        guard let c = backend.connect(to: target) else {
            publish(.pianoRollNotFound, nil)
            armNotFoundRetry { [weak self] in self?.hostsChanged() }
            return
        }
        connection = c
        c.onEvents = { [weak self] kinds in self?.handle(kinds) }
        notFoundBackoff = configuration.notFoundRetryInitial
        relocate()
    }

    private func disconnect() {
        cancelRelocateTask()
        if let c = connection { c.onEvents = nil; c.close() }
        connection = nil
        located = nil
        windowInfo = nil
    }

    // MARK: Events

    /// Coalesced notifications from the connection.
    public func handle(_ kinds: HostEventKinds) {
        guard isRunning, connection != nil else { return }
        if kinds.contains(.terminated) || kinds.contains(.activation) {
            hostsChanged()
            if kinds.contains(.terminated) { return }
        }
        guard connection != nil else { return }
        if located == nil {
            if kinds.contains(.structure) {
                notFoundBackoff = configuration.notFoundRetryInitial
                debounceRelocate()
            }
            return
        }
        if kinds.contains(.geometry) { lastChangeTime = scheduler.now }
        if kinds.contains(.structure) { locator.hostStructureDidChange() }
        if kinds.contains(.geometry) || kinds.contains(.structure) { refresh() }
        if kinds.contains(.structure), configuration.relocateOnStructureChange, located != nil { debounceRelocate() }
    }

    // MARK: Locate / read

    private func relocate() {
        guard isRunning, let c = connection else { return }
        cancelRelocateTask()
        let t0 = scheduler.now
        lastLocateTime = t0
        statistics.locateCount += 1
        var found: LocatedPianoRoll<Element>?
        for w in c.candidateWindows() {
            if let loc = locator.locate(in: w) { found = loc; break }
        }
        statistics.lastLocateDuration = scheduler.now - t0
        guard let loc = found else {
            located = nil; windowInfo = nil
            c.watch([])
            publish(.pianoRollNotFound, nil)
            armNotFoundRetry { [weak self] in self?.relocate() }
            return
        }
        located = loc
        windowInfo = c.windowInfo(for: loc.window)
        c.watch(loc.elementsToWatch)
        notFoundBackoff = configuration.notFoundRetryInitial
        refresh(afterLocate: true)
    }

    /// Cheap path: re-read cached elements through the locator.
    private func refresh(afterLocate: Bool = false) {
        guard isRunning, connection != nil else { return }
        guard let loc = located, let host = currentHost else { requestRelocate(); return }
        let t0 = scheduler.now
        statistics.readCount += 1
        do {
            let r = try locator.read(loc)
            statistics.lastReadDuration = scheduler.now - t0
            let snap = PianoRollSnapshot(host: host.kind, isDrawable: host.isActive && !host.isHidden && r.isVisible,
                                         geometry: r.geometry, notes: r.notes, scale: r.scale,
                                         windowID: windowInfo?.windowID, projectIdentifier: windowInfo?.projectIdentifier,
                                         editing: r.editing)
            publish(.tracking, snap)
            armFallback()
        } catch PianoRollReadError.transient {
            armFallback()
        } catch {
            located = nil; windowInfo = nil
            if afterLocate {
                // A fresh locate that can't be read: treat as not found, retry later (no tight loop).
                connection?.watch([])
                publish(.pianoRollNotFound, nil)
                armNotFoundRetry { [weak self] in self?.relocate() }
            } else {
                requestRelocate()
            }
        }
    }

    /// Full locate now, or as soon as `minRelocateInterval` allows.
    private func requestRelocate() {
        let wait = lastLocateTime + configuration.minRelocateInterval - scheduler.now
        if wait <= 0 { relocate(); return }
        if relocateTask == nil {
            relocateTask = scheduler.schedule(after: wait) { [weak self] in self?.relocateTask = nil; self?.relocate() }
        }
    }

    private func debounceRelocate() {
        cancelRelocateTask()
        let wait = max(configuration.structureRelocateDebounce, lastLocateTime + configuration.minRelocateInterval - scheduler.now)
        relocateTask = scheduler.schedule(after: wait) { [weak self] in self?.relocateTask = nil; self?.relocate() }
    }

    // MARK: Timers (at most one fallback/retry/poll timer + one relocate task)

    private func arm(after seconds: TimeInterval, _ block: @escaping () -> Void) {
        timer?.cancel()
        timer = scheduler.schedule(after: seconds) { [weak self] in self?.timer = nil; block() }
    }

    private func armFallback() {
        arm(after: currentPollInterval) { [weak self] in self?.refresh() }
    }

    private func armNotFoundRetry(_ block: @escaping () -> Void) {
        let wait = notFoundBackoff
        notFoundBackoff = min(notFoundBackoff * 2, configuration.notFoundRetryMax)
        arm(after: wait, block)
    }

    private func cancelTimer() { timer?.cancel(); timer = nil }
    private func cancelRelocateTask() { relocateTask?.cancel(); relocateTask = nil }

    // MARK: Publishing

    private func publish(_ newStatus: ProviderStatus, _ newSnapshot: PianoRollSnapshot?) {
        guard newStatus != status || newSnapshot != snapshot else { return }
        if newSnapshot?.geometry != snapshot?.geometry || newSnapshot?.notes != snapshot?.notes { lastChangeTime = scheduler.now }
        status = newStatus
        snapshot = newSnapshot
        statistics.publishCount += 1
        onChange?()
    }
}
