import CoreGraphics
import Foundation
import PianoRollModel

/// Text descriptions of provider state, for `--diagnose` and the menu's status line.
public enum Diagnostics {
    /// One-line, user-facing status; nil when everything is fine.
    public static func statusProblem(status: ProviderStatus, accessibilityGranted: Bool,
                                     snapshot: PianoRollSnapshot?) -> String? {
        if !accessibilityGranted { return "Accessibility access needed" }
        switch status {
        case .accessibilityPermissionMissing: return "Accessibility access needed"
        case .hostNotRunning: return "Logic Pro isn’t running"
        case .pianoRollNotFound: return "Open a piano roll in Logic"
        case .tracking:
            if snapshot == nil { return "Open a piano roll in Logic" }
            return nil
        }
    }

    public static func describe(status: ProviderStatus) -> String {
        switch status {
        case .accessibilityPermissionMissing: return "accessibilityPermissionMissing"
        case .hostNotRunning: return "hostNotRunning"
        case .pianoRollNotFound: return "pianoRollNotFound"
        case .tracking: return "tracking"
        }
    }

    static func r(_ rect: CGRect) -> String {
        String(format: "(x %.1f, y %.1f, w %.1f, h %.1f)", rect.minX, rect.minY, rect.width, rect.height)
    }

    /// Multi-line dump of a status + snapshot (+ resolution), for stderr.
    public static func report(status: ProviderStatus, snapshot: PianoRollSnapshot?, resolution: ScaleResolution?,
                              overlayShown: Bool, planRects: Int) -> String {
        var lines = ["[ScaleHighlighter] status=\(describe(status: status)) overlayShown=\(overlayShown) planRects=\(planRects)"]
        guard let s = snapshot else {
            lines.append("  snapshot: nil")
            if let res = resolution { lines.append("  scale: \(describe(res))") }
            return lines.joined(separator: "\n")
        }
        let g = s.geometry
        lines.append("  host=\(s.host.rawValue) drawable=\(s.isDrawable) windowID=\(s.windowID.map(String.init) ?? "nil") project=\(s.projectIdentifier ?? "nil")")
        lines.append("  grid=\(r(g.gridFrame)) keyboard=\(g.keyboardFrame.map(r) ?? "nil") overlay=\(r(g.overlayFrame))")
        lines.append(String(format: "  rowHeight=%.2f refPitch=%d refTop=%.2f visible=%@", g.pitch.rowHeight,
                            g.pitch.referencePitch, g.pitch.referenceRowTopY,
                            g.visiblePitches.map { "\($0.lowerBound)...\($0.upperBound)" } ?? "nil"))
        if let t = g.time {
            lines.append(String(format: "  pointsPerBeat=%.2f refBeat=%.3f refX=%.1f", t.pointsPerBeat, t.referenceBeat, t.referenceBeatX))
        }
        lines.append("  notes=\(s.notes.count)")
        if let sc = s.scale {
            lines.append("  logicScale: on=\(sc.isOn) root=\(sc.rootPitchClass.map(String.init) ?? "nil") name=\(sc.displayedScaleName ?? "nil")")
        } else {
            lines.append("  logicScale: nil")
        }
        if let res = resolution { lines.append("  scale: \(describe(res))") }
        return lines.joined(separator: "\n")
    }

    public static func describe(_ res: ScaleResolution) -> String {
        switch res {
        case .show(let e): return "\(e.title()) — \(e.originDescription)"
        case .hidden(let i): return "hidden (\(i.explanation))"
        }
    }
}
