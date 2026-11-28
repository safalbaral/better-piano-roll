import Foundation
import LogicBridge
import PianoRollModel
import UnderlayCore

// Seams between Underlay and the host. The live adaptors talk to LogicBridge; the app's demo
// mode supplies its own.

/// Lists the tracks of the open project (names/numbers only). Used to show tracks that have not
/// been learned yet in the menu.
public protocol TrackListing: AnyObject {
    func listTracks() -> [EditingContext]
}

/// Opens (selects) a region in the host so the piano roll shows it. Only ever invoked from an
/// explicit click on an underlay note while the opt-in "Click an underlay note to open its region" setting is on.
@MainActor
public protocol RegionOpening: AnyObject {
    /// false while the host integration is not available (the setting is then disabled).
    var isAvailable: Bool { get }
    /// Asks the host to open the region of `track` that contains unit-x `unitX`.
    /// Returns false when the host refused or the region was not found.
    func openRegion(track: TrackKey, regionName: String?, atUnitX unitX: Double) -> Bool
}

/// For hosts where opening regions isn't supported. Never touches the host.
@MainActor
public final class UnavailableRegionOpener: RegionOpening {
    public init() {}
    public var isAvailable: Bool { false }
    public func openRegion(track: TrackKey, regionName: String?, atUnitX unitX: Double) -> Bool { false }
}

// MARK: - Live adaptors (LogicBridge)

extension LogicPianoRollProvider: TrackListing {
    public func listTracks() -> [EditingContext] {
        listTracks(limits: TracksScanLimits()).map { EditingContext(trackName: $0.name, trackNumber: $0.number) }
    }
}

/// Selects a region in Logic's tracks area. This is the only code path in the app that changes anything
/// in the host, and it runs only from an explicit click on an underlay note with the opt-in setting on.
/// `HostActions` is enabled just for the duration of the call.
@MainActor
public final class LogicRegionOpener: RegionOpening {
    private let provider: LogicPianoRollProvider
    public init(provider: LogicPianoRollProvider) { self.provider = provider }

    public var isAvailable: Bool { true }

    public func openRegion(track: TrackKey, regionName: String?, atUnitX unitX: Double) -> Bool {
        guard let number = track.number else { return false }
        HostActions.isEnabled = true
        defer { HostActions.isEnabled = false }
        return provider.selectRegion(trackNumber: number, regionName: regionName, nearUnitX: unitX)
    }
}
