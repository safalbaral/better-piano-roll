import AppKit
import Combine
import Underlay
import OverlayKit
import SwiftUI

/// Problems that stop both features.
enum HostProblem: Equatable {
    case accessibilityMissing
    case hostNotRunning
    case noPianoRoll

    var message: String {
        switch self {
        case .accessibilityMissing: return "Accessibility access needed"
        case .hostNotRunning: return "Logic Pro isn’t running"
        case .noPianoRoll: return "Open a piano roll in Logic"
        }
    }
}

/// App-wide state: launch at login and the shared host status.
@MainActor
final class AppModel: ObservableObject {
    @Published var hostProblem: HostProblem?
    @Published var loginItemStatus: LoginItem.Status = LoginItem.status
    @Published var loginItemError: String?

    func refreshLoginItem() {
        let s = LoginItem.status
        if s != loginItemStatus { loginItemStatus = s }
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            try LoginItem.setEnabled(on)
            loginItemError = nil
        } catch {
            loginItemError = "\(error)"
        }
        refreshLoginItem()
        if loginItemStatus == .requiresApproval { LoginItem.openSystemSettings() }
    }
}

/// Tabs of the settings window.
enum SettingsTab: String, CaseIterable {
    case scaleHighlighter = "scale"
    case underlay = "underlay"
    case general
}

/// Settings window: one tab per feature, plus app-wide options.
struct AppSettingsView: View {
    @ObservedObject var appModel: AppModel
    var scaleHighlighter: AnyView
    var underlay: AnyView
    @State var tab: SettingsTab = .scaleHighlighter

    var body: some View {
        TabView(selection: $tab) {
            scaleHighlighter
                .tabItem { Label("Scale Highlighter", systemImage: "pianokeys") }
                .tag(SettingsTab.scaleHighlighter)
            underlay
                .tabItem { Label("Underlay", systemImage: "square.stack.3d.down.right") }
                .tag(SettingsTab.underlay)
            general
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
        }
        .padding(.top, 8)
        .frame(minWidth: 520, minHeight: 560)
    }

    private var general: some View {
        Form {
            Section {
                if let problem = appModel.hostProblem {
                    Label(problem.message, systemImage: "exclamationmark.triangle")
                } else {
                    Label("Reading Logic’s piano roll", systemImage: "checkmark.circle")
                }
            } header: {
                Text("Status")
            } footer: {
                Text("BetterPianoRoll only reads Logic’s screen through Accessibility. It never changes your project, and nothing leaves this Mac.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Startup") {
                Toggle("Launch at login", isOn: Binding(
                    get: { appModel.loginItemStatus == .enabled || appModel.loginItemStatus == .requiresApproval },
                    set: { appModel.setLaunchAtLogin($0) }))
                    .disabled(appModel.loginItemStatus == .unavailable)
                if appModel.loginItemStatus == .requiresApproval {
                    Text("Allow BetterPianoRoll in System Settings › General › Login Items.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let err = appModel.loginItemError {
                    Text(err).font(.footnote).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// First-launch explanation shown while Accessibility access is missing.
struct PermissionView: View {
    var grant: () -> Void
    var openSettings: () -> Void
    var later: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "pianokeys")
                    .font(.system(size: 34, weight: .regular))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 44)
                VStack(alignment: .leading, spacing: 8) {
                    Text("BetterPianoRoll needs Accessibility access").font(.title3.weight(.semibold))
                    Text("It reads where Logic Pro’s piano roll is on screen, how it’s scrolled and zoomed, which notes it shows and its Scale Quantize setting. That lets it highlight the current scale and draw your other tracks as underlay notes, lined up exactly with the piano roll.")
                        .fixedSize(horizontal: false, vertical: true)
                    Text(learningExplanation)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("It only reads. It never clicks, types or changes anything in Logic or your project.")
                        .fixedSize(horizontal: false, vertical: true)
                    Text("It starts working as soon as access is granted, no relaunch needed.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Button("Open System Settings", action: openSettings)
                Spacer()
                Button("Later", action: later)
                Button("Grant Access…", action: grant).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 500)
    }
}
