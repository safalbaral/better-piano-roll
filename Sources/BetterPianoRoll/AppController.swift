import AppKit
import Underlay
import LogicBridge
import OverlayKit
import PianoRollModel
import ScaleHighlighter
import SwiftUI

struct LaunchOptions {
    var demo = false
    var demoAnimated = true
    var diagnose = false
    var showSettings = false
    /// `--settings-tab scale|underlay|general`: opens the settings window on that tab at launch.
    var settingsTab: SettingsTab?
    /// `--style filled|framed|outline` (or `--style=…`): sets the underlay style at launch.
    var underlayStyle: String?
    /// `--open-track N`: testing aid; 5 s after launch, opens track N's region once (as a click
    /// on an underlay note would) and logs the result.
    var openTrack: Int?

    init(arguments: [String]) {
        demo = arguments.contains("--demo") || arguments.contains("--demo-static")
        demoAnimated = !arguments.contains("--demo-static")
        diagnose = arguments.contains("--diagnose")
        showSettings = arguments.contains("--show-settings")
        for (i, a) in arguments.enumerated() {
            if a.hasPrefix("--style=") {
                underlayStyle = String(a.dropFirst("--style=".count))
            } else if a == "--style", i + 1 < arguments.count {
                underlayStyle = arguments[i + 1]
            } else if a == "--settings-tab", i + 1 < arguments.count {
                settingsTab = SettingsTab(rawValue: arguments[i + 1])
                showSettings = true
            } else if a == "--open-track", i + 1 < arguments.count {
                openTrack = Int(arguments[i + 1])
            }
        }
    }
}

/// The app shell. Owns what both features share: the piano roll provider, the Accessibility
/// permission flow, the menu-bar item, the settings window and launch-at-login. Each feature
/// owns its own settings, overlay window, menu section, settings tab and shortcuts.
@MainActor
final class AppController: NSObject, NSApplicationDelegate {
    static let appName = "BetterPianoRoll"

    let options: LaunchOptions
    let appModel = AppModel()
    private var provider: PianoRollProvider!
    private var scaleHighlighter: ScaleHighlighterFeature!
    private var underlay: UnderlayFeature!
    private var statusItem: StatusItemController!
    private var permissionObserver: AccessibilityPermission.Observer?
    private var settingsWindow: NSWindow?
    private var permissionWindow: NSWindow?
    private var diagnoseTimer: Timer?
    private var accessibilityGranted = false

    init(options: LaunchOptions) {
        self.options = options
        super.init()
    }

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The demo keeps its own settings domain and note storage so it never touches the real ones.
        let defaults = options.demo
            ? (UserDefaults(suiteName: "local.betterpianoroll.demo") ?? .standard) : UserDefaults.standard
        let storageFolder = options.demo ? "\(Self.appName) Demo" : Self.appName

        let regionOpener: RegionOpening
        if options.demo {
            let demo = DemoProvider(animated: options.demoAnimated)
            provider = demo
            regionOpener = DemoRegionOpener(provider: demo)
        } else {
            let live = LogicPianoRollProvider()
            provider = live
            regionOpener = LogicRegionOpener(provider: live)
            if let n = options.openTrack { scheduleOpenTrack(n, provider: live) }
        }

        scaleHighlighter = ScaleHighlighterFeature(defaults: defaults)
        underlay = UnderlayFeature(provider: provider, regionOpener: regionOpener, defaults: defaults,
                                       storageFolder: storageFolder, style: options.underlayStyle,
                                       logCaptures: options.diagnose)
        if options.demo { underlay.seedDemoProject() }
        scaleHighlighter.onStateChange = { [weak self] in self?.updateStatusIcon() }
        underlay.onStateChange = { [weak self] in self?.updateStatusIcon() }

        statusItem = StatusItemController(symbolName: "pianokeys", accessibilityDescription: Self.appName,
                                          fallbackTitle: "♪") { [weak self] menu in self?.buildMenu(menu) }

        provider.onChange = { [weak self] in self?.refresh() }
        accessibilityGranted = options.demo || AccessibilityPermission.isGranted
        // Underlay keeps learning while the underlay is hidden, so the provider always runs. The live
        // provider is itself idle (no timers) while Logic isn't running.
        provider.start()
        if !accessibilityGranted {
            startPermissionObserver()
            showPermissionWindow()
        }
        refresh()

        if options.diagnose { startDiagnostics() }
        if options.showSettings { showSettings() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        diagnoseTimer?.invalidate()
        permissionObserver?.cancel()
        provider.stop()
        scaleHighlighter.stop()
        underlay.stop()
        HotKeyCenter.shared.unregisterAll()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    // MARK: Refresh

    private func refresh() {
        let status = provider.status
        let snapshot = provider.snapshot
        scaleHighlighter.refresh(snapshot: snapshot, status: status, accessibilityGranted: accessibilityGranted)
        underlay.refresh(accessibilityGranted: accessibilityGranted)
        appModel.hostProblem = hostProblem(status: status, snapshot: snapshot)
        updateStatusIcon()
    }

    /// Problems that stop both features, shown once at the top of the menu.
    private func hostProblem(status: ProviderStatus, snapshot: PianoRollSnapshot?) -> HostProblem? {
        if !accessibilityGranted { return .accessibilityMissing }
        switch status {
        case .accessibilityPermissionMissing: return .accessibilityMissing
        case .hostNotRunning: return .hostNotRunning
        case .pianoRollNotFound: return .noPianoRoll
        case .tracking: return snapshot == nil ? .noPianoRoll : nil
        }
    }

    private func updateStatusIcon() {
        guard let statusItem else { return }
        let idle = !(scaleHighlighter.isShown || underlay.isShown)
        if statusItem.isDimmed != idle { statusItem.isDimmed = idle }
    }

    // MARK: Menu

    private func buildMenu(_ menu: NSMenu) {
        if let problem = appModel.hostProblem {
            if problem == .accessibilityMissing {
                menu.addItem(NSMenuItem(title: "⚠︎ \(problem.message) — Grant…") { [weak self] in
                    self?.requestAccessibility()
                    self?.showPermissionWindow()
                })
            } else {
                menu.addItem(MenuItems.info(problem.message))
            }
            menu.addItem(.separator())
        }

        scaleHighlighter.addMenuItems(to: menu)
        menu.addItem(.separator())
        underlay.addMenuItems(to: menu)
        menu.addItem(.separator())

        menu.addItem(NSMenuItem(title: "Settings…", keyEquivalent: ",") { [weak self] in self?.showSettings() })
        appModel.refreshLoginItem()
        let login = NSMenuItem(title: "Launch at Login",
                               state: appModel.loginItemStatus == .enabled ? .on
                                   : appModel.loginItemStatus == .requiresApproval ? .mixed : .off,
                               isEnabled: appModel.loginItemStatus != .unavailable) { [weak self] in
            guard let self else { return }
            self.appModel.setLaunchAtLogin(self.appModel.loginItemStatus == .disabled)
        }
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit \(Self.appName)", keyEquivalent: "q") { NSApp.terminate(nil) })
    }

    // MARK: Accessibility

    private func startPermissionObserver() {
        permissionObserver = AccessibilityPermission.observe { [weak self] granted in
            self?.accessibilityChanged(granted)
        }
    }

    private func accessibilityChanged(_ granted: Bool) {
        accessibilityGranted = granted
        guard granted else { return }
        permissionObserver?.cancel()
        permissionObserver = nil
        permissionWindow?.close()
        // Kick the provider so it re-checks trust and starts tracking immediately.
        provider.stop()
        provider.start()
        refresh()
    }

    func requestAccessibility() {
        if !AccessibilityPermission.prompt() {
            // The system prompt only appears once per signature; make sure the user lands somewhere.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                MainActor.assumeIsolated {
                    if !AccessibilityPermission.isGranted { AccessibilityPermission.openSystemSettings() }
                }
            }
        }
        if permissionObserver == nil, !AccessibilityPermission.isGranted { startPermissionObserver() }
    }

    func showPermissionWindow() {
        if permissionWindow == nil {
            let view = PermissionView(
                grant: { [weak self] in self?.requestAccessibility() },
                openSettings: { AccessibilityPermission.openSystemSettings() },
                later: { [weak self] in self?.permissionWindow?.close() })
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "Welcome to \(Self.appName)"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            permissionWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        permissionWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: Settings window

    func showSettings() {
        if settingsWindow == nil {
            let view = AppSettingsView(appModel: appModel,
                                       scaleHighlighter: scaleHighlighter.makeSettingsView(),
                                       underlay: underlay.makeSettingsView(),
                                       tab: options.settingsTab ?? .scaleHighlighter)
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "\(Self.appName) Settings"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 560, height: 800))
            w.contentMinSize = NSSize(width: 520, height: 560)
            w.center()
            w.setFrameAutosaveName("BetterPianoRollSettings")
            settingsWindow = w
        }
        appModel.refreshLoginItem()
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: Testing aids

    private func scheduleOpenTrack(_ n: Int, provider live: LogicPianoRollProvider) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            HostActions.isEnabled = true
            let ok = live.selectRegion(trackNumber: n, regionName: nil, nearUnitX: nil)
            HostActions.isEnabled = false
            FileHandle.standardError.write(Data("[Underlay] open-track \(n): \(ok) — \(HostActions.lastReport)\n".utf8))
        }
    }

    private func startDiagnostics() {
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.printDiagnostics() }
        }
        RunLoop.main.add(t, forMode: .common)
        diagnoseTimer = t
        printDiagnostics()
        // The menu-bar menu as it would open now, once the first snapshot has arrived.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            MainActor.assumeIsolated { self.printMenu() }
        }
    }

    private func printMenu() {
        let menu = NSMenu()
        buildMenu(menu)
        func dump(_ menu: NSMenu, depth: Int) -> [String] {
            menu.items.flatMap { item -> [String] in
                let indent = String(repeating: "  ", count: depth)
                let state = item.state == .on ? "✓ " : item.state == .mixed ? "– " : ""
                let title = item.isSeparatorItem ? "———"
                    : (item.attributedTitle?.string ?? item.title).replacingOccurrences(of: "\n", with: " / ")
                let line = indent + state + title + (item.isAlternate ? "  [⌥]" : "") + (item.isEnabled ? "" : "  (disabled)")
                return [line] + (item.submenu.map { dump($0, depth: depth + 1) } ?? [])
            }
        }
        let text = (["[Menu]"] + dump(menu, depth: 1)).joined(separator: "\n")
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }

    private func printDiagnostics() {
        let text = scaleHighlighter.diagnosticsReport(status: provider.status, snapshot: provider.snapshot)
            + "\n" + underlay.diagnosticsReport()
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }
}
