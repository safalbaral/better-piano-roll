import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Click to record a new global shortcut. While recording: press a combo with ⌃/⌥/⌘ (or a
/// function key) to accept, Esc to cancel, ⌫ / ⌦ (no modifiers) to clear. All registered hot keys
/// are suspended while recording so the currently bound combo can be re-typed.
///
/// The window hosting it must be key (an LSUIElement app should `NSApp.activate` when opening its
/// settings window).
@MainActor
public final class ShortcutRecorderView: NSView {
    /// Current value shown. Setting it does not call `onChange`.
    public var combo: KeyCombo? { didSet { needsDisplay = true; invalidateIntrinsicContentSize() } }
    /// Called when the user records or clears a combo. Return a validation error message to reject
    /// it (e.g. after `HotKeyCenter.rebind` threw); return nil to accept.
    public var onChange: ((KeyCombo?) -> String?)?
    public var placeholder = "Record Shortcut"

    public private(set) var isRecording = false
    private var liveModifiers: KeyCombo.Modifiers = []
    private var errorMessage: String?
    private var errorClearWork: DispatchWorkItem?

    public init(combo: KeyCombo? = nil) {
        self.combo = combo
        super.init(frame: NSRect(x: 0, y: 0, width: 160, height: 24))
        setAccessibilityRole(.button)
        setAccessibilityLabel("Keyboard shortcut")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override var intrinsicContentSize: NSSize { NSSize(width: 160, height: 24) }
    public override var acceptsFirstResponder: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override var focusRingMaskBounds: NSRect { bounds }
    public override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6).fill()
    }

    private var displayText: String {
        if let errorMessage { return errorMessage }
        if isRecording {
            return liveModifiers.isEmpty ? "Type Shortcut…" : liveModifiers.displayString
        }
        return combo?.displayString ?? placeholder
    }

    public override func accessibilityValue() -> Any? { combo?.displayString ?? "None" }

    public override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        (isRecording ? NSColor.controlAccentColor.withAlphaComponent(0.15) : NSColor.controlBackgroundColor).setFill()
        path.fill()
        (isRecording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        path.lineWidth = 1
        path.stroke()

        let color: NSColor = errorMessage != nil ? .systemRed
            : (combo == nil && !isRecording) ? .placeholderTextColor : .labelColor
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize + 1),
            .foregroundColor: color, .paragraphStyle: para,
        ]
        let text = displayText as NSString
        let size = text.size(withAttributes: attrs)
        text.draw(in: NSRect(x: 4, y: (bounds.height - size.height) / 2, width: bounds.width - 8, height: size.height),
                  withAttributes: attrs)
    }

    // MARK: Recording

    public override func mouseDown(with event: NSEvent) {
        if isRecording { stopRecording() } else { startRecording() }
    }

    public override func accessibilityPerformPress() -> Bool {
        startRecording()
        return true
    }

    public func startRecording() {
        guard !isRecording else { return }
        window?.makeFirstResponder(self)
        guard window?.firstResponder === self else { return }
        isRecording = true
        errorMessage = nil
        liveModifiers = []
        HotKeyCenter.shared.suspend()
        needsDisplay = true
    }

    public func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        liveModifiers = []
        HotKeyCenter.shared.resume()
        needsDisplay = true
    }

    public override func resignFirstResponder() -> Bool {
        stopRecording()
        return super.resignFirstResponder()
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { stopRecording() }
        super.viewWillMove(toWindow: newWindow)
    }

    public override func flagsChanged(with event: NSEvent) {
        guard isRecording else { return super.flagsChanged(with: event) }
        liveModifiers = KeyCombo.Modifiers(event.modifierFlags)
        needsDisplay = true
    }

    // ⌘-combos arrive here before keyDown.
    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isRecording, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        handleKey(event)
        return true
    }

    public override func keyDown(with event: NSEvent) {
        guard isRecording else {
            // Space / Return start recording, like a button.
            if event.keyCode == UInt16(kVK_Space) || event.keyCode == UInt16(kVK_Return) {
                startRecording()
            } else {
                super.keyDown(with: event)
            }
            return
        }
        handleKey(event)
    }

    private func handleKey(_ event: NSEvent) {
        let candidate = KeyCombo(event: event)
        if candidate.modifiers.isEmpty {
            switch Int(event.keyCode) {
            case kVK_Escape:
                stopRecording()
                return
            case kVK_Delete, kVK_ForwardDelete:
                stopRecording()
                commit(nil)
                return
            default: break
            }
        }
        guard candidate.isValidGlobalShortcut else {
            NSSound.beep()
            return
        }
        stopRecording()  // resumes hot keys first, so the client can rebind against the live state
        commit(candidate)
    }

    private func commit(_ newCombo: KeyCombo?) {
        if let message = onChange?(newCombo) {
            showError(message)
        } else {
            combo = newCombo
        }
    }

    private func showError(_ message: String) {
        errorMessage = message
        toolTip = message
        needsDisplay = true
        errorClearWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.errorMessage = nil
                self?.toolTip = nil
                self?.needsDisplay = true
            }
        }
        errorClearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }
}

/// SwiftUI wrapper around `ShortcutRecorderView`.
public struct ShortcutRecorder: NSViewRepresentable {
    @Binding public var combo: KeyCombo?
    /// Return an error message to reject the new combo (it is then not written to the binding).
    public var validate: (KeyCombo?) -> String?

    public init(combo: Binding<KeyCombo?>, validate: @escaping (KeyCombo?) -> String? = { _ in nil }) {
        self._combo = combo
        self.validate = validate
    }

    public func makeNSView(context: Context) -> ShortcutRecorderView {
        let view = ShortcutRecorderView(combo: combo)
        view.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        return view
    }

    public func updateNSView(_ view: ShortcutRecorderView, context: Context) {
        if view.combo != combo { view.combo = combo }
        let binding = $combo
        let validate = self.validate
        view.onChange = { newCombo in
            if let error = validate(newCombo) { return error }
            binding.wrappedValue = newCombo
            return nil
        }
    }
}
