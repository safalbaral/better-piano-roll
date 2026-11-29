import AppKit
import OverlayKit
import ScaleKit
import ScaleHighlighterCore

/// The Scale Highlighter's part of the menu-bar menu (rebuilt each time the menu opens).
extension ScaleHighlighterFeature {
    public func addMenuItems(to menu: NSMenu) {
        let s = model.settings
        menu.addItem(MenuItems.sectionTitle("Scale Highlighter"))

        let toggle = NSMenuItem(title: "Show Scale Highlight", state: s.overlayEnabled ? .on : .off) { [weak self] in
            self?.toggle()
        }
        if let combo = model.shortcutCombo {
            toggle.attributedTitle = MenuItems.titleWithShortcut("Show Scale Highlight", shortcut: combo.displayString)
        }
        menu.addItem(toggle)
        if let err = model.shortcutError {
            menu.addItem(MenuItems.info("⚠︎ Shortcut: \(err)"))
        }

        // Current key + scale and where it comes from.
        if s.overlayEnabled {
            switch model.resolution {
            case .show(let e)?:
                menu.addItem(MenuItems.header(e.title(s.accidentals), detail: e.originDescription))
            case .hidden(let issue)?:
                menu.addItem(MenuItems.header("Highlight hidden", detail: issue.explanation))
            case nil:
                break
            }
        }

        menu.addItem(MenuItems.submenu("Source", items: sourceItems()))
        menu.addItem(MenuItems.submenu("Key", items: (0..<12).map { pc in
            let current = model.resolution?.effective?.root ?? s.manualRoot
            return NSMenuItem(title: PitchClass.name(pc, preferring: s.accidentals, unicode: true),
                              state: pc == current ? .on : .off) { [weak self] in
                self?.chooseManual(root: pc, scaleID: nil)
            }
        }))
        menu.addItem(MenuItems.submenu("Scale", items: ScaleCatalog.all.map { scale in
            let current = model.resolution?.effective?.scale.id ?? s.manualScaleID
            return NSMenuItem(title: scale.name, state: scale.id == current ? .on : .off) { [weak self] in
                self?.chooseManual(root: nil, scaleID: scale.id)
            }
        }))
        menu.addItem(MenuItems.submenu("Highlight Mode", items: [
            (HighlightMode.tint, "Highlight In-Scale Rows"),
            (.dim, "Fade Out-of-Scale Rows"),
            (.rootOnly, "Roots Only"),
        ].map { mode, title in
            NSMenuItem(title: title, state: s.mode == mode ? .on : .off) { [weak self] in
                self?.model.settings.mode = mode
            }
        }))
    }

    private func sourceItems() -> [NSMenuItem] {
        let s = model.settings
        var items: [NSMenuItem] = [
            NSMenuItem(title: "Follow Logic’s Scale Quantize", state: s.source == .followLogic ? .on : .off) { [weak self] in
                self?.model.settings.source = .followLogic
            },
            NSMenuItem(title: "Manual", state: s.source == .manual ? .on : .off) { [weak self] in
                self?.model.settings.source = .manual
            },
            .separator(),
        ]
        let header = NSMenuItem(title: "When Logic’s Scale Is Unavailable", action: nil, keyEquivalent: "")
        header.isEnabled = false
        items.append(header)
        for (fallback, title) in [(FollowFallback.lastFollowedThenManual, "Keep Last Scale from Logic"),
                                  (.manual, "Use Manual Key & Scale"),
                                  (.hide, "Hide Highlight")] {
            let item = NSMenuItem(title: title, state: s.followFallback == fallback ? .on : .off) { [weak self] in
                self?.model.settings.followFallback = fallback
            }
            item.indentationLevel = 1
            items.append(item)
        }
        return items
    }

    /// Picking a key or scale from the menu means "use this": switches to Manual, seeding the other
    /// half from what is currently shown so only the chosen part changes.
    private func chooseManual(root: Int?, scaleID: String?) {
        var s = model.settings
        if let shown = model.resolution?.effective, s.source == .followLogic {
            s.manualRoot = shown.root
            s.manualScaleID = shown.scale.id
        }
        if let root { s.manualRoot = root }
        if let scaleID { s.manualScaleID = scaleID }
        s.source = .manual
        model.settings = s
    }
}
