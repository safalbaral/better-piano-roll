import AppKit
import ApplicationServices
import Foundation
import PianoRollModel

// MARK: - Live backend

/// Real backend: NSWorkspace discovery, AXIsProcessTrusted, AXObserver-based connections.
public final class LiveHostBackend: PianoRollHostBackend {
    public let discovery: HostDiscovering
    public let trust: AccessibilityTrustChecking
    /// Client-side AX messaging timeout for host elements (seconds). Bounds main-thread stalls on a hung host.
    public var messagingTimeout: Float
    public var applicationNotifications: [AXNotificationName] = AXNotificationName.defaultApplicationLevel
    public var elementNotifications: [AXNotificationName] = AXNotificationName.defaultElementLevel
    /// Ask macOS to show its Accessibility prompt the first time trust is found missing.
    public var promptForTrust: Bool
    private var prompted = false

    public init(discovery: HostDiscovering = WorkspaceHostDiscovery(), trust: AccessibilityTrustChecking = SystemAccessibilityTrust(),
                messagingTimeout: Float = 0.25, promptForTrust: Bool = false) {
        self.discovery = discovery; self.trust = trust; self.messagingTimeout = messagingTimeout; self.promptForTrust = promptForTrust
    }

    public func isTrusted() -> Bool {
        let shouldPrompt = promptForTrust && !prompted
        if shouldPrompt { prompted = true }
        return trust.isTrusted(prompt: shouldPrompt)
    }

    public func runningHosts() -> [RunningHost] { discovery.runningHosts() }

    public var onHostsChanged: (() -> Void)? {
        get { discovery.onChange }
        set { discovery.onChange = newValue }
    }

    public func startObservingHosts() { discovery.startObserving() }
    public func stopObservingHosts() { discovery.stopObserving() }

    public func connect(to host: RunningHost) -> LiveHostConnection? {
        LiveHostConnection(host: host, messagingTimeout: messagingTimeout,
                           applicationNotifications: applicationNotifications, elementNotifications: elementNotifications)
    }
}

/// AX connection to one host process.
public final class LiveHostConnection: PianoRollHostConnection {
    public let host: RunningHost
    public let application: AXElement
    public var onEvents: ((HostEventKinds) -> Void)?
    /// nil if the observer could not be created (the tracker then relies on its fallback timer).
    public let session: AXObserverSession?
    private let elementNotifications: [AXNotificationName]
    private var windowIDCache: (frame: CGRect, id: UInt32)?

    public init(host: RunningHost, messagingTimeout: Float, applicationNotifications: [AXNotificationName],
                elementNotifications: [AXNotificationName]) {
        self.host = host
        self.application = AXElement.application(pid: host.pid, messagingTimeout: messagingTimeout)
        self.elementNotifications = elementNotifications
        self.session = try? AXObserverSession(pid: host.pid, application: application)
        session?.subscribe(applicationNotifications)
        session?.onEvents = { [weak self] events in
            guard let self else { return }
            let kinds = Self.kinds(for: events.map(\.notification))
            if !kinds.isEmpty { self.onEvents?(kinds) }
        }
        session?.onTerminate = { [weak self] in self?.onEvents?(.terminated) }
    }

    deinit { session?.invalidate() }

    public static func kinds(for notifications: [AXNotificationName]) -> HostEventKinds {
        var k: HostEventKinds = []
        for n in notifications {
            switch n {
            case .moved, .resized, .valueChanged, .windowMoved, .windowResized: k.insert(.geometry)
            case .applicationActivated, .applicationDeactivated, .applicationHidden, .applicationShown: k.insert(.activation)
            default: k.insert(.structure)
            }
        }
        return k
    }

    public func candidateWindows() -> [AXElement] {
        var out: [AXElement] = []
        for w in [application.focusedWindow, application.mainWindow].compactMap({ $0 }) + application.windows {
            if out.contains(w) { continue }
            if (w.attribute(AXAttr.minimized) as Bool?) == true { continue }
            out.append(w)
        }
        return out
    }

    public func windowInfo(for window: AXElement) -> HostWindowInfo {
        var info = HostWindowInfo()
        let doc: String? = window.attribute(AXAttr.document)
        info.projectIdentifier = doc.flatMap { $0.isEmpty ? nil : $0 } ?? window.title
        if let f = window.frame {
            if let c = windowIDCache, c.frame == f { info.windowID = c.id }
            else {
                info.windowID = WindowIDMatcher.bestMatch(for: f, among: WindowIDMatcher.onScreenCandidates(pid: host.pid))
                windowIDCache = info.windowID.map { (f, $0) }
            }
        }
        return info
    }

    public func watch(_ elements: [AXElement]) {
        guard let session else { return }
        session.unsubscribeAllElementLevel()
        var seen = Set<AXElement>()
        for e in elements where seen.insert(e).inserted {
            session.subscribe(elementNotifications, on: e)
        }
    }

    public func close() {
        session?.invalidate()
        onEvents = nil
    }
}

// MARK: - Public provider

/// The live `PianoRollProvider` for Logic Pro / GarageBand. Main-thread only.
///
///     let provider = LogicPianoRollProvider()   // LogicPianoRollLocator by default
///     provider.onChange = { render(provider.snapshot, provider.status) }
///     provider.start()
public final class LogicPianoRollProvider: PianoRollProvider {
    public let tracker: PianoRollTracker<LiveHostBackend>

    public init(locator: any PianoRollLocator = LogicPianoRollLocator(),
                configuration: PianoRollTrackerConfiguration = .init(),
                backend: LiveHostBackend = LiveHostBackend()) {
        // CGEvent(source: nil).location is the global pointer position, top-left origin; no permission needed.
        tracker = PianoRollTracker(backend: backend, locator: locator, configuration: configuration,
                                   pointerLocation: { CGEvent(source: nil)?.location })
        tracker.onChange = { [weak self] in self?.onChange?() }
    }

    public var status: ProviderStatus { tracker.status }
    public var snapshot: PianoRollSnapshot? { tracker.snapshot }
    public var onChange: (() -> Void)?
    public var locator: any PianoRollLocator {
        get { tracker.locator }
        set { tracker.locator = newValue }
    }
    public func start() { tracker.start() }
    public func stop() { tracker.stop() }
    /// Force a full re-detection of the piano roll.
    public func invalidateCache() { tracker.invalidateCache() }

    /// Tracks in the host's tracks area (read-only). Empty unless a piano roll is currently located in the
    /// main window (status `.tracking`) and the tracks area is visible. Capped by `TracksScanLimits`.
    public func listTracks(limits: TracksScanLimits = TracksScanLimits()) -> [TrackInfo] {
        tracker.withLocated { LogicTracksReader(located: $0, limits: limits)?.trackInfos() ?? [] } ?? []
    }

    /// Click-to-open: selects a region in the tracks area via `HostActions` (no-op unless
    /// `HostActions.isEnabled`). Call ONLY from an explicit user click.
    @discardableResult
    public func selectRegion(trackNumber: Int, regionName: String?, nearUnitX: Double?) -> Bool {
        let done = tracker.withLocated {
            HostActions.selectRegion(in: $0, trackNumber: trackNumber, regionName: regionName, nearUnitX: nearUnitX)
        } ?? false
        if done { tracker.locator.hostStructureDidChange() }
        return done
    }
}
