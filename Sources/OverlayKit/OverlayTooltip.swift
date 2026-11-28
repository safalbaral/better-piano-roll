import AppKit

/// A tooltip that works while the app is inactive (AppKit's `toolTip` only shows for the active
/// app's windows, and the overlay app is never active). Positions are global, TOP-LEFT origin.
@MainActor
public final class OverlayTooltip {
    private let panel = OverlayPanel()
    private let label = NSTextField(labelWithString: "")
    private let background = NSVisualEffectView()
    private let padding = NSEdgeInsets(top: 4, left: 7, bottom: 4, right: 7)

    public init() {
        panel.level = .popUpMenu   // must sit above the overlay and the host's floating windows
        background.material = .toolTip
        background.state = .active
        background.blendingMode = .behindWindow
        background.wantsLayer = true
        background.layer?.cornerRadius = 5
        background.layer?.masksToBounds = true
        label.font = .toolTipsFont(ofSize: 0)
        label.textColor = .labelColor
        label.maximumNumberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        background.addSubview(label)
        panel.contentView = background
    }

    public var isVisible: Bool { panel.isVisible }

    /// Shows `text` just below-right of `point` (e.g. the pointer), kept on the pointer's screen.
    public func show(_ text: String, near point: CGPoint) {
        label.stringValue = text
        label.preferredMaxLayoutWidth = 360
        let textSize = label.fittingSize
        let size = CGSize(width: ceil(textSize.width) + padding.left + padding.right,
                          height: ceil(textSize.height) + padding.top + padding.bottom)
        var topLeft = CGRect(x: point.x + 12, y: point.y + 18, width: size.width, height: size.height)
        let h = ScreenCoordinates.primaryScreenHeight
        let anchor = ScreenCoordinates.appKitPoint(fromTopLeft: point, primaryScreenHeight: h)
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(anchor, $0.frame, false) }) {
            let visible = ScreenCoordinates.topLeftRect(fromAppKit: screen.visibleFrame, primaryScreenHeight: h)
            if topLeft.maxX > visible.maxX { topLeft.origin.x = visible.maxX - size.width }
            if topLeft.maxY > visible.maxY { topLeft.origin.y = point.y - size.height - 6 }
            topLeft.origin.x = max(topLeft.origin.x, visible.minX)
        }
        panel.setFrame(ScreenCoordinates.appKitRect(fromTopLeft: topLeft, primaryScreenHeight: h), display: false)
        label.frame = CGRect(x: padding.left, y: padding.bottom, width: ceil(textSize.width), height: ceil(textSize.height))
        panel.orderFrontRegardless()
    }

    public func hide() {
        panel.orderOut(nil)
    }
}
