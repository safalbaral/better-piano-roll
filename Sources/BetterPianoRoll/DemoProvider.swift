import AppKit
import OverlayKit
import PianoRollModel
import Underlay
import UnderlayCore

/// `--demo`: a fake `PianoRollProvider` that shows a pretend piano roll window on the main screen
/// with "Lead" open in the editor, so both features can be exercised without Logic or
/// Accessibility. Unless static it animates scroll and zoom, every 12 s opens another track's
/// region (Lead → Bass → Lead → Arp …) so learning can be watched, and every 6 s changes Logic's
/// pretend Scale Quantize (including Off and an unknown scale, to exercise the fallbacks).
/// Main-thread only (like every provider); `@unchecked Sendable` only so its timer closure can hold it weakly.
final class DemoProvider: PianoRollProvider, TrackListing, @unchecked Sendable {
    private(set) var status: ProviderStatus = .hostNotRunning
    private(set) var snapshot: PianoRollSnapshot?
    var onChange: (() -> Void)?

    private let animated: Bool
    private var window: NSWindow?
    private var backdrop: DemoBackdropView?
    private var timer: Timer?
    private var startTime: TimeInterval = 0
    /// Set by a click on an underlay note (demo region opener); overrides the automatic cycle.
    private var manualEditing: String?
    private var observers: [NSObjectProtocol] = []
    private var isRunning = false

    static let editingCycle = ["Lead", "Bass", "Lead", "Arp", "Lead", "Chords"]
    static let staticScale = LogicScaleSetting(isOn: true, rootPitchClass: 9, displayedScaleName: "Minor")
    static let scaleCycle: [LogicScaleSetting] = [
        staticScale,
        LogicScaleSetting(isOn: true, rootPitchClass: 2, displayedScaleName: "Dorian"),
        LogicScaleSetting(isOn: false, rootPitchClass: nil, displayedScaleName: nil),
        LogicScaleSetting(isOn: true, rootPitchClass: 4, displayedScaleName: "Mystery Scale"),
    ]

    init(animated: Bool) { self.animated = animated }

    func start() {
        MainActor.assumeIsolated { startOnMain() }
    }

    func stop() {
        MainActor.assumeIsolated {
            isRunning = false
            timer?.invalidate()
            timer = nil
            window?.orderOut(nil)
            status = .hostNotRunning
            snapshot = nil
            onChange?()
        }
    }

    func listTracks() -> [EditingContext] {
        PreviewScene.tracks.map { EditingContext(trackName: $0.key.name, trackNumber: $0.key.number) }
            + [EditingContext(trackName: "Drums", trackNumber: 5)]
    }

    /// Demo stand-in for the host's region selection.
    @MainActor
    func open(track name: String) {
        manualEditing = name
        tick()
    }

    @MainActor
    private func startOnMain() {
        guard !isRunning else { return }
        isRunning = true
        if window == nil {
            let screen = NSScreen.main ?? NSScreen.screens[0]
            let frame = screen.visibleFrame.insetBy(dx: max(60, screen.visibleFrame.width * 0.12),
                                                    dy: max(60, screen.visibleFrame.height * 0.14))
            let w = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.backgroundColor = .black
            w.hasShadow = true
            w.title = "BetterPianoRoll Demo Piano Roll"
            let view = DemoBackdropView(frame: NSRect(origin: .zero, size: frame.size))
            view.autoresizingMask = [.width, .height]
            w.contentView = view
            window = w
            backdrop = view
            // The static demo has no timer: follow window moves/resizes and display changes.
            let center = NotificationCenter.default
            for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
                observers.append(center.addObserver(forName: name, object: w, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.tick() }
                })
            }
            observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            })
        }
        window?.orderFrontRegardless()
        startTime = ProcessInfo.processInfo.systemUptime
        tick()
        if animated {
            let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    @MainActor
    private func tick() {
        guard isRunning, let window else { return }
        let t = animated ? ProcessInfo.processInfo.systemUptime - startTime : 0
        let editing = manualEditing ?? (animated ? Self.editingCycle[Int(t / 12) % Self.editingCycle.count] : "Lead")
        let frame = ScreenCoordinates.topLeftRect(fromAppKit: window.frame)
        // Scroll/zoom move in bursts with pauses, so captures (which wait for the view to settle) happen.
        let phase = animated ? Self.burst(t) : 0
        var snap = PreviewScene.snapshot(
            frame: frame, keyboardWidth: 56,
            rowHeight: CGFloat(16 + 4 * sin(phase * 0.9)),
            centerPitch: 61 + 8 * sin(phase * 0.6),
            pointsPerBeat: CGFloat(56 + 16 * sin(phase * 0.7)),
            firstBeat: -0.5 + 10 * (0.5 - 0.5 * cos(phase * 0.35)),
            editing: editing, windowID: UInt32(window.windowNumber))
        snap.scale = animated ? Self.scaleCycle[Int(t / 6) % Self.scaleCycle.count] : Self.staticScale
        guard snap != snapshot || status != .tracking else { return }
        snapshot = snap
        status = .tracking
        backdrop?.snapshot = snap
        onChange?()
    }

    /// Animation time that advances for 2 s, then holds for 2 s.
    static func burst(_ t: Double) -> Double {
        let cycle = 4.0, moving = 2.0
        let n = (t / cycle).rounded(.down)
        return n * moving + min(moving, t - n * cycle)
    }
}

/// In the demo, clicking an underlay note "opens" that track's region in the pretend piano roll.
@MainActor
final class DemoRegionOpener: RegionOpening {
    weak var provider: DemoProvider?
    init(provider: DemoProvider) { self.provider = provider }
    var isAvailable: Bool { provider != nil }
    func openRegion(track: TrackKey, regionName: String?, atUnitX unitX: Double) -> Bool {
        guard let provider else { return false }
        provider.open(track: track.name)
        return true
    }
}

/// Draws the pretend piano roll (same backdrop as the settings preview).
@MainActor
final class DemoBackdropView: NSView {
    var snapshot: PianoRollSnapshot? { didSet { if snapshot != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let snapshot, let window else { return }
        let origin = ScreenCoordinates.topLeftRect(fromAppKit: window.frame).origin
        PreviewScene.drawBackdrop(snapshot, origin: origin, in: ctx)
    }
}
