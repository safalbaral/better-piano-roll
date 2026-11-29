import AppKit
import LogicBridge
import OverlayKit
import PianoRollModel
import SwiftUI
import UnderlayCore

/// Underlay: shows the notes of your other tracks as a faint underlay behind the region being edited.
///
/// Logic exposes notes only for the region open in the piano roll, so this feature learns: each
/// region shown is remembered per project, and shown in the underlay later while other tracks are edited.
///
/// Pipeline: provider snapshot → capture → library (cache + store) → layout → overlay window.
/// The app shell owns the provider and calls `refresh(accessibilityGranted:)` whenever it changes.
@MainActor
public final class UnderlayFeature {
    let model: SettingsModel
    let library: UnderlayLibrary
    let provider: PianoRollProvider
    private let regionOpener: RegionOpening
    private let overlay = OverlayWindowController()
    private let overlayView = UnderlayOverlayView(frame: .zero)
    private var hover: UnderlayHoverController!
    private let toast = OverlayTooltip()
    private var toastWork: DispatchWorkItem?
    private var accessibilityGranted = false
    private let logsCaptures: Bool

    // Capture
    private var scheduler = CaptureScheduler<PianoRollSnapshot>(settleInterval: 0.3)
    private var captureWork: DispatchWorkItem?
    private var captureDeadline: TimeInterval?
    private var saveWork: DispatchWorkItem?

    /// Project last seen in the piano roll (kept while the piano roll is closed).
    private(set) var currentProjectID: String?

    // Diagnostics
    private var diagCaptures: [String] = []
    private var diagSkips: [String] = []
    private var lastSkip: CaptureSkip?
    private var underlayDrawn = 0

    /// Called when something the shell shows (menu-bar icon state) may have changed.
    public var onStateChange: (() -> Void)?

    /// - Parameters:
    ///   - storageFolder: folder name under Application Support for learned notes.
    ///   - regionOpener: opens a track's region when an underlay note is clicked (opt-in setting).
    ///   - style: `filled`, `framed` or `outline` to set the underlay style at launch.
    ///   - logCaptures: collect capture events for `diagnosticsReport()`.
    public init(provider: PianoRollProvider, regionOpener: RegionOpening, defaults: UserDefaults,
                storageFolder: String, style: String? = nil, logCaptures: Bool = false) {
        self.provider = provider
        self.regionOpener = regionOpener
        self.logsCaptures = logCaptures
        model = SettingsModel(store: SettingsStore(storage: defaults))
        library = UnderlayLibrary(store: UnderlayFileStore(directory: UnderlayFileStore.applicationSupportDirectory(folder: storageFolder)))
        if let style, let s = UnderlayStyle(rawValue: style) { model.settings.style = s }

        overlay.setContentView(overlayView)
        overlayView.onBackingChange = { [weak self] in self?.redraw() }
        hover = UnderlayHoverController(overlay: overlay)
        hover.onClick = { [weak self] hit in self?.openRegion(for: hit) }

        model.onChange = { [weak self] old in self?.settingsChanged(from: old) }
        model.applyShortcutCombo = { [weak self] action, combo in self?.registerShortcut(action, combo) }
        model.updateChoices = { [weak self] body in self?.updateChoices(body) }
        model.forgetProject = { [weak self] in self?.confirmForgetProject() }
        model.regionOpeningAvailable = regionOpener.isAvailable
        for action in ShortcutAction.allCases { registerShortcut(action, model.combo(action)) }
    }

    /// Demo only: replaces what was learned for the demo project with the preview scene's tracks.
    public func seedDemoProject() {
        try? library.forget(projectID: PreviewScene.projectID)
        library.replace(PreviewScene.seededCache())
    }

    /// Whether the underlay is switched on (learning continues while it's off).
    public var isEnabled: Bool { model.settings.underlayEnabled }
    /// Whether the underlay is currently drawn.
    public var isShown: Bool { overlay.isShown }

    public func toggle() { model.settings.underlayEnabled.toggle() }

    public func stop() {
        captureWork?.cancel()
        saveWork?.cancel()
        hover.stop()
        library.flush()
        for action in ShortcutAction.allCases { HotKeyCenter.shared.unregister(action.rawValue) }
        overlay.invalidate()
    }

    // MARK: Refresh (the whole pipeline)

    private var isRefreshing = false

    public func refresh(accessibilityGranted: Bool) {
        self.accessibilityGranted = accessibilityGranted
        redraw()
    }

    private func redraw() {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let snap = provider.snapshot
        if let snap, let pid = snap.projectIdentifier, !pid.isEmpty {
            currentProjectID = pid
            library.noteTimelineToken(snap.editing?.timelineToken, projectID: pid)
        }
        scheduleCapture(snap)

        let status = Diagnostics.status(provider: provider.status, accessibilityGranted: accessibilityGranted,
                                        snapshot: snap) { [library] pid in library.cache(for: pid).tracks.count }
        if model.status != status { model.status = status }
        updateProjectSummary(editing: snap?.editing)
        defer { onStateChange?() }

        guard model.settings.underlayEnabled, let snap, snap.isDrawable, snap.geometry.contentFrame != nil,
              let pid = snap.projectIdentifier, !pid.isEmpty, !snap.geometry.overlayFrame.isEmpty else {
            hideOverlay()
            return
        }
        let tracks = underlayTracks(projectID: pid, editing: snap.editing)
        guard !tracks.isEmpty else {
            hideOverlay()
            return
        }
        overlay.update(frame: snap.geometry.overlayFrame, hostWindowID: snap.windowID)
        // Panel's actual top-left (AppKit may have rounded it to the backing grid).
        let local = overlay.localPoint(fromGlobal: .zero)
        let origin = CGPoint(x: -local.x, y: -local.y)
        let input = UnderlayLayoutInput(geometry: snap.geometry, realNotes: snap.notes, viewOrigin: origin,
                                     backingScale: overlay.panel.backingScaleFactor, tracks: tracks,
                                     appearance: UnderlayAppearance(settings: model.settings))
        let plan = UnderlayLayout.plan(input)
        overlayView.plan = plan
        underlayDrawn = plan.underlayNoteCount
        if plan.isEmpty { overlay.hide() } else { overlay.show() }
        hover.update(plan: plan, grid: snap.geometry.gridFrame, origin: origin, mode: hoverMode)
    }

    private func hideOverlay() {
        overlay.hide()
        overlayView.plan = UnderlayPlan()
        underlayDrawn = 0
        hover.stop()
    }

    private var hoverMode: UnderlayHoverController.Mode {
        if model.settings.clickUnderlayNoteOpensRegion, regionOpener.isAvailable { return .clickable }
        return model.settings.hoverTooltips ? .hoverOnly : .off
    }

    /// Tracks to show in the underlay, in drawing order, with their colours and indexes.
    private func underlayTracks(projectID pid: String, editing: EditingContext?) -> [UnderlayTrackInput] {
        let cache = library.cache(for: pid)
        let ids = UnderlaySelection.visibleTrackIDs(tracks: cache.tracks.values.map(\.key), choices: cache.choices,
                                                 editingID: TrackKey(editing: editing)?.id,
                                                 staleIDs: cache.staleTrackIDs, showStale: model.settings.showStaleTracks)
        return ids.compactMap { id in
            guard let record = cache.tracks[id], let index = library.index(projectID: pid, trackID: id),
                  index.count > 0 else { return nil }
            return UnderlayTrackInput(id: id, name: record.key.name,
                                   color: UnderlayPalette.color(for: id, settings: model.settings, choices: cache.choices),
                                   index: index)
        }
    }

    private func settingsChanged(from old: UnderlaySettings) {
        let new = model.settings
        if new.toggleShortcut != old.toggleShortcut { syncShortcutRegistration(.toggleUnderlay) }
        if new.pickShortcut != old.pickShortcut { syncShortcutRegistration(.togglePicked) }
        redraw()
    }

    // MARK: Capture

    /// Feeds the scheduler; a capture happens once the snapshot has been stable for the settle time.
    private func scheduleCapture(_ snap: PianoRollSnapshot?) {
        let capturable = (snap?.isDrawable == true) ? snap : nil
        let now = ProcessInfo.processInfo.systemUptime
        guard let deadline = scheduler.update(capturable, now: now) else {
            captureWork?.cancel()
            captureWork = nil
            captureDeadline = nil
            return
        }
        if captureDeadline == deadline, captureWork != nil { return }
        captureWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.captureFired() }
        }
        captureWork = work
        captureDeadline = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline - now), execute: work)
    }

    private func captureFired() {
        captureWork = nil
        captureDeadline = nil
        guard let snap = scheduler.fire(now: ProcessInfo.processInfo.systemUptime) else {
            scheduleCapture(provider.snapshot)
            return
        }
        switch Capture.observe(snap) {
        case .success(let observation):
            lastSkip = nil
            let event = library.apply(observation)
            if logsCaptures { diagCaptures.append(Diagnostics.describe(event)) }
            scheduleSave()
            redraw()
        case .failure(let e):
            if logsCaptures, e.skip != lastSkip { diagSkips.append(e.skip.explanation) }
            lastSkip = e.skip
        }
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                for error in self.library.flush() {
                    FileHandle.standardError.write(Data("[Underlay] save failed: \(error)\n".utf8))
                }
            }
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    // MARK: Project choices

    private func updateProjectSummary(editing: EditingContext?) {
        guard let pid = currentProjectID else {
            if model.project != nil { model.project = nil }
            return
        }
        let cache = library.cache(for: pid)
        let editingID = TrackKey(editing: editing)?.id
        let rows = cache.sortedTracks.map { t -> TrackRow in
            let id = t.key.id
            return TrackRow(id: id, key: t.key, noteCount: t.noteCount, regionCount: t.regions.count,
                            isStale: cache.isStale(t), isEditing: id == editingID,
                            color: UnderlayPalette.color(for: id, settings: model.settings, choices: cache.choices),
                            hasOverride: cache.choices.colorOverrides[id] != nil,
                            isHidden: cache.choices.hidden.contains(id), isPicked: cache.choices.isPicked(id),
                            isSolo: cache.choices.solo == id,
                            isSelected: UnderlaySelection.isSelected(id, choices: cache.choices))
        }
        let name = ((pid as NSString).lastPathComponent as NSString).deletingPathExtension
        let summary = ProjectSummary(projectID: pid, displayName: name.isEmpty ? pid : name, choices: cache.choices,
                                     rows: rows, editingID: editingID, noteCount: cache.noteCount)
        if model.project != summary { model.project = summary }
    }

    func updateChoices(_ body: (inout ProjectChoices) -> Void) {
        guard let pid = currentProjectID else { return }
        library.updateChoices(projectID: pid, body)
        scheduleSave()
        redraw()
    }

    /// The edited track, if known.
    var editingKey: TrackKey? { TrackKey(editing: provider.snapshot?.editing) }

    func togglePickedForEditedTrack() {
        guard let key = editingKey, currentProjectID != nil else {
            showToast("Can’t tell which track is open")
            return
        }
        var added = false
        updateChoices { c in
            c.togglePicked(key.id)
            added = c.isPicked(key.id)
            if added, c.mode == .allTracks { c.mode = .pickedTracks }
        }
        showToast(added ? "“\(key.name)” added to picked tracks" : "“\(key.name)” removed from picked tracks")
    }

    func confirmForgetProject() {
        guard let summary = model.project else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Forget notes for “\(summary.displayName)”?"
        alert.informativeText = "This forgets the \(summary.noteCount) notes learned from \(summary.rows.count) track\(summary.rows.count == 1 ? "" : "s") in this project, and your track choices. Your Logic project is not changed. Open each region again to re-learn it."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Forget Notes")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try library.forget(projectID: summary.projectID)
        } catch {
            FileHandle.standardError.write(Data("[Underlay] could not delete stored notes: \(error)\n".utf8))
        }
        scheduler.reset()
        redraw()
    }

    private func openRegion(for hit: UnderlayHit) {
        guard model.settings.clickUnderlayNoteOpensRegion, regionOpener.isAvailable, let pid = currentProjectID,
              let key = library.cache(for: pid).tracks[hit.trackID]?.key else { return }
        if !regionOpener.openRegion(track: key, regionName: hit.regionName, atUnitX: hit.unitStart) {
            showToast("Couldn’t open “\(key.name)”")
        }
    }

    private func showToast(_ text: String) {
        toast.show(text, near: ScreenCoordinates.mouseLocationTopLeft)
        toastWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.toast.hide() } }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    // MARK: Shortcuts

    /// Registers (or clears) the combo for an action. Returns an error message on failure; the
    /// previous binding stays active in that case.
    @discardableResult
    func registerShortcut(_ action: ShortcutAction, _ combo: KeyCombo?) -> String? {
        guard let combo else {
            HotKeyCenter.shared.unregister(action.rawValue)
            model.shortcutErrors[action] = nil
            return nil
        }
        do {
            try HotKeyCenter.shared.register(combo, for: action.rawValue) { [weak self] in self?.perform(action) }
            model.shortcutErrors[action] = nil
            return nil
        } catch {
            let message = (error as? HotKeyError)?.description ?? error.localizedDescription
            model.shortcutErrors[action] = message
            return message
        }
    }

    private func syncShortcutRegistration(_ action: ShortcutAction) {
        let wanted = model.combo(action)
        if wanted != nil, HotKeyCenter.shared.combo(for: action.rawValue) == wanted { return }
        registerShortcut(action, wanted)
    }

    private func perform(_ action: ShortcutAction) {
        switch action {
        case .toggleUnderlay: toggle()
        case .togglePicked: togglePickedForEditedTrack()
        }
    }

    /// Tracks the host lists that have not been learned yet (empty when the host can't list them).
    func unlearnedTracks() -> [TrackKey] {
        guard let lister = provider as? TrackListing, let summary = model.project else { return [] }
        let known = Set(summary.rows.map(\.id))
        return lister.listTracks().compactMap { TrackKey(editing: $0) }.filter { !known.contains($0.id) }
    }

    // MARK: Settings tab

    public func makeSettingsView() -> AnyView {
        AnyView(SettingsView(model: model))
    }

    // MARK: Diagnostics

    /// Multi-line report for `--diagnose`; clears the capture log.
    public func diagnosticsReport() -> String {
        let text = Diagnostics.report(provider: provider.status, status: model.status, snapshot: provider.snapshot,
                                      cache: currentProjectID.map { library.cache(for: $0) },
                                      captures: diagCaptures, skips: diagSkips,
                                      underlayDrawn: underlayDrawn, overlayShown: overlay.isShown)
        diagCaptures.removeAll()
        diagSkips.removeAll()
        return text
    }
}
