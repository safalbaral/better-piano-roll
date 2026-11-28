import AppKit
import ApplicationServices
import Foundation
import PianoRollModel

/// Which bundle ids count as hosts.
public enum HostCatalog {
    public static let logicProCreatorStudio = "com.apple.mobilelogic"
    public static let logicProClassic = "com.apple.logic10"
    public static let garageBand = "com.apple.garageband10"

    /// Supported bundle ids in preference order (used when none is frontmost).
    public static let supportedBundleIDs: [String] = [logicProCreatorStudio, logicProClassic, garageBand]

    public static func kind(forBundleID id: String?) -> HostApp? {
        switch id {
        case logicProCreatorStudio?, logicProClassic?: return .logicPro
        case garageBand?: return .garageBand
        default: return nil
        }
    }

    /// Resolves a user-facing name to bundle ids: "logic" → both Logic ids, "garageband"/"gb" → GarageBand,
    /// anything else is treated as a bundle id.
    public static func bundleIDs(forQuery q: String) -> [String] {
        switch q.lowercased() {
        case "logic", "logicpro", "logic-pro", "lp": return [logicProCreatorStudio, logicProClassic]
        case "garageband", "gb", "garage-band": return [garageBand]
        default: return [q]
        }
    }
}

public struct RunningHost: Equatable, Sendable {
    public var pid: pid_t
    public var bundleID: String
    public var kind: HostApp
    public var name: String?
    /// Frontmost (active) application.
    public var isActive: Bool
    public var isHidden: Bool

    public init(pid: pid_t, bundleID: String, kind: HostApp, name: String? = nil, isActive: Bool, isHidden: Bool = false) {
        self.pid = pid; self.bundleID = bundleID; self.kind = kind; self.name = name
        self.isActive = isActive; self.isHidden = isHidden
    }

    /// Choose which host to track: the frontmost one; otherwise keep the current one if it still runs;
    /// otherwise the first in `HostCatalog.supportedBundleIDs` order.
    public static func preferred(among hosts: [RunningHost], currentPID: pid_t?) -> RunningHost? {
        if let active = hosts.first(where: \.isActive) { return active }
        if let cur = currentPID, let h = hosts.first(where: { $0.pid == cur }) { return h }
        for id in HostCatalog.supportedBundleIDs { if let h = hosts.first(where: { $0.bundleID == id }) { return h } }
        return hosts.first
    }
}

/// Accessibility trust (TCC) check.
public protocol AccessibilityTrustChecking: AnyObject {
    /// `prompt: true` asks the system to show its "grant access" dialog (once per launch at most).
    func isTrusted(prompt: Bool) -> Bool
}

public final class SystemAccessibilityTrust: AccessibilityTrustChecking {
    public init() {}
    public func isTrusted(prompt: Bool) -> Bool {
        if !prompt { return AXIsProcessTrusted() }
        // Literal key of kAXTrustedCheckOptionPrompt (avoids importing a mutable global).
        return AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
}

/// Discovers running hosts and reports launches/quits/activation changes. Uses no timers.
public protocol HostDiscovering: AnyObject {
    func runningHosts() -> [RunningHost]
    /// Called on the main thread when the set of hosts or the frontmost app changes.
    var onChange: (() -> Void)? { get set }
    func startObserving()
    func stopObserving()
}

public final class WorkspaceHostDiscovery: HostDiscovering {
    public var onChange: (() -> Void)?
    private var tokens: [NSObjectProtocol] = []
    private let bundleIDs: Set<String>

    public init(bundleIDs: [String] = HostCatalog.supportedBundleIDs) { self.bundleIDs = Set(bundleIDs) }
    deinit { stopObserving() }

    public func runningHosts() -> [RunningHost] {
        Self.runningHosts(bundleIDs: bundleIDs)
    }

    public static func runningHosts(bundleIDs: Set<String> = Set(HostCatalog.supportedBundleIDs)) -> [RunningHost] {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard let id = app.bundleIdentifier, bundleIDs.contains(id), !app.isTerminated else { return nil }
            let kind = HostCatalog.kind(forBundleID: id) ?? .logicPro
            return RunningHost(pid: app.processIdentifier, bundleID: id, kind: kind, name: app.localizedName,
                               isActive: app.processIdentifier == front, isHidden: app.isHidden)
        }
    }

    public func startObserving() {
        guard tokens.isEmpty else { return }
        let nc = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
        ]
        for n in names {
            tokens.append(nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.onChange?() })
        }
    }

    public func stopObserving() {
        let nc = NSWorkspace.shared.notificationCenter
        tokens.forEach { nc.removeObserver($0) }
        tokens.removeAll()
    }
}

/// Matches an AX window frame to a CGWindowID (public CGWindowList API; no private calls).
public enum WindowIDMatcher {
    public struct Candidate: Equatable, Sendable {
        public var id: UInt32; public var bounds: CGRect; public var layer: Int
        public init(id: UInt32, bounds: CGRect, layer: Int = 0) { self.id = id; self.bounds = bounds; self.layer = layer }
    }

    /// Best layer-0 candidate whose bounds match `frame` within `tolerance` points per edge.
    public static func bestMatch(for frame: CGRect, among candidates: [Candidate], tolerance: CGFloat = 4) -> UInt32? {
        var best: (UInt32, CGFloat)?
        for c in candidates where c.layer == 0 {
            let d = max(abs(c.bounds.minX - frame.minX), abs(c.bounds.minY - frame.minY),
                        abs(c.bounds.width - frame.width), abs(c.bounds.height - frame.height))
            guard d <= tolerance else { continue }
            if best == nil || d < best!.1 { best = (c.id, d) }
        }
        return best?.0
    }

    /// On-screen windows of `pid` (bounds are global, top-left origin — same as AX).
    public static func onScreenCandidates(pid: pid_t) -> [Candidate] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        return info.compactMap { d in
            guard (d[kCGWindowOwnerPID as String] as? Int).map(pid_t.init) == pid,
                  let num = d[kCGWindowNumber as String] as? Int,
                  let b = d[kCGWindowBounds as String], let rect = CGRect(dictionaryRepresentation: b as! CFDictionary)
            else { return nil }
            return Candidate(id: UInt32(num), bounds: rect, layer: d[kCGWindowLayer as String] as? Int ?? 0)
        }
    }
}
