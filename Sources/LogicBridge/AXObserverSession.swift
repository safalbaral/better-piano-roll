import AppKit
import ApplicationServices
import Foundation

/// AX notification names (raw strings).
public struct AXNotificationName: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ raw: String) { self.rawValue = raw }
    public var description: String { rawValue }

    public static let moved = Self("AXMoved")
    public static let resized = Self("AXResized")
    public static let valueChanged = Self("AXValueChanged")
    public static let titleChanged = Self("AXTitleChanged")
    public static let focusedUIElementChanged = Self("AXFocusedUIElementChanged")
    public static let focusedWindowChanged = Self("AXFocusedWindowChanged")
    public static let mainWindowChanged = Self("AXMainWindowChanged")
    public static let windowCreated = Self("AXWindowCreated")
    public static let windowMoved = Self("AXWindowMoved")
    public static let windowResized = Self("AXWindowResized")
    public static let windowMiniaturized = Self("AXWindowMiniaturized")
    public static let windowDeminiaturized = Self("AXWindowDeminiaturized")
    public static let layoutChanged = Self("AXLayoutChanged")
    public static let selectedChildrenChanged = Self("AXSelectedChildrenChanged")
    public static let selectedChildrenMoved = Self("AXSelectedChildrenMoved")
    public static let selectedRowsChanged = Self("AXSelectedRowsChanged")
    public static let rowCountChanged = Self("AXRowCountChanged")
    public static let created = Self("AXCreated")
    public static let uiElementDestroyed = Self("AXUIElementDestroyed")
    public static let applicationActivated = Self("AXApplicationActivated")
    public static let applicationDeactivated = Self("AXApplicationDeactivated")
    public static let applicationHidden = Self("AXApplicationHidden")
    public static let applicationShown = Self("AXApplicationShown")

    /// Notifications that are sensible to register on the APPLICATION element (they are then
    /// delivered for every element of the app). Deliberately excludes AXValueChanged / AXMoved /
    /// AXResized / AXUIElementDestroyed app-wide: those fire constantly during playback.
    public static let defaultApplicationLevel: [AXNotificationName] = [
        .focusedUIElementChanged, .focusedWindowChanged, .mainWindowChanged,
        .windowCreated, .windowMoved, .windowResized, .windowMiniaturized, .windowDeminiaturized,
        .layoutChanged, .selectedChildrenChanged,
        .applicationActivated, .applicationDeactivated, .applicationHidden, .applicationShown,
    ]

    /// Notifications registered on specific cached elements.
    public static let defaultElementLevel: [AXNotificationName] = [.moved, .resized, .valueChanged, .uiElementDestroyed]
}

public struct AXObserverEvent: Hashable, Sendable {
    public var notification: AXNotificationName
    public var element: AXElement
    public init(notification: AXNotificationName, element: AXElement) { self.notification = notification; self.element = element }
}

public enum AXObserverError: Error, Equatable, Sendable {
    case createFailed(Int32)
    case notificationUnsupported
    case read(AXReadError)
    case invalidated
}

/// AXObserver for one app pid. Main-thread only.
///
/// Callbacks are delivered on the main run loop, coalesced: all notifications that arrive before
/// the next main-queue turn (or within `coalescingInterval`) are delivered together, de-duplicated by
/// (notification, element), in arrival order. When the app quits the session invalidates itself and
/// calls `onTerminate`.
public final class AXObserverSession {
    public let pid: pid_t
    public let application: AXElement
    /// Extra delay to gather notifications into one batch (0 = next main-queue turn).
    public var coalescingInterval: TimeInterval = 0
    public var onEvents: (([AXObserverEvent]) -> Void)?
    public var onTerminate: (() -> Void)?

    public private(set) var isValid = true
    private var observer: AXObserver?
    private var registrations = Set<AXObserverEvent>()
    private var pending: [AXObserverEvent] = []
    private var pendingSet = Set<AXObserverEvent>()
    private var flushScheduled = false
    private var terminationToken: NSObjectProtocol?

    public init(pid: pid_t, application: AXElement? = nil) throws {
        self.pid = pid
        self.application = application ?? AXElement.application(pid: pid)
        var obs: AXObserver?
        let err = AXObserverCreate(pid, axObserverSessionCallback, &obs)
        guard err == .success, let obs else {
            if let e = AXReadError(err), e == .notTrusted { throw AXObserverError.read(.notTrusted) }
            throw AXObserverError.createFailed(err.rawValue)
        }
        observer = obs
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)
        terminationToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier == self.pid else { return }
            self.invalidate()
            self.onTerminate?()
        }
    }

    deinit { invalidate() }

    private var refcon: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }

    /// Registers `notification` on `element` (default: the application element). Idempotent.
    @discardableResult
    public func subscribe(_ notification: AXNotificationName, on element: AXElement? = nil) -> Result<Void, AXObserverError> {
        guard isValid, let observer else { return .failure(.invalidated) }
        let el = element ?? application
        let key = AXObserverEvent(notification: notification, element: el)
        if registrations.contains(key) { return .success(()) }
        let err = AXObserverAddNotification(observer, el.raw, notification.rawValue as CFString, refcon)
        switch err {
        case .success, .notificationAlreadyRegistered:
            registrations.insert(key)
            return .success(())
        case .notificationUnsupported:
            return .failure(.notificationUnsupported)
        default:
            return .failure(.read(AXReadError(err) ?? .failure(err.rawValue)))
        }
    }

    /// Registers each notification; returns the ones that failed.
    @discardableResult
    public func subscribe(_ notifications: [AXNotificationName], on element: AXElement? = nil) -> [AXNotificationName: AXObserverError] {
        var failed: [AXNotificationName: AXObserverError] = [:]
        for n in notifications { if case let .failure(e) = subscribe(n, on: element) { failed[n] = e } }
        return failed
    }

    public func unsubscribe(_ notification: AXNotificationName, on element: AXElement? = nil) {
        guard let observer else { return }
        let el = element ?? application
        let key = AXObserverEvent(notification: notification, element: el)
        guard registrations.remove(key) != nil else { return }
        _ = AXObserverRemoveNotification(observer, el.raw, notification.rawValue as CFString)   // errors (element gone) are fine
    }

    /// Removes every registration on elements other than the application element.
    public func unsubscribeAllElementLevel() {
        for r in registrations where r.element != application { unsubscribe(r.notification, on: r.element) }
    }

    public func unsubscribeAll() {
        for r in registrations { unsubscribe(r.notification, on: r.element) }
    }

    public var registeredCount: Int { registrations.count }

    /// Stops all delivery. Safe to call repeatedly.
    public func invalidate() {
        guard isValid else { return }
        isValid = false
        if let observer {
            for r in registrations { _ = AXObserverRemoveNotification(observer, r.element.raw, r.notification.rawValue as CFString) }
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        registrations.removeAll()
        observer = nil
        pending.removeAll(); pendingSet.removeAll()
        if let t = terminationToken { NSWorkspace.shared.notificationCenter.removeObserver(t) }
        terminationToken = nil
    }

    fileprivate func receive(element: AXUIElement, notification: String) {
        guard isValid else { return }
        let ev = AXObserverEvent(notification: AXNotificationName(notification), element: AXElement(element))
        if pendingSet.insert(ev).inserted { pending.append(ev) }
        guard !flushScheduled else { return }
        flushScheduled = true
        let flush: () -> Void = { [weak self] in self?.flush() }
        if coalescingInterval > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + coalescingInterval, execute: flush)
        } else {
            DispatchQueue.main.async(execute: flush)
        }
    }

    private func flush() {
        flushScheduled = false
        guard isValid, !pending.isEmpty else { return }
        let batch = pending
        pending.removeAll(keepingCapacity: true)
        pendingSet.removeAll(keepingCapacity: true)
        onEvents?(batch)
    }
}

private func axObserverSessionCallback(_ observer: AXObserver, _ element: AXUIElement, _ notification: CFString,
                                       _ refcon: UnsafeMutableRawPointer?) {
    guard let refcon else { return }
    let session = Unmanaged<AXObserverSession>.fromOpaque(refcon).takeUnretainedValue()
    session.receive(element: element, notification: notification as String)
}
