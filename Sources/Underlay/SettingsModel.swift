import AppKit
import Combine
import OverlayKit
import UnderlayCore

/// One row of the per-project track list (menu and settings).
struct TrackRow: Identifiable, Equatable {
    var id: String
    var key: TrackKey
    var noteCount: Int
    var regionCount: Int
    var isStale: Bool
    var isEditing: Bool
    var color: RGBAColor
    var hasOverride: Bool
    var isHidden: Bool
    var isPicked: Bool
    var isSolo: Bool
    /// Would be shown in the underlay (when not the edited track).
    var isSelected: Bool
}

/// The project the settings tab and menu describe (the one last seen in the piano roll).
struct ProjectSummary: Equatable {
    var projectID: String
    var displayName: String
    var choices: ProjectChoices
    var rows: [TrackRow]
    var editingID: String?
    var noteCount: Int
}

/// Global shortcut actions.
enum ShortcutAction: String, CaseIterable {
    case toggleUnderlay
    case togglePicked

    var title: String {
        switch self {
        case .toggleUnderlay: return "Show/hide underlay"
        case .togglePicked: return "Add/remove edited track to picked"
        }
    }
}

/// Single source of truth for settings + live state shown in the menu and settings tab.
@MainActor
final class SettingsModel: ObservableObject {
    let store: SettingsStore

    @Published var settings: UnderlaySettings {
        didSet {
            guard settings != oldValue else { return }
            store.save(settings)
            onChange?(oldValue)
        }
    }
    @Published var status: UnderlayStatus = .hostNotRunning
    @Published var project: ProjectSummary?
    @Published var shortcutErrors: [ShortcutAction: String] = [:]
    @Published var regionOpeningAvailable = false

    /// Called after `settings` changed (with the old value).
    var onChange: ((UnderlaySettings) -> Void)?
    /// Registers a combo for an action; returns an error message or nil.
    var applyShortcutCombo: ((ShortcutAction, KeyCombo?) -> String?)?
    /// Mutates the current project's choices.
    var updateChoices: (((inout ProjectChoices) -> Void) -> Void)?
    /// Asks to forget the current project's notes (shows a confirmation).
    var forgetProject: (() -> Void)?

    init(store: SettingsStore) {
        self.store = store
        self.settings = store.load()
    }

    func shortcutSetting(_ action: ShortcutAction) -> ShortcutSetting? {
        switch action {
        case .toggleUnderlay: return settings.toggleShortcut
        case .togglePicked: return settings.pickShortcut
        }
    }

    func setShortcutSetting(_ s: ShortcutSetting?, for action: ShortcutAction) {
        switch action {
        case .toggleUnderlay: settings.toggleShortcut = s
        case .togglePicked: settings.pickShortcut = s
        }
    }

    func combo(_ action: ShortcutAction) -> KeyCombo? {
        shortcutSetting(action).map { KeyCombo(keyCode: $0.keyCode, modifiers: KeyCombo.Modifiers(rawValue: $0.modifiers)) }
    }

    static func setting(for combo: KeyCombo?) -> ShortcutSetting? {
        combo.map { ShortcutSetting(keyCode: $0.keyCode, modifiers: $0.modifiers.rawValue) }
    }
}
