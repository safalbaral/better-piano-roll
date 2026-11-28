import CoreGraphics
import Foundation
import PianoRollModel

/// What the menu's status line says.
public enum UnderlayStatus: Equatable, Sendable {
    case accessibilityMissing
    case hostNotRunning
    case pianoRollNotOpen
    /// No `contentFrame`: positions can't be expressed, so learning and drawing are paused.
    case positionUnknown
    case projectUnknown
    /// The host did not say which track is open: not learning (the learned underlay is still drawn).
    case trackUnknown(cachedTracks: Int)
    case learning(cachedTracks: Int, editing: String)

    public var message: String {
        switch self {
        case .accessibilityMissing: return "Accessibility access needed"
        case .hostNotRunning: return "Logic Pro isn’t running"
        case .pianoRollNotOpen: return "Open a piano roll in Logic"
        case .positionUnknown: return "Can’t read the piano roll’s position — underlay paused"
        case .projectUnknown: return "Can’t tell which project is open"
        case .trackUnknown: return "Can’t tell which track is open — not learning"
        case .learning(let n, let editing):
            return "Learning: \(n) track\(n == 1 ? "" : "s") cached · editing “\(editing)”"
        }
    }

    public var isProblem: Bool {
        if case .learning = self { return false }
        return true
    }
}

public enum Diagnostics {
    public static func status(provider: ProviderStatus, accessibilityGranted: Bool, snapshot: PianoRollSnapshot?,
                              cachedTracks: (String) -> Int) -> UnderlayStatus {
        if !accessibilityGranted { return .accessibilityMissing }
        switch provider {
        case .accessibilityPermissionMissing: return .accessibilityMissing
        case .hostNotRunning: return .hostNotRunning
        case .pianoRollNotFound: return .pianoRollNotOpen
        case .tracking: break
        }
        guard let snapshot else { return .pianoRollNotOpen }
        guard snapshot.geometry.contentFrame != nil else { return .positionUnknown }
        guard let project = snapshot.projectIdentifier, !project.isEmpty else { return .projectUnknown }
        let n = cachedTracks(project)
        guard let key = TrackKey(editing: snapshot.editing) else { return .trackUnknown(cachedTracks: n) }
        return .learning(cachedTracks: n, editing: key.name)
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

    public static func describe(_ w: ObservationWindow?) -> String {
        guard let w else { return "none (add-only)" }
        return String(format: "unit %.4f…%.4f pitch %d…%d", w.unitRange.lowerBound, w.unitRange.upperBound,
                      w.pitches.lowerBound, w.pitches.upperBound)
    }

    public static func describe(_ e: CaptureEvent) -> String {
        "capture “\(e.track.name)” region=\(e.regionBucketID.isEmpty ? "-" : e.regionBucketID) window=\(describe(e.window)) "
            + "observed=\(e.observed) removed=\(e.removed) inserted=\(e.inserted) trackTotal=\(e.trackTotal)"
            + (e.droppedStaleNotes ? " (stale notes dropped)" : "")
    }

    /// Multi-line dump for `--diagnose`.
    public static func report(provider: ProviderStatus, status: UnderlayStatus, snapshot: PianoRollSnapshot?,
                              cache: ProjectCache?, captures: [String], skips: [String],
                              underlayDrawn: Int, overlayShown: Bool) -> String {
        var lines = ["[Underlay] provider=\(describe(status: provider)) status=\(status.message) overlayShown=\(overlayShown) underlayDrawn=\(underlayDrawn)"]
        if let s = snapshot {
            let g = s.geometry
            lines.append("  host=\(s.host.rawValue) drawable=\(s.isDrawable) windowID=\(s.windowID.map(String.init) ?? "nil") project=\(s.projectIdentifier ?? "nil")")
            lines.append("  grid=\(r(g.gridFrame)) content=\(g.contentFrame.map(r) ?? "nil") notes=\(s.notes.count)")
            if let e = s.editing {
                lines.append("  editing: track=\(e.trackName ?? "nil") #\(e.trackNumber.map(String.init) ?? "nil") region=\(e.regionName ?? "nil") "
                             + "range=\(e.regionUnitRange.map { String(format: "%.4f…%.4f", $0.lowerBound, $0.upperBound) } ?? "nil") token=\(e.timelineToken ?? "nil")")
            } else {
                lines.append("  editing: nil")
            }
        } else {
            lines.append("  snapshot: nil")
        }
        for c in captures { lines.append("  " + c) }
        for s in skips { lines.append("  skip: " + s) }
        if let cache {
            lines.append("  cache “\(cache.projectID)” token=\(cache.timelineToken ?? "nil") mode=\(cache.choices.mode.rawValue) solo=\(cache.choices.solo ?? "nil")")
            for t in cache.sortedTracks {
                let flags = [cache.isStale(t) ? "stale" : nil, cache.choices.hidden.contains(t.key.id) ? "hidden" : nil,
                             cache.choices.isPicked(t.key.id) ? "picked" : nil].compactMap { $0 }
                lines.append("    \(t.key.id): \(t.noteCount) notes in \(t.regions.count) region(s)\(flags.isEmpty ? "" : " [" + flags.joined(separator: ",") + "]")")
            }
        }
        return lines.joined(separator: "\n")
    }
}
