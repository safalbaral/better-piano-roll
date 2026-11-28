import AppKit
import Carbon.HIToolbox

public enum HotKeyError: Error, Equatable, CustomStringConvertible {
    /// Another registration (this or another process, or a system-reserved shortcut that is
    /// registered exclusively) already owns the combo.
    case alreadyTaken(KeyCombo)
    /// ⌃/⌥/⌘ missing and not a function key.
    case invalidCombo(KeyCombo)
    case installHandlerFailed(OSStatus)
    case registrationFailed(KeyCombo, OSStatus)

    public var description: String {
        switch self {
        case .alreadyTaken(let c): return "\(c.displayString) is already in use by another app or shortcut."
        case .invalidCombo(let c): return "\(c.displayString) needs ⌃, ⌥ or ⌘ (or must be a function key)."
        case .installHandlerFailed(let s): return "Could not install the hot-key handler (OSStatus \(s))."
        case .registrationFailed(let c, let s): return "Could not register \(c.displayString) (OSStatus \(s))."
        }
    }
}

/// System-wide hot keys via Carbon `RegisterEventHotKey`. Needs no Accessibility or Input
/// Monitoring permission and works while the app is inactive. Bindings are keyed by an action
/// identifier chosen by the app (e.g. "toggleOverlay"), so they can be persisted and re-bound.
@MainActor
public final class HotKeyCenter {
    public static let shared = HotKeyCenter()

    private struct Binding {
        var combo: KeyCombo
        var handler: () -> Void
        var numericID: UInt32
        var ref: EventHotKeyRef?
    }

    private var bindings: [String: Binding] = [:]
    private var actionForNumericID: [UInt32: String] = [:]
    private var nextNumericID: UInt32 = 1
    private var handlerRef: EventHandlerRef?
    private var suspendCount = 0
    /// Four-char code identifying our hot keys ('OvKt').
    private static let signature: OSType = 0x4F76_4B74

    private init() {}

    /// Current binding for an action.
    public func combo(for action: String) -> KeyCombo? { bindings[action]?.combo }
    public var registeredActions: [String: KeyCombo] { bindings.mapValues(\.combo) }
    public var isSuspended: Bool { suspendCount > 0 }

    /// Binds `combo` to `action`, replacing any existing binding of that action. On failure the
    /// previous binding of `action` (if any) is left registered and the error is thrown.
    public func register(_ combo: KeyCombo, for action: String, handler: @escaping () -> Void) throws {
        guard combo.isValidGlobalShortcut else { throw HotKeyError.invalidCombo(combo) }
        try installHandlerIfNeeded()

        // Same combo already bound to this action: just swap the handler.
        if var existing = bindings[action], existing.combo == combo {
            existing.handler = handler
            bindings[action] = existing
            return
        }
        if bindings.contains(where: { $0.key != action && $0.value.combo == combo }) {
            throw HotKeyError.alreadyTaken(combo)
        }

        let numericID = nextNumericID
        nextNumericID += 1
        var ref: EventHotKeyRef?
        if !isSuspended {
            ref = try Self.registerCarbon(combo, numericID: numericID)
        }
        if let old = bindings[action] {
            if let oldRef = old.ref { UnregisterEventHotKey(oldRef) }
            actionForNumericID[old.numericID] = nil
        }
        bindings[action] = Binding(combo: combo, handler: handler, numericID: numericID, ref: ref)
        actionForNumericID[numericID] = action
    }

    /// Re-binds an existing action to a new combo, keeping its handler. Atomic: on failure the old
    /// combo stays active.
    public func rebind(_ action: String, to combo: KeyCombo) throws {
        guard let existing = bindings[action] else { return }
        try register(combo, for: action, handler: existing.handler)
    }

    public func unregister(_ action: String) {
        guard let b = bindings.removeValue(forKey: action) else { return }
        if let ref = b.ref { UnregisterEventHotKey(ref) }
        actionForNumericID[b.numericID] = nil
    }

    public func unregisterAll() {
        for action in Array(bindings.keys) { unregister(action) }
    }

    /// Temporarily releases all hot keys (e.g. while a shortcut recorder is capturing, so the
    /// currently-bound combo can be typed). Nestable; balance with `resume()`.
    public func suspend() {
        suspendCount += 1
        guard suspendCount == 1 else { return }
        for (action, var b) in bindings {
            if let ref = b.ref { UnregisterEventHotKey(ref) }
            b.ref = nil
            bindings[action] = b
        }
    }

    public func resume() {
        guard suspendCount > 0 else { return }
        suspendCount -= 1
        guard suspendCount == 0 else { return }
        for (action, var b) in bindings {
            // Another app may have grabbed the combo meanwhile; keep the binding but inactive.
            b.ref = try? Self.registerCarbon(b.combo, numericID: b.numericID)
            bindings[action] = b
        }
    }

    /// Whether the action's combo is actually registered with the system right now.
    public func isActive(_ action: String) -> Bool { bindings[action]?.ref != nil }

    /// Checks whether a combo could be registered right now, without keeping it.
    public func isAvailable(_ combo: KeyCombo) -> Bool {
        if bindings.values.contains(where: { $0.combo == combo }) { return false }
        guard let ref = try? Self.registerCarbon(combo, numericID: 0xFFFF_FFFF) else { return false }
        UnregisterEventHotKey(ref)
        return true
    }

    // MARK: Carbon

    private static func registerCarbon(_ combo: KeyCombo, numericID: UInt32) throws -> EventHotKeyRef {
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: signature, id: numericID)
        let status = RegisterEventHotKey(UInt32(combo.keyCode), combo.modifiers.carbonFlags, hotKeyID,
                                         GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &ref)
        if status == eventHotKeyExistsErr { throw HotKeyError.alreadyTaken(combo) }
        guard status == noErr, let ref else { throw HotKeyError.registrationFailed(combo, status) }
        return ref
    }

    private func installHandlerIfNeeded() throws {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ -> OSStatus in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let err = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                        nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard err == noErr, hotKeyID.signature == HotKeyCenter.signature else {
                return OSStatus(eventNotHandledErr)
            }
            let id = hotKeyID.id
            // Carbon dispatches on the main thread. Run the handler on the next turn so the
            // client can freely (un)register from inside it.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { HotKeyCenter.shared.fire(numericID: id) }
            }
            return noErr
        }, 1, &spec, nil, &handlerRef)
        guard status == noErr else { throw HotKeyError.installHandlerFailed(status) }
    }

    private func fire(numericID: UInt32) {
        guard !isSuspended, let action = actionForNumericID[numericID], let b = bindings[action] else { return }
        b.handler()
    }

    #if DEBUG
    /// Test hook: simulates the system delivering the hot key for `action`.
    public func _simulatePress(_ action: String) {
        if let b = bindings[action] { fire(numericID: b.numericID) }
    }
    #endif
}
