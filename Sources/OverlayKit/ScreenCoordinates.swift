import AppKit
import CoreGraphics

/// Conversion between the snapshot coordinate space (global screen points, TOP-LEFT origin,
/// y grows downward — the Accessibility / Quartz convention) and AppKit's global space
/// (BOTTOM-LEFT origin, y grows upward).
///
/// Both spaces share the same origin *display*: the primary display (the one whose top-left
/// is (0,0) in Quartz and whose bottom-left is (0,0) in AppKit — the display that had the menu bar
/// when the display configuration was last set). Every other display is positioned relative to it,
/// so a single flip about the primary display's height is correct for all displays, including
/// displays above, below or left of the primary one (negative coordinates).
public enum ScreenCoordinates {
    /// Height of the primary display in points. Uses Quartz (`CGMainDisplayID`), which is always
    /// current, rather than `NSScreen.screens`, which can be stale between a display change and
    /// `NSApplication.didChangeScreenParametersNotification`.
    public static var primaryScreenHeight: CGFloat {
        let h = CGDisplayBounds(CGMainDisplayID()).height
        if h > 0 { return h }
        return NSScreen.screens.first?.frame.height ?? 0
    }

    /// Top-left-origin global rect -> AppKit global rect. Pure; the one function everything uses.
    public static func appKitRect(fromTopLeft rect: CGRect, primaryScreenHeight h: CGFloat) -> CGRect {
        let r = rect.standardized
        return CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
    }

    /// AppKit global rect -> top-left-origin global rect. The conversion is its own inverse.
    public static func topLeftRect(fromAppKit rect: CGRect, primaryScreenHeight h: CGFloat) -> CGRect {
        appKitRect(fromTopLeft: rect, primaryScreenHeight: h)
    }

    public static func appKitPoint(fromTopLeft p: CGPoint, primaryScreenHeight h: CGFloat) -> CGPoint {
        CGPoint(x: p.x, y: h - p.y)
    }

    public static func topLeftPoint(fromAppKit p: CGPoint, primaryScreenHeight h: CGFloat) -> CGPoint {
        CGPoint(x: p.x, y: h - p.y)
    }

    // Convenience overloads using the live primary display height.
    public static func appKitRect(fromTopLeft rect: CGRect) -> CGRect {
        appKitRect(fromTopLeft: rect, primaryScreenHeight: primaryScreenHeight)
    }

    public static func topLeftRect(fromAppKit rect: CGRect) -> CGRect {
        topLeftRect(fromAppKit: rect, primaryScreenHeight: primaryScreenHeight)
    }

    /// Current pointer location in top-left global coordinates.
    public static var mouseLocationTopLeft: CGPoint {
        topLeftPoint(fromAppKit: NSEvent.mouseLocation, primaryScreenHeight: primaryScreenHeight)
    }
}
