import AppKit
import OverlayKit
import ScaleKit
import SwiftUI
import ScaleHighlighterCore

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(spacing: 0) {
            previewHeader
            Form {
                scaleSection
                highlightSection
                generalSection
            }
            .formStyle(.grouped)
        }
        .frame(minWidth: 500, minHeight: 520)
    }

    // MARK: Preview

    private var previewHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            PreviewRepresentable(settings: model.settings, effective: model.previewScale)
                .frame(height: 210)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
                .accessibilityLabel("Live preview of the scale overlay")
            HStack(spacing: 6) {
                Image(systemName: model.previewScale == nil ? "eye.slash" : "music.note")
                    .foregroundStyle(.secondary)
                Text(scaleCaption).font(.callout.weight(.medium))
                Text(originCaption).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                Spacer()
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 4)
    }

    private var scaleCaption: String {
        switch model.resolution ?? ScaleResolver.resolve(settings: model.settings, logic: nil, hasSnapshot: false) {
        case .show(let e): return e.title(model.settings.accidentals)
        case .hidden: return "Overlay hidden"
        }
    }

    private var originCaption: String {
        switch model.resolution ?? ScaleResolver.resolve(settings: model.settings, logic: nil, hasSnapshot: false) {
        case .show(let e): return "· " + e.originDescription
        case .hidden(let issue): return "· " + issue.explanation
        }
    }

    // MARK: Sections

    private var scaleSection: some View {
        Section {
            Picker("Source", selection: $model.settings.source) {
                Text("Follow Logic’s Scale Quantize").tag(ScaleSource.followLogic)
                Text("Manual").tag(ScaleSource.manual)
            }
            if model.settings.source == .followLogic {
                Picker("When Logic’s scale is unavailable", selection: $model.settings.followFallback) {
                    Text("Keep the last scale from Logic").tag(FollowFallback.lastFollowedThenManual)
                    Text("Use my manual key & scale").tag(FollowFallback.manual)
                    Text("Hide the overlay").tag(FollowFallback.hide)
                }
            }
            Picker(model.settings.source == .manual ? "Key" : "Manual key", selection: $model.settings.manualRoot) {
                ForEach(0..<12, id: \.self) { pc in
                    Text(PitchClass.name(pc, preferring: model.settings.accidentals, unicode: true)).tag(pc)
                }
            }
            Picker(model.settings.source == .manual ? "Scale" : "Manual scale", selection: $model.settings.manualScaleID) {
                ForEach(ScaleCatalog.all) { scale in Text(scale.name).tag(scale.id) }
            }
            Picker("Note names", selection: $model.settings.accidentals) {
                Text("Sharps (C♯)").tag(AccidentalPreference.sharps)
                Text("Flats (D♭)").tag(AccidentalPreference.flats)
            }
        } header: {
            Text("Scale")
        } footer: {
            if model.settings.source == .followLogic {
                Text("Uses the key and scale set in Logic’s Scale Quantize (piano roll inspector). Turn Scale Quantize Off in Logic to fall back as chosen above.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var highlightSection: some View {
        Section("Highlight") {
            Picker("Mode", selection: $model.settings.mode) {
                Text("Highlight").tag(HighlightMode.tint)
                Text("Fade").tag(HighlightMode.dim)
                Text("Roots").tag(HighlightMode.rootOnly)
            }
            .pickerStyle(.segmented)

            if model.settings.mode == .tint {
                colorRow("In-scale rows", color: $model.settings.inScaleColor,
                         opacity: $model.settings.inScaleOpacity, range: 0.03...0.6)
            }
            if model.settings.mode == .dim {
                LabeledContent("Fade strength") {
                    Slider(value: $model.settings.dimStrength, in: 0.05...0.85).frame(maxWidth: 220)
                }
            }

            Toggle("Separate root colour", isOn: $model.settings.useRootColor)
            if model.settings.useRootColor || model.settings.mode == .rootOnly {
                if model.settings.useRootColor {
                    colorRow("Root rows", color: $model.settings.rootColor,
                             opacity: $model.settings.rootOpacity, range: 0.03...0.7)
                } else {
                    colorRow("Root rows", color: $model.settings.inScaleColor,
                             opacity: $model.settings.inScaleOpacity, range: 0.03...0.6)
                }
            }

            if model.settings.mode == .tint {
                Toggle("Separate colour for black-key rows", isOn: $model.settings.useBlackKeyColor)
                if model.settings.useBlackKeyColor {
                    colorRow("Black-key rows", color: $model.settings.blackKeyColor,
                             opacity: $model.settings.blackKeyOpacity, range: 0.03...0.6)
                }
            }

            Toggle("Mark in-scale keys on the keyboard", isOn: $model.settings.markKeyboard)
        }
    }

    private var generalSection: some View {
        Section("General") {
            Toggle("Show scale highlight", isOn: $model.settings.overlayEnabled)
            LabeledContent("Toggle shortcut") {
                VStack(alignment: .trailing, spacing: 4) {
                    ShortcutRecorder(combo: Binding(
                        get: { model.shortcutCombo },
                        set: { model.settings.shortcut = SettingsModel.setting(for: $0) }
                    ), validate: { combo in model.applyShortcutCombo?(combo) })
                    .frame(width: 170, height: 24)
                    if let err = model.shortcutError {
                        Text(err).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.trailing)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Restore Default Look") { restoreDefaultLook() }
            }
        }
    }

    private func restoreDefaultLook() {
        let d = HighlighterSettings.defaults
        var s = model.settings
        s.mode = d.mode
        s.inScaleColor = d.inScaleColor; s.inScaleOpacity = d.inScaleOpacity
        s.useRootColor = d.useRootColor; s.rootColor = d.rootColor; s.rootOpacity = d.rootOpacity
        s.useBlackKeyColor = d.useBlackKeyColor; s.blackKeyColor = d.blackKeyColor; s.blackKeyOpacity = d.blackKeyOpacity
        s.dimStrength = d.dimStrength; s.markKeyboard = d.markKeyboard
        model.settings = s
    }

    private func colorRow(_ title: String, color: Binding<RGBAColor>, opacity: Binding<Double>,
                          range: ClosedRange<Double>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 10) {
                Slider(value: opacity, in: range)
                    .frame(maxWidth: 180)
                    .accessibilityLabel("\(title) intensity")
                ColorPicker("", selection: Binding(
                    get: { Color(nsColor: color.wrappedValue.nsColor) },
                    set: { color.wrappedValue = RGBAColor(nsColor: NSColor($0)) }
                ), supportsOpacity: false)
                .labelsHidden()
                .accessibilityLabel("\(title) colour")
            }
        }
    }
}

/// Hosts the AppKit preview view.
struct PreviewRepresentable: NSViewRepresentable {
    var settings: HighlighterSettings
    var effective: EffectiveScale?

    func makeNSView(context: Context) -> PreviewPianoRollView {
        let v = PreviewPianoRollView(frame: .zero)
        v.settings = settings
        v.effective = effective
        return v
    }

    func updateNSView(_ view: PreviewPianoRollView, context: Context) {
        view.settings = settings
        view.effective = effective
    }
}

extension RGBAColor {
    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }

    init(nsColor: NSColor) {
        let c = nsColor.usingColorSpace(.sRGB) ?? nsColor.usingColorSpace(.deviceRGB) ?? .gray
        self.init(red: Double(c.redComponent), green: Double(c.greenComponent), blue: Double(c.blueComponent),
                  alpha: Double(c.alphaComponent))
    }
}
