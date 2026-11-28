import Foundation

/// One-off global hot key registration (a thin token over `HotKeyCenter`).
/// Prefer `HotKeyCenter` with named actions when the binding is user-configurable.
@MainActor
public final class GlobalHotKey {
    public let combo: KeyCombo
    private let action = "GlobalHotKey." + UUID().uuidString
    public private(set) var isRegistered = true

    /// Throws `HotKeyError.alreadyTaken` if the combo is in use.
    public init(_ combo: KeyCombo, handler: @escaping () -> Void) throws {
        self.combo = combo
        try HotKeyCenter.shared.register(combo, for: action, handler: handler)
    }

    public func unregister() {
        guard isRegistered else { return }
        isRegistered = false
        HotKeyCenter.shared.unregister(action)
    }
}
