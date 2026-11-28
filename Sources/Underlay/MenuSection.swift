import AppKit
import OverlayKit
import UnderlayCore

/// The Underlay part of the menu-bar menu (rebuilt each time the menu opens).
extension UnderlayFeature {
    public func addMenuItems(to menu: NSMenu) {
        let s = model.settings
        menu.addItem(MenuItems.sectionTitle("Underlay"))

        let toggle = NSMenuItem(title: "Show Underlay", state: s.underlayEnabled ? .on : .off) { [weak self] in
            self?.toggle()
        }
        if let combo = model.combo(.toggleUnderlay) {
            toggle.attributedTitle = MenuItems.titleWithShortcut("Show Underlay", shortcut: combo.displayString)
        }
        menu.addItem(toggle)

        // Status line. Host-level problems (permission, Logic not running, no piano roll) are shown
        // once by the app, above both features.
        switch model.status {
        case .accessibilityMissing, .hostNotRunning, .pianoRollNotOpen:
            break
        case let status:
            menu.addItem(MenuItems.info((status.isProblem ? "⚠︎ " : "") + status.message))
        }
        for action in ShortcutAction.allCases {
            if let err = model.shortcutErrors[action] { menu.addItem(MenuItems.info("⚠︎ Shortcut: \(err)")) }
        }

        if let project = model.project {
            menu.addItem(MenuItems.submenu("Tracks in “\(project.displayName)”", items: trackItems(project: project)))
        } else {
            menu.addItem(MenuItems.info("Tracks: open a region in Logic to start learning"))
        }
        menu.addItem(MenuItems.submenu("Underlay Style", items: styleItems()))
        if let project = model.project {
            menu.addItem(NSMenuItem(title: "Forget Notes for “\(project.displayName)”…",
                                    isEnabled: !project.rows.isEmpty) { [weak self] in
                self?.confirmForgetProject()
            })
        }
    }

    private func trackItems(project: ProjectSummary) -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        let c = project.choices
        items.append(NSMenuItem(title: "All Tracks", state: c.mode == .allTracks ? .on : .off) { [weak self] in
            self?.updateChoices { $0.mode = .allTracks }
        })
        items.append(NSMenuItem(title: "Picked Tracks Only", state: c.mode == .pickedTracks ? .on : .off) { [weak self] in
            self?.updateChoices { $0.mode = .pickedTracks }
        })
        items.append(.separator())

        let header = project.rows.isEmpty ? "Nothing learned yet in “\(project.displayName)”"
                                          : "Tracks in “\(project.displayName)”"
        items.append(MenuItems.header(header, detail: project.rows.isEmpty
            ? "Open a region once and its notes are remembered."
            : "Click to show/hide · ⌥-click to solo"))

        for row in project.rows {
            let item = trackItem(row, mode: c.mode)
            items.append(item)
            if !row.isEditing {
                // Shown instead of `item` while ⌥ is held.
                let solo = NSMenuItem(title: row.isSolo ? "Unsolo \(row.key.name)" : "Solo \(row.key.name)",
                                      state: row.isSolo ? .on : .off) { [weak self] in
                    self?.updateChoices { $0.toggleSolo(row.id) }
                }
                solo.image = Self.swatch(row.color)
                solo.isAlternate = true
                solo.keyEquivalentModifierMask = .option
                items.append(solo)
            }
        }
        for key in unlearnedTracks() {
            let item = NSMenuItem(title: "\(key.name) — not learned yet", action: nil, keyEquivalent: "")
            item.isEnabled = false
            item.image = Self.swatch(nil)
            items.append(item)
        }
        if let solo = c.solo, let row = project.rows.first(where: { $0.id == solo }) {
            items.append(NSMenuItem(title: "Clear Solo (\(row.key.name))") { [weak self] in
                self?.updateChoices { $0.solo = nil }
            })
        }

        if let key = editingKey {
            let picked = c.isPicked(key.id)
            let title = picked ? "Remove “\(key.name)” from Picked" : "Add “\(key.name)” to Picked"
            let item = NSMenuItem(title: title) { [weak self] in self?.togglePickedForEditedTrack() }
            if let combo = model.combo(.togglePicked) {
                item.attributedTitle = MenuItems.titleWithShortcut(title, shortcut: combo.displayString)
            }
            items.append(item)
        }
        return items
    }

    private func trackItem(_ row: TrackRow, mode: SelectionMode) -> NSMenuItem {
        var detail = "\(row.noteCount) note\(row.noteCount == 1 ? "" : "s")"
        if row.isStale { detail += " · stale" }
        if row.isEditing { detail += " · editing" }
        if row.isSolo { detail += " · solo" }
        let title = "\(row.key.name)"
        let item = NSMenuItem(title: title, state: row.isSelected ? .on : .off, isEnabled: !row.isEditing) { [weak self] in
            self?.updateChoices { c in
                switch mode {
                case .allTracks:
                    c.toggleHidden(row.id)
                case .pickedTracks:
                    if c.hidden.contains(row.id) { c.hidden.remove(row.id) } else { c.togglePicked(row.id) }
                }
            }
        }
        item.attributedTitle = MenuItems.titleWithDetail(title, detail: detail, smallDetail: true, dim: row.isStale || row.isEditing)
        item.image = Self.swatch(row.color)
        // Must differ from the ⌥ alternate's mask (the default would be ⌘).
        item.keyEquivalentModifierMask = []
        return item
    }

    private func styleItems() -> [NSMenuItem] {
        let s = model.settings
        var items = UnderlayStyle.allCases.map { style in
            NSMenuItem(title: style.title, state: s.style == style ? .on : .off) { [weak self] in
                self?.model.settings.style = style
            }
        }
        items.append(.separator())
        items.append(NSMenuItem(title: "Colour per Track", state: s.colorMode == .perTrack ? .on : .off) { [weak self] in
            self?.model.settings.colorMode = .perTrack
        })
        items.append(NSMenuItem(title: "One Colour for All", state: s.colorMode == .single ? .on : .off) { [weak self] in
            self?.model.settings.colorMode = .single
        })
        items.append(.separator())
        items.append(NSMenuItem(title: "Show Stale Tracks", state: s.showStaleTracks ? .on : .off) { [weak self] in
            self?.model.settings.showStaleTracks.toggle()
        })
        return items
    }

    /// Small rounded colour swatch; nil colour = empty outline.
    static func swatch(_ color: RGBAColor?) -> NSImage {
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 2), xRadius: 2, yRadius: 2)
            if let color {
                color.nsColor.setFill()
                path.fill()
            } else {
                NSColor.tertiaryLabelColor.setStroke()
                path.lineWidth = 1
                path.stroke()
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}
