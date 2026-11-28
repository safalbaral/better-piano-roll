import AppKit

/// Borderless, transparent, non-activating panel used for overlays. Never becomes key or main,
/// never activates the app when clicked, and is not constrained to the visible screen area.
@MainActor
public final class OverlayPanel: NSPanel {
    public init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = true
        level = .normal
        isFloatingPanel = false
        hidesOnDeactivate = false        // NSPanel defaults to true; our app is never active anyway.
        becomesKeyOnlyIfNeeded = true
        worksWhenModal = true
        isMovable = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        canHide = false                  // "Hide Others" in the host must not hide the overlay separately.
        animationBehavior = .none
        tabbingMode = .disallowed
        collectionBehavior = [
            .canJoinAllSpaces,          // present on every Space, including the host's full-screen Space
            .fullScreenAuxiliary,       // allowed to share a Space with a full-screen window
            .stationary,                // unaffected by Mission Control / Exposé
            .ignoresCycle,              // skipped by Cmd-` window cycling
            .fullScreenDisallowsTiling,
        ]
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    /// Overlays must be placed exactly where asked, even partly off-screen or under the menu bar.
    public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
