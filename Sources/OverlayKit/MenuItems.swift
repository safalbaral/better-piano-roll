import AppKit

/// Small builders for the menu-bar menu, shared by the features and the app shell.
@MainActor
public enum MenuItems {
    /// A disabled, single-line item.
    public static func info(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    /// A section title, like the ones macOS draws above groups of items.
    public static func sectionTitle(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        item.isEnabled = false
        return item
    }

    /// A disabled two-line item: bold title, small secondary detail.
    public static func header(_ title: String, detail: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let text = NSMutableAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
        ])
        text.append(NSAttributedString(string: "\n" + detail, attributes: [
            .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        item.attributedTitle = text
        item.isEnabled = false
        return item
    }

    /// A submenu item holding `items`.
    public static func submenu(_ title: String, items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu(title: title)
        sub.autoenablesItems = false
        items.forEach(sub.addItem)
        item.submenu = sub
        return item
    }

    /// Title with a right-aligned secondary column (a shortcut or a detail).
    public static func titleWithDetail(_ title: String, detail: String, smallDetail: Bool = false,
                                       dim: Bool = false) -> NSAttributedString {
        let para = NSMutableParagraphStyle()
        para.tabStops = [NSTextTab(textAlignment: .right, location: 250)]
        let text = NSMutableAttributedString(string: title, attributes: [
            .font: NSFont.menuFont(ofSize: 0), .paragraphStyle: para,
            .foregroundColor: dim ? NSColor.secondaryLabelColor : NSColor.labelColor,
        ])
        text.append(NSAttributedString(string: "\t" + detail, attributes: [
            .font: NSFont.menuFont(ofSize: smallDetail ? NSFont.smallSystemFontSize : 0),
            .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: para,
        ]))
        return text
    }

    /// Title with its global shortcut shown right-aligned. Display only: a real key equivalent
    /// would double-fire with the global hot key while the menu is open.
    public static func titleWithShortcut(_ title: String, shortcut: String) -> NSAttributedString {
        titleWithDetail(title, detail: shortcut)
    }
}
