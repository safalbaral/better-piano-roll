import AppKit
import PianoRollModel

/// Event-driven (no timers) tracking of the host DAWs via NSWorkspace notifications.
@MainActor
public final class HostAppMonitor {
    public struct RunningHost: Equatable {
        public var host: HostApp
        public var bundleIdentifier: String
        public var processIdentifier: pid_t
        public var application: NSRunningApplication
    }

    public struct State: Equatable {
        /// All running host instances, in launch order.
        public var running: [RunningHost]
        /// The host that is the active (frontmost) app, if any.
        public var frontmost: RunningHost?

        public var isAnyHostRunning: Bool { !running.isEmpty }
        public var isHostFrontmost: Bool { frontmost != nil }
        public func isRunning(_ host: HostApp) -> Bool { running.contains { $0.host == host } }
    }

    public nonisolated static let defaultBundleIdentifiers: [HostApp: [String]] = [
        .logicPro: ["com.apple.logic10", "com.apple.mobilelogic"],
        .garageBand: ["com.apple.garageband10"],
    ]

    public nonisolated static func host(forBundleIdentifier id: String?,
                            in map: [HostApp: [String]] = defaultBundleIdentifiers) -> HostApp? {
        guard let id else { return nil }
        return map.first { $0.value.contains(id) }?.key
    }

    public let hosts: Set<HostApp>
    public let bundleIdentifiers: [HostApp: [String]]
    public private(set) var state = State(running: [], frontmost: nil)
    /// Called on the main thread after `state` changes.
    public var onChange: ((State) -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var runningAppsObservation: NSKeyValueObservation?

    /// - Parameters:
    ///   - hosts: which hosts to watch (default: all).
    ///   - bundleIdentifiers: bundle-ID map (override for new Logic/GarageBand builds, or tests).
    public init(hosts: Set<HostApp> = Set(HostApp.allCases),
                bundleIdentifiers: [HostApp: [String]] = HostAppMonitor.defaultBundleIdentifiers) {
        self.hosts = hosts
        self.bundleIdentifiers = bundleIdentifiers
    }

    public var isMonitoring: Bool { !observers.isEmpty }

    /// Starts observing and computes the initial state (without calling `onChange`).
    public func start() {
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        // Launch/terminate: KVO on runningApplications (the didLaunch/didTerminate notifications
        // are not posted for every kind of app). Activation: notifications.
        runningAppsObservation = NSWorkspace.shared.observe(\.runningApplications, options: []) { [weak self] _, _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.refresh() }
            } else {
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
            }
        }
        let names: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didDeactivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
        ]
        for name in names {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        state = computeState()
    }

    public func stop() {
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach(center.removeObserver)
        observers.removeAll()
        runningAppsObservation?.invalidate()
        runningAppsObservation = nil
    }

    /// Recomputes the state and calls `onChange` if it differs.
    public func refresh() {
        let new = computeState()
        guard new != state else { return }
        state = new
        onChange?(new)
    }

    private func matches(_ app: NSRunningApplication) -> HostApp? {
        guard !app.isTerminated,
              let host = Self.host(forBundleIdentifier: app.bundleIdentifier, in: bundleIdentifiers),
              hosts.contains(host) else { return nil }
        return host
    }

    private func computeState() -> State {
        let running = NSWorkspace.shared.runningApplications.compactMap { app -> RunningHost? in
            guard let host = matches(app), let id = app.bundleIdentifier else { return nil }
            return RunningHost(host: host, bundleIdentifier: id, processIdentifier: app.processIdentifier, application: app)
        }
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return State(running: running, frontmost: running.first { $0.processIdentifier == frontPID })
    }
}
