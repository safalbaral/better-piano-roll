import AppKit

/// Menu-bar item with an SF Symbol template icon and a menu rebuilt every time it opens.
@MainActor
public final class StatusItemController: NSObject, NSMenuDelegate {
    public let statusItem: NSStatusItem
    private let menu = NSMenu()
    private let buildMenu: (NSMenu) -> Void

    /// - Parameters:
    ///   - symbolName: SF Symbol name; falls back to `fallbackTitle` if unavailable.
    ///   - buildMenu: called with an emptied menu right before it opens. Add items; set targets
    ///     on your own objects (the controller does not retain targets).
    public init(symbolName: String, accessibilityDescription: String, fallbackTitle: String = "●",
                buildMenu: @escaping (NSMenu) -> Void) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.buildMenu = buildMenu
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu
        statusItem.behavior = []
        setSymbol(symbolName, accessibilityDescription: accessibilityDescription, fallbackTitle: fallbackTitle)
    }

    public func setSymbol(_ name: String, accessibilityDescription: String, fallbackTitle: String = "●") {
        guard let button = statusItem.button else { return }
        if let image = NSImage(systemSymbolName: name, accessibilityDescription: accessibilityDescription) {
            image.isTemplate = true
            button.image = image
            button.title = ""
        } else {
            button.image = nil
            button.title = fallbackTitle
        }
        button.setAccessibilityLabel(accessibilityDescription)
        button.toolTip = accessibilityDescription
    }

    /// Dims the icon (e.g. while idle / no host running).
    public var isDimmed: Bool {
        get { statusItem.button?.appearsDisabled ?? false }
        set { statusItem.button?.appearsDisabled = newValue }
    }

    public var isVisible: Bool {
        get { statusItem.isVisible }
        set { statusItem.isVisible = newValue }
    }

    public func remove() {
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    public nonisolated func menuNeedsUpdate(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            menu.removeAllItems()
            buildMenu(menu)
        }
    }
}

public extension NSMenuItem {
    /// Menu item whose action runs a closure. The closure is retained by the item.
    @MainActor
    convenience init(title: String, keyEquivalent: String = "", state: NSControl.StateValue = .off,
                     isEnabled: Bool = true, action: @escaping () -> Void) {
        let target = ClosureMenuTarget(action)
        self.init(title: title, action: #selector(ClosureMenuTarget.invoke(_:)), keyEquivalent: keyEquivalent)
        self.target = target
        self.representedObject = target  // keeps the target alive as long as the item
        self.state = state
        self.isEnabled = isEnabled
    }
}

@MainActor
final class ClosureMenuTarget: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func invoke(_ sender: Any?) { action() }
}
