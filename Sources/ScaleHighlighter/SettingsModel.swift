import AppKit
import Combine
import OverlayKit
import ScaleKit
import ScaleHighlighterCore

/// Single source of truth for settings + live state shown in the menu and settings tab.
@MainActor
final class SettingsModel: ObservableObject {
    let store: SettingsStore

    @Published var settings: HighlighterSettings {
        didSet {
            guard settings != oldValue else { return }
            store.save(settings)
            onChange?(oldValue)
        }
    }
    /// Current effective scale (nil before the first refresh).
    @Published var resolution: ScaleResolution?
    /// User-facing problem with tracking, nil when fine.
    @Published var statusProblem: String?
    @Published var shortcutError: String?

    /// Called after `settings` changed (with the old value).
    var onChange: ((HighlighterSettings) -> Void)?
    /// Registers a combo for the toggle action; returns an error message or nil.
    var applyShortcutCombo: ((KeyCombo?) -> String?)?

    init(store: SettingsStore) {
        self.store = store
        self.settings = store.load()
    }

    var shortcutCombo: KeyCombo? {
        settings.shortcut.map { KeyCombo(keyCode: $0.keyCode, modifiers: KeyCombo.Modifiers(rawValue: $0.modifiers)) }
    }

    static func setting(for combo: KeyCombo?) -> ShortcutSetting? {
        combo.map { ShortcutSetting(keyCode: $0.keyCode, modifiers: $0.modifiers.rawValue) }
    }

    /// Effective scale for the preview: hidden → nil.
    var previewScale: EffectiveScale? {
        resolution.map { $0.effective } ?? ScaleResolver.resolve(settings: settings, logic: nil, hasSnapshot: false).effective
    }
}
