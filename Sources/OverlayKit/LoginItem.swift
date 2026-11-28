import Foundation
import ServiceManagement

/// "Open at Login" via `SMAppService.mainApp` (macOS 13+). Safe when running unbundled
/// (`swift run`): reports `.unavailable` and `setEnabled` throws instead of misbehaving.
@MainActor
public enum LoginItem {
    public enum Status: Equatable, Sendable {
        case enabled
        case disabled
        /// Registered, but the user must allow it in System Settings › General › Login Items.
        case requiresApproval
        /// Not running from an .app bundle, so there is nothing to register.
        case unavailable
    }

    public enum LoginItemError: Error, CustomStringConvertible {
        case notBundled
        case serviceError(Error)
        public var description: String {
            switch self {
            case .notBundled: return "Open at Login is only available when running from an .app bundle."
            case .serviceError(let e): return e.localizedDescription
            }
        }
    }

    /// True when running from a real .app bundle with a bundle identifier.
    public static var isAvailable: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    public static var status: Status {
        guard isAvailable else { return .unavailable }
        switch SMAppService.mainApp.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notRegistered, .notFound: return .disabled
        @unknown default: return .disabled
        }
    }

    public static var isEnabled: Bool { status == .enabled }

    public static func setEnabled(_ enabled: Bool) throws {
        guard isAvailable else { throw LoginItemError.notBundled }
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            } else {
                if SMAppService.mainApp.status != .notRegistered { try SMAppService.mainApp.unregister() }
            }
        } catch {
            throw LoginItemError.serviceError(error)
        }
    }

    /// Opens System Settings › General › Login Items (for `.requiresApproval`).
    public static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
