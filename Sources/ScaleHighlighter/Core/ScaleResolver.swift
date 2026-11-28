import Foundation
import PianoRollModel
import ScaleKit

/// Why Logic's scale could not be followed.
public enum FollowIssue: Equatable, Sendable {
    /// No snapshot (Logic not running / piano roll not found), so nothing to read.
    case noPianoRoll
    /// Scale Quantize is set to Off.
    case scaleQuantizeOff
    /// Scale Quantize is on but its key or scale could not be read.
    case unreadable
    /// The scale name was read but is not in the catalog.
    case unknownScaleName(String)

    public var explanation: String {
        switch self {
        case .noPianoRoll: return "no piano roll visible"
        case .scaleQuantizeOff: return "Logic's Scale Quantize is Off"
        case .unreadable: return "Logic's scale couldn't be read"
        case .unknownScaleName(let n): return "unknown scale “\(n)”"
        }
    }
}

/// Where the effective key/scale came from.
public enum ScaleOrigin: Equatable, Sendable {
    /// Read from Logic right now.
    case logic
    /// Following Logic, but it is unavailable: last value read from Logic.
    case lastFollowed(FollowIssue)
    /// Source is Manual.
    case manual
    /// Following Logic, but it is unavailable: the manual key/scale.
    case manualFallback(FollowIssue)

    public var issue: FollowIssue? {
        switch self {
        case .logic, .manual: return nil
        case .lastFollowed(let i), .manualFallback(let i): return i
        }
    }
}

public struct EffectiveScale: Equatable, Sendable {
    public var root: Int
    public var scale: Scale
    public var origin: ScaleOrigin
    public init(root: Int, scale: Scale, origin: ScaleOrigin) {
        self.root = PitchClass.normalize(root); self.scale = scale; self.origin = origin
    }

    public func title(_ accidentals: AccidentalPreference = .sharps) -> String {
        "\(PitchClass.name(root, preferring: accidentals, unicode: true)) \(scale.name)"
    }

    /// Short human description of `origin`, for the menu and settings.
    public var originDescription: String {
        switch origin {
        case .logic: return "From Logic's Scale Quantize"
        case .manual: return "Manual"
        case .lastFollowed(let i): return "Last read from Logic (\(i.explanation))"
        case .manualFallback(let i): return "Manual fallback (\(i.explanation))"
        }
    }
}

public enum ScaleResolution: Equatable, Sendable {
    case show(EffectiveScale)
    /// Following Logic, it is unavailable and the fallback is "hide".
    case hidden(FollowIssue)

    public var effective: EffectiveScale? {
        if case .show(let e) = self { return e }
        return nil
    }
}

public enum ScaleResolver {
    /// Reads Logic's setting into a catalog key/scale, or explains why it can't.
    public static func read(_ setting: LogicScaleSetting?, hasSnapshot: Bool) -> Result<FollowedScale, FollowIssueError> {
        guard hasSnapshot else { return .failure(.init(.noPianoRoll)) }
        guard let setting else { return .failure(.init(.unreadable)) }
        guard setting.isOn else { return .failure(.init(.scaleQuantizeOff)) }
        guard let root = setting.rootPitchClass,
              let name = setting.displayedScaleName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else { return .failure(.init(.unreadable)) }
        guard let scale = ScaleCatalog.match(displayedName: name) else { return .failure(.init(.unknownScaleName(name))) }
        return .success(FollowedScale(rootPitchClass: root, scaleID: scale.id))
    }

    /// The effective key/scale for the given settings and current Logic state.
    public static func resolve(settings: HighlighterSettings, logic: LogicScaleSetting?, hasSnapshot: Bool) -> ScaleResolution {
        let manual = EffectiveScale(root: settings.manualRoot, scale: settings.manualScale, origin: .manual)
        guard settings.source == .followLogic else { return .show(manual) }

        let issue: FollowIssue
        switch read(logic, hasSnapshot: hasSnapshot) {
        case .success(let f):
            // read() only succeeds for catalog scales.
            return .show(EffectiveScale(root: f.rootPitchClass, scale: ScaleCatalog.scale(id: f.scaleID)!, origin: .logic))
        case .failure(let e):
            issue = e.issue
        }

        switch settings.followFallback {
        case .hide:
            return .hidden(issue)
        case .manual:
            return .show(EffectiveScale(root: manual.root, scale: manual.scale, origin: .manualFallback(issue)))
        case .lastFollowedThenManual:
            if let last = settings.lastFollowed, let scale = ScaleCatalog.scale(id: last.scaleID) {
                return .show(EffectiveScale(root: last.rootPitchClass, scale: scale, origin: .lastFollowed(issue)))
            }
            return .show(EffectiveScale(root: manual.root, scale: manual.scale, origin: .manualFallback(issue)))
        }
    }

    /// The value to remember as `lastFollowed`, if this resolution came from Logic.
    public static func followedToRemember(_ resolution: ScaleResolution) -> FollowedScale? {
        guard let e = resolution.effective, e.origin == .logic else { return nil }
        return FollowedScale(rootPitchClass: e.root, scaleID: e.scale.id)
    }
}

/// Error wrapper so `FollowIssue` can travel in a `Result`.
public struct FollowIssueError: Error, Equatable, Sendable {
    public var issue: FollowIssue
    public init(_ issue: FollowIssue) { self.issue = issue }
}
