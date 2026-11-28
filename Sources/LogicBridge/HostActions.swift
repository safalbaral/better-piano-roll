import ApplicationServices
import CoreGraphics
import Foundation

/// The ONLY place in LogicBridge that may modify the host app. Everything else in this module is read-only.
///
/// Contains exactly one action: selecting a region in Logic's tracks area, used by the app's
/// click-to-open feature. Rules:
///  - opt-in: `isEnabled` defaults to false; while false every action is a no-op returning false;
///  - call ONLY in direct response to an explicit user click on that feature — never from timers,
///    notifications, startup, or any automatic logic;
///  - acts only on a region element found unambiguously (exactly one match); otherwise returns false;
///  - changes only the tracks-area region selection, by writing AXSelected: false on the other selected
///    regions, true on that one (Logic 12.4 ignores AXPress on regions and adds to the selection; verified
///    live). No synthetic events, no other writes. Success means Logic reports the region selected.
public enum HostActions {
    /// Opt-in gate (main thread). Default false.
    public static var isEnabled = false

    /// Selects the region on track `trackNumber` (optionally named `regionName`, optionally the one whose
    /// extent contains `nearUnitX` in piano-roll content units) by marking it selected in the tracks area.
    /// Returns true only if Logic then reports the region as selected.
    /// MUST be called only from an explicit user click.
    @discardableResult
    public static func selectRegion(in located: LocatedPianoRoll<AXElement>, trackNumber: Int, regionName: String?,
                                    nearUnitX: Double?) -> Bool {
        selectRegionCore(in: located, trackNumber: trackNumber, regionName: regionName, nearUnitX: nearUnitX) { el, others in
            var steps: [String] = []
            defer { lastReport = steps.joined(separator: "; ") }
            // Logic adds to the selection, so clear the other selected regions first (the piano roll shows
            // every selected region).
            var cleared = 0
            for o in others where AXUIElementSetAttributeValue(o.raw, "AXSelected" as CFString, kCFBooleanFalse) == .success { cleared += 1 }
            if !others.isEmpty { steps.append("deselected \(cleared)/\(others.count) other region(s)") }
            if el.isSelected == true { steps.append("already selected"); return true }
            var settable: DarwinBoolean = false
            let q = AXUIElementIsAttributeSettable(el.raw, "AXSelected" as CFString, &settable)
            steps.append("AXSelected settable=\(settable.boolValue) (\(q.rawValue))")
            guard q == .success, settable.boolValue else { return false }
            let set = AXUIElementSetAttributeValue(el.raw, "AXSelected" as CFString, kCFBooleanTrue)
            steps.append("set AXSelected=\(set.rawValue)")
            let ok = waitSelected(el)
            steps.append(ok ? "selected after set" : "still not selected")
            return ok
        }
    }

    /// What the last `selectRegion` did, step by step (diagnostics only).
    public private(set) static var lastReport = ""

    /// Polls the element's AXSelected for up to ~0.3 s.
    private static func waitSelected(_ el: AXElement) -> Bool {
        for _ in 0..<6 {
            if el.isSelected == true { return true }
            usleep(50_000)
        }
        return el.isSelected == true
    }

    /// Gate + lookup, with the press injected (tests pass a recorder).
    static func selectRegionCore<E: AXTreeReadable>(in located: LocatedPianoRoll<E>, trackNumber: Int, regionName: String?,
                                                    nearUnitX: Double?, press: (E, [E]) -> Bool) -> Bool {
        guard isEnabled,
              let reader = LogicTracksReader(located: located),
              let region = reader.findRegion(trackNumber: trackNumber, regionName: regionName, nearUnitX: nearUnitX,
                                             pianoContent: located.grid.frame.map(LogicPianoRollLocator.timelineFrame(layout:))),
              region.role == "AXLayoutItem"
        else { return false }
        let others = reader.selectedRegions(reader.lanes()).hits.map(\.region).filter { $0.frame != region.frame }
        return press(region, others)
    }
}
