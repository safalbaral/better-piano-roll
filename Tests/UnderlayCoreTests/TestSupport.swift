import CoreGraphics
import Foundation
import PianoRollModel
@testable import UnderlayCore

/// A piano roll whose content (whole project) is `beats` long at `ppb` points per beat, scrolled so
/// beat `firstBeat` is at the grid's left edge and pitch 60's row top is at `c4Top`.
func makeGeometry(grid: CGRect = CGRect(x: 100, y: 50, width: 800, height: 400), ppb: CGFloat = 40,
                  firstBeat: Double = 0, beats: Double = 64, rowHeight: CGFloat = 10,
                  c4Top: CGFloat = 250) -> PianoRollGeometry {
    let pitch = PitchMapping(rowHeight: rowHeight, referencePitch: 60, referenceRowTopY: c4Top)
    let beat0X = grid.minX - CGFloat(firstBeat) * ppb
    let content = CGRect(x: beat0X, y: pitch.rowTopY(forPitch: 127), width: CGFloat(beats) * ppb, height: 128 * rowHeight)
    return PianoRollGeometry(gridFrame: grid, keyboardFrame: CGRect(x: grid.minX - 40, y: grid.minY, width: 40, height: grid.height),
                             pitch: pitch, time: TimeMapping(pointsPerBeat: ppb, referenceBeat: 0, referenceBeatX: beat0X),
                             contentFrame: content)
}

/// On-screen rect of a note (beats) under a geometry, like the bridge reports it.
func noteRect(_ pitch: Int, beat: Double, length: Double, in g: PianoRollGeometry) -> NoteRect {
    let ppb = g.time!.pointsPerBeat
    return NoteRect(pitch: pitch, frame: CGRect(x: g.time!.x(forBeat: beat), y: g.pitch.rowTopY(forPitch: pitch),
                                                width: CGFloat(length) * ppb, height: g.pitch.rowHeight))
}

func note(_ p: Int, _ s: Double, _ e: Double) -> StoredNote { StoredNote(pitch: p, start: s, end: e) }

func snapshot(_ g: PianoRollGeometry, notes: [NoteRect], track: String? = "Lead", number: Int? = 1,
              project: String? = "/Songs/Test.logicx", token: String? = "t1", region: String? = "Region",
              regionRange: ClosedRange<Double>? = nil, drawable: Bool = true) -> PianoRollSnapshot {
    PianoRollSnapshot(host: .logicPro, isDrawable: drawable, geometry: g, notes: notes, scale: nil, windowID: 1,
                      projectIdentifier: project,
                      editing: EditingContext(trackName: track, trackNumber: number, regionName: region,
                                              regionUnitRange: regionRange, timelineToken: token))
}

func makeRecord(_ name: String, _ number: Int?, _ notes: [StoredNote], token: String? = nil,
            seen: Date = Date(timeIntervalSinceReferenceDate: 1000)) -> TrackRecord {
    let key = TrackKey(name: name, number: number)
    return TrackRecord(key: key, regions: [RegionBucket(id: "r", name: "\(name) region", unitRange: nil, notes: notes, lastSeen: seen)],
                       timelineToken: token, lastSeen: seen)
}

final class MemoryUnderlayStore: UnderlayPersisting {
    var saved: [String: ProjectCache] = [:]
    var saves = 0
    func load(projectID: String) -> ProjectCache? { saved[projectID] }
    func save(_ cache: ProjectCache) throws { saved[cache.projectID] = cache; saves += 1 }
    func delete(projectID: String) throws { saved[projectID] = nil }
}

func tempDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("UnderlayTests-" + UUID().uuidString, isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
