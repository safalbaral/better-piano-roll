import AppKit
import OverlayKit
import PianoRollModel
import ScaleKit
import SwiftUI
import ScaleHighlighterCore

/// Scale highlighting: tints the rows of the current key and scale on top of the piano roll.
///
/// The app shell owns the provider and calls `refresh(...)` whenever it changes. This feature owns
/// its settings, its overlay window, its menu section, its settings tab and its toggle shortcut.
@MainActor
public final class ScaleHighlighterFeature {
    static let toggleAction = "scaleHighlighter.toggle"

    let model: SettingsModel
    private let overlay = OverlayWindowController()
    private let overlayView = OverlayView(frame: .zero)

    /// Last inputs, so settings changes can redraw without a provider event.
    private var lastSnapshot: PianoRollSnapshot?
    private var lastStatus: ProviderStatus = .hostNotRunning
    private var lastAccessibility = false
    private var isRefreshing = false

    /// Called when something the shell shows (menu-bar icon state) may have changed.
    public var onStateChange: (() -> Void)?

    public init(defaults: UserDefaults) {
        model = SettingsModel(store: SettingsStore(storage: defaults))
        overlay.setContentView(overlayView)
        overlayView.onBackingChange = { [weak self] in self?.redraw() }
        model.onChange = { [weak self] old in self?.settingsChanged(from: old) }
        model.applyShortcutCombo = { [weak self] combo in self?.registerShortcut(combo) }
        registerShortcut(model.shortcutCombo)
    }

    /// Whether the overlay is switched on (regardless of whether Logic is showing a piano roll).
    public var isEnabled: Bool { model.settings.overlayEnabled }
    /// Whether the overlay is currently drawn.
    public var isShown: Bool { overlay.isShown }

    public func toggle() { model.settings.overlayEnabled.toggle() }

    public func stop() {
        HotKeyCenter.shared.unregister(Self.toggleAction)
        overlay.invalidate()
    }

    // MARK: Refresh

    public func refresh(snapshot: PianoRollSnapshot?, status: ProviderStatus, accessibilityGranted: Bool) {
        lastSnapshot = snapshot
        lastStatus = status
        lastAccessibility = accessibilityGranted
        redraw()
    }

    private func redraw() {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let snap = lastSnapshot
        let resolution = ScaleResolver.resolve(settings: model.settings, logic: snap?.scale, hasSnapshot: snap != nil)
        if let f = ScaleResolver.followedToRemember(resolution), f != model.settings.lastFollowed {
            model.settings.lastFollowed = f   // re-entrant refresh is suppressed by isRefreshing
        }
        if model.resolution != resolution { model.resolution = resolution }

        let problem = model.settings.overlayEnabled
            ? Diagnostics.statusProblem(status: lastStatus, accessibilityGranted: lastAccessibility, snapshot: snap)
            : nil
        if model.statusProblem != problem { model.statusProblem = problem }

        guard model.settings.overlayEnabled, let snap, snap.isDrawable, let effective = resolution.effective,
              !snap.geometry.overlayFrame.isEmpty else {
            overlay.hide()
            onStateChange?()
            return
        }
        overlay.update(frame: snap.geometry.overlayFrame, hostWindowID: snap.windowID)
        // Panel's actual top-left (AppKit may have rounded it to the backing grid).
        let local = overlay.localPoint(fromGlobal: .zero)
        let origin = CGPoint(x: -local.x, y: -local.y)
        let input = RenderInput(geometry: snap.geometry, notes: snap.notes, viewOrigin: origin,
                                backingScale: overlay.panel.backingScaleFactor, root: effective.root,
                                scale: effective.scale, style: HighlightStyle(settings: model.settings))
        overlayView.plan = OverlayRenderer.plan(input)
        overlay.show()
        onStateChange?()
    }

    private func settingsChanged(from old: HighlighterSettings) {
        if model.settings.shortcut != old.shortcut { syncShortcutRegistration() }
        redraw()
    }

    // MARK: Shortcut

    /// Registers (or clears) the toggle combo. Returns an error message on failure; the previous
    /// binding stays active in that case.
    @discardableResult
    func registerShortcut(_ combo: KeyCombo?) -> String? {
        guard let combo else {
            HotKeyCenter.shared.unregister(Self.toggleAction)
            model.shortcutError = nil
            return nil
        }
        do {
            try HotKeyCenter.shared.register(combo, for: Self.toggleAction) { [weak self] in self?.toggle() }
            model.shortcutError = nil
            return nil
        } catch {
            let message = (error as? HotKeyError)?.description ?? error.localizedDescription
            model.shortcutError = message
            return message
        }
    }

    /// Keeps the registration in sync after `settings.shortcut` changed (no-op if already bound).
    private func syncShortcutRegistration() {
        let wanted = model.shortcutCombo
        if wanted != nil, HotKeyCenter.shared.combo(for: Self.toggleAction) == wanted { return }
        registerShortcut(wanted)
    }

    // MARK: Settings tab

    public func makeSettingsView() -> AnyView {
        AnyView(SettingsView(model: model))
    }

    // MARK: Diagnostics

    public func diagnosticsReport(status: ProviderStatus, snapshot: PianoRollSnapshot?) -> String {
        Diagnostics.report(status: status, snapshot: snapshot, resolution: model.resolution,
                           overlayShown: overlay.isShown, planRects: overlayView.plan.rectCount)
    }
}
