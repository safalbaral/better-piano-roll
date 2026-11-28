import AppKit
import OverlayKit
import SwiftUI
import UnderlayCore

/// The two-sentence explanation of the learning cache, shared by Settings and the app's welcome window.
public let learningExplanation = "Logic only reveals the notes of the region open in the piano roll. Open a region once and its notes are remembered; its notes then appear behind whatever you edit next, and refresh whenever you open that region again."

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(spacing: 0) {
            previewHeader
            Form {
                underlaySection
                tracksSection
                pointerSection
                shortcutsSection
                learningSection
                generalSection
            }
            .formStyle(.grouped)
        }
        .frame(minWidth: 500, minHeight: 520)
    }

    // MARK: Preview

    private var previewHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            PreviewRepresentable(settings: model.settings)
                .frame(height: 200)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
                .accessibilityLabel("Live preview of the underlay")
            HStack(spacing: 6) {
                Image(systemName: model.status.isProblem ? "exclamationmark.triangle" : "waveform")
                    .foregroundStyle(.secondary)
                Text(model.status.message).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.tail)
                Spacer()
            }
            Text("Preview: green notes are the track you’re editing; the faint ones are Bass, Chords and Arp.")
                .font(.footnote).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 4)
    }

    // MARK: Sections

    private var underlaySection: some View {
        Section("Underlay") {
            Toggle("Show underlay", isOn: $model.settings.underlayEnabled)
            Picker("Style", selection: $model.settings.style) {
                ForEach(UnderlayStyle.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Colour", selection: $model.settings.colorMode) {
                Text("A colour per track").tag(UnderlayColorMode.perTrack)
                Text("One colour for all").tag(UnderlayColorMode.single)
            }
            if model.settings.colorMode == .single {
                LabeledContent("Underlay colour") {
                    ColorPicker("", selection: colorBinding($model.settings.singleColor), supportsOpacity: false)
                        .labelsHidden()
                }
            }
            LabeledContent("Strength") {
                Slider(value: $model.settings.strength, in: UnderlaySettings.strengthRange)
                    .frame(maxWidth: 220)
                    .accessibilityLabel("Underlay strength")
            }
            Toggle("Show stale tracks", isOn: $model.settings.showStaleTracks)
            Text("A track becomes stale when the project’s length changed after it was learned, so its positions may be off. Open one of its regions to refresh it.")
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var tracksSection: some View {
        if let project = model.project {
            Section {
                Picker("Show", selection: Binding(
                    get: { project.choices.mode },
                    set: { mode in model.updateChoices? { $0.mode = mode } })) {
                    Text("All tracks").tag(SelectionMode.allTracks)
                    Text("Picked tracks only").tag(SelectionMode.pickedTracks)
                }
                .pickerStyle(.segmented)
                if project.rows.isEmpty {
                    Text("Nothing learned yet. Open a region in the piano roll and its notes are remembered.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(project.rows) { row in
                    TrackRowView(row: row, mode: project.choices.mode, colorMode: model.settings.colorMode) { body in
                        model.updateChoices?(body)
                    }
                }
                if project.choices.solo != nil {
                    Button("Clear Solo") { model.updateChoices? { $0.solo = nil } }
                }
                HStack {
                    Spacer()
                    Button("Forget Notes for This Project…") { model.forgetProject?() }
                        .disabled(project.rows.isEmpty)
                }
            } header: {
                Text("Tracks · \(project.displayName)")
            } footer: {
                Text("The track you’re editing is never shown in the underlay. Choices are remembered per project.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } else {
            Section("Tracks") {
                Text("Open a project’s piano roll in Logic to manage its tracks here.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var pointerSection: some View {
        Section {
            Toggle("Show the track name when resting the pointer on an underlay note", isOn: $model.settings.hoverTooltips)
            Toggle("Click an underlay note to open its region", isOn: $model.settings.clickUnderlayNoteOpensRegion)
                .disabled(!model.regionOpeningAvailable)
        } header: {
            Text("Pointer")
        } footer: {
            Text(model.regionOpeningAvailable
                 ? "When on, clicks that land on an underlay note open its region instead of reaching Logic. Off by default: clicks always pass through to Logic."
                 : "Opening regions isn’t available with this version of Logic support. Clicks always pass through to Logic.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var shortcutsSection: some View {
        Section("Shortcuts") {
            ForEach(ShortcutAction.allCases, id: \.self) { action in
                LabeledContent(action.title) {
                    VStack(alignment: .trailing, spacing: 4) {
                        ShortcutRecorder(combo: Binding(
                            get: { model.combo(action) },
                            set: { model.setShortcutSetting(SettingsModel.setting(for: $0), for: action) }
                        ), validate: { combo in model.applyShortcutCombo?(action, combo) })
                        .frame(width: 170, height: 24)
                        if let err = model.shortcutErrors[action] {
                            Text(err).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.trailing)
                        }
                    }
                }
            }
        }
    }

    private var learningSection: some View {
        Section("How Underlay Learns") {
            Text(learningExplanation)
                .fixedSize(horizontal: false, vertical: true)
            Text("Underlay only reads Logic’s screen. It never changes your project, and everything it learns stays on this Mac.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var generalSection: some View {
        Section {
            HStack {
                Spacer()
                Button("Restore Default Look") { restoreDefaultLook() }
            }
        }
    }

    private func restoreDefaultLook() {
        let d = UnderlaySettings.defaults
        var s = model.settings
        s.style = d.style
        s.colorMode = d.colorMode
        s.singleColor = d.singleColor
        s.strength = d.strength
        s.showStaleTracks = d.showStaleTracks
        model.settings = s
    }
}

/// One track in the settings list.
struct TrackRowView: View {
    var row: TrackRow
    var mode: SelectionMode
    var colorMode: UnderlayColorMode
    var update: ((inout ProjectChoices) -> Void) -> Void

    var body: some View {
        HStack(spacing: 10) {
            if colorMode == .perTrack {
                ColorPicker("", selection: Binding(
                    get: { Color(nsColor: row.color.nsColor) },
                    set: { c in update { $0.colorOverrides[row.id] = RGBAColor(nsColor: NSColor(c)).withAlpha(1) } }
                ), supportsOpacity: false)
                .labelsHidden()
                .frame(width: 40)
                .accessibilityLabel("\(row.key.name) colour")
            } else {
                RoundedRectangle(cornerRadius: 3).fill(Color(nsColor: row.color.nsColor)).frame(width: 14, height: 10)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(row.key.name).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if row.hasOverride, colorMode == .perTrack {
                Button {
                    update { $0.colorOverrides[row.id] = nil }
                } label: { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(.borderless)
                .help("Use the automatic colour")
            }
            if mode == .pickedTracks {
                Toggle("Picked", isOn: Binding(get: { row.isPicked }, set: { _ in update { $0.togglePicked(row.id) } }))
                    .toggleStyle(.checkbox)
            }
            Toggle("Hidden", isOn: Binding(get: { row.isHidden }, set: { _ in update { $0.toggleHidden(row.id) } }))
                .toggleStyle(.checkbox)
            Button(row.isSolo ? "Unsolo" : "Solo") { update { $0.toggleSolo(row.id) } }
                .controlSize(.small)
        }
        .opacity(row.isStale ? 0.7 : 1)
    }

    private var detail: String {
        var parts = ["\(row.noteCount) note\(row.noteCount == 1 ? "" : "s")"]
        if row.regionCount > 1 { parts.append("\(row.regionCount) regions") }
        if row.isStale { parts.append("stale") }
        if row.isEditing { parts.append("editing now") }
        if row.isSolo { parts.append("solo") }
        return parts.joined(separator: " · ")
    }
}

/// Hosts the AppKit preview view.
struct PreviewRepresentable: NSViewRepresentable {
    var settings: UnderlaySettings

    func makeNSView(context: Context) -> PreviewUnderlayView {
        let v = PreviewUnderlayView(frame: .zero)
        v.settings = settings
        return v
    }

    func updateNSView(_ view: PreviewUnderlayView, context: Context) {
        view.settings = settings
    }
}

private func colorBinding(_ color: Binding<RGBAColor>) -> Binding<Color> {
    Binding(get: { Color(nsColor: color.wrappedValue.nsColor) },
            set: { color.wrappedValue = RGBAColor(nsColor: NSColor($0)).withAlpha(1) })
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
