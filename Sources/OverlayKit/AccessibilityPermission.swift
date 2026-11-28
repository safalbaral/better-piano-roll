import AppKit
import ApplicationServices

/// The Accessibility (AX) trust needed to read Logic's UI.
///
/// Note for ad-hoc-signed builds: TCC remembers the grant by code signature. An ad-hoc signature
/// changes on every rebuild, so the grant appears "on" in System Settings but `isGranted` is false
/// for the new build; remove and re-add the app (or sign with a stable identity).
@MainActor
public enum AccessibilityPermission {
    public static var isGranted: Bool { AXIsProcessTrusted() }

    /// Shows the system "would like to control this computer" prompt if not yet trusted (the
    /// system only shows it once per app/signature; afterwards use `openSystemSettings()`).
    /// Returns the current trust state.
    @discardableResult
    public static func prompt() -> Bool {
        // Literal value of kAXTrustedCheckOptionPrompt (avoids touching a C global var).
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Opens System Settings › Privacy & Security › Accessibility.
    public static func openSystemSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
        ]
        for s in urls {
            if let url = URL(string: s), NSWorkspace.shared.open(url) { return }
        }
    }

    /// Calls `onChange` (main thread) whenever trust flips, including the grant arriving while the
    /// app runs — no relaunch needed. Polls `AXIsProcessTrusted()` (a cheap local check) and also
    /// re-checks promptly on the system's accessibility-change notification. Keep the returned
    /// observer alive; call `cancel()` or drop it to stop.
    public static func observe(interval: TimeInterval = 1.0,
                               onChange: @escaping (Bool) -> Void) -> Observer {
        Observer(interval: interval, onChange: onChange)
    }

    @MainActor
    public final class Observer {
        public private(set) var isGranted: Bool
        private var timer: Timer?
        private var distributedObserver: NSObjectProtocol?
        private let onChange: (Bool) -> Void

        init(interval: TimeInterval, onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
            self.isGranted = AXIsProcessTrusted()
            let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            }
            t.tolerance = interval * 0.25
            RunLoop.main.add(t, forMode: .common)
            timer = t
            // Undocumented but long-standing; posted before TCC finishes updating, so re-check later.
            distributedObserver = DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main
            ) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    MainActor.assumeIsolated { self?.check() }
                }
            }
        }

        private func check() {
            let now = AXIsProcessTrusted()
            guard now != isGranted else { return }
            isGranted = now
            onChange(now)
        }

        public func cancel() {
            timer?.invalidate()
            timer = nil
            if let o = distributedObserver { DistributedNotificationCenter.default().removeObserver(o) }
            distributedObserver = nil
        }

        // Timer and observer hold `self` weakly; invalidating them here is safe from any thread.
        deinit {
            timer?.invalidate()
            if let o = distributedObserver { DistributedNotificationCenter.default().removeObserver(o) }
        }
    }
}
