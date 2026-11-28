// Which tracks are shown in the underlay, and in which colour.

import Foundation

/// Track colours. Based on the Okabe–Ito colour-blind-safe set, lightened where needed so every
/// entry reads on Logic's dark grid, plus a neutral grey.
public enum UnderlayPalette {
    public static let colors: [RGBAColor] = [
        RGBAColor(hex: 0xE69F00),   // orange
        RGBAColor(hex: 0x56B4E9),   // sky blue
        RGBAColor(hex: 0xF0E442),   // yellow
        RGBAColor(hex: 0xE08BC0),   // reddish purple
        RGBAColor(hex: 0x2BC4A0),   // bluish green
        RGBAColor(hex: 0xFF7A45),   // vermillion
        RGBAColor(hex: 0x8FA8FF),   // blue
        RGBAColor(hex: 0xB0B7C3),   // grey
    ]

    /// FNV-1a 64: stable across launches and machines (unlike `Hasher`).
    public static func stableHash(_ s: String) -> UInt64 {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        for b in s.utf8 {
            h ^= UInt64(b)
            h = h &* 0x0000_0100_0000_01B3
        }
        return h
    }

    /// Slot a track prefers: derived from its id only.
    public static func preferredSlot(for id: String) -> Int {
        Int(stableHash(id) % UInt64(colors.count))
    }

    /// Slot for a newly seen track: its preferred slot, or the next free one so tracks of a project
    /// get distinct colours while the palette lasts.
    public static func assignSlot(for id: String, taken: some Sequence<Int>) -> Int {
        let used = Set(taken)
        let start = preferredSlot(for: id)
        for i in 0..<colors.count {
            let slot = (start + i) % colors.count
            if !used.contains(slot) { return slot }
        }
        return start
    }

    /// Colour for a track under the given settings and project choices.
    public static func color(for id: String, settings: UnderlaySettings, choices: ProjectChoices) -> RGBAColor {
        if settings.colorMode == .single { return settings.singleColor }
        if let c = choices.colorOverrides[id] { return c }
        return automaticColor(for: id, choices: choices)
    }

    /// Palette colour ignoring overrides.
    public static func automaticColor(for id: String, choices: ProjectChoices) -> RGBAColor {
        let slot = choices.colorSlots[id] ?? preferredSlot(for: id)
        return colors[((slot % colors.count) + colors.count) % colors.count]
    }
}

public enum UnderlaySelection {
    /// Track ids to show in the underlay, in drawing order (later ids are drawn on top).
    /// - Parameters:
    ///   - tracks: every cached track.
    ///   - editingID: the track open in the editor; never shown in the underlay.
    ///   - staleIDs: tracks whose positions predate a timeline change; dropped unless `showStale`.
    public static func visibleTrackIDs(tracks: [TrackKey], choices: ProjectChoices, editingID: String?,
                                       staleIDs: Set<String>, showStale: Bool) -> [String] {
        let sorted = tracks.sorted()
        let ids = sorted.map(\.id)
        var candidates: [String]
        if let solo = choices.solo, ids.contains(solo) {
            candidates = [solo]
        } else {
            switch choices.mode {
            case .allTracks: candidates = ids.filter { !choices.hidden.contains($0) }
            case .pickedTracks: candidates = ids.filter { choices.isPicked($0) && !choices.hidden.contains($0) }
            }
        }
        candidates.removeAll { $0 == editingID }
        if !showStale { candidates.removeAll { staleIDs.contains($0) } }
        return candidates
    }

    /// Whether a track would be shown when it is *not* the edited one (for menu check marks).
    public static func isSelected(_ id: String, choices: ProjectChoices) -> Bool {
        if let solo = choices.solo { return solo == id }
        switch choices.mode {
        case .allTracks: return !choices.hidden.contains(id)
        case .pickedTracks: return choices.isPicked(id) && !choices.hidden.contains(id)
        }
    }
}
