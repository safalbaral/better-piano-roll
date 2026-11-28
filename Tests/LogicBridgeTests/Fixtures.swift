import CoreGraphics
import Foundation
@testable import LogicBridge

/// A fake live element: counts child fetches, can simulate errors, and reports a host-side
/// child count larger than what it returns (like ranged AX reads).
final class FakeElement: AXTreeReadable {
    var fields: AXNodeFields
    var kids: [FakeElement]
    let counter: Counter

    final class Counter { var childFetches = 0; var fieldReads = 0; var maxLimitRequested = 0 }

    init(_ role: String, title: String? = nil, desc: String? = nil, id: String? = nil, frame: CGRect? = nil,
         error: AXReadError? = nil, counter: Counter, _ kids: [FakeElement] = []) {
        fields = AXNodeFields(role: role, title: title, axDescription: desc, identifier: id, frame: frame, error: error)
        self.kids = kids
        self.counter = counter
    }

    var role: String? { fields.role }
    var subrole: String? { fields.subrole }
    var roleDescription: String? { fields.roleDescription }
    var title: String? { fields.title }
    var axDescription: String? { fields.axDescription }
    var identifier: String? { fields.identifier }
    var stringValue: String? { fields.value }
    var frame: CGRect? { fields.frame }
    var children: [FakeElement] { counter.childFetches += 1; return kids }
    var childElementCount: Int { kids.count }
    func children(limit: Int) -> [FakeElement] {
        counter.childFetches += 1
        counter.maxLimitRequested = max(counter.maxLimitRequested, limit == .max ? kids.count : limit)
        return Array(kids.prefix(limit))
    }
    func readFields(includeExtra: Bool) -> AXNodeFields { counter.fieldReads += 1; return fields }
}

enum Fixtures {
    /// A small synthetic "host window":
    ///
    /// AXWindow "Song - Tracks" (0,0 1000x800)
    ///   AXGroup desc="Toolbar" (0,0 1000x40)
    ///     AXPopUpButton desc="Scale Quantize" val="Off"
    ///   AXSplitGroup (0,40 1000x760)
    ///     AXGroup desc="Tracks"
    ///     AXGroup desc="Editor" (0,400 1000x400)
    ///       AXGroup desc="Keyboard" (0,420 60x380)
    ///       AXScrollArea (60,420 940x380)
    ///         AXLayoutArea desc="Grid" (60,420 2000x1200)
    ///           AXLayoutItem desc="C3" ×3
    static let window = AXNode(
        role: "AXWindow", title: "Song - Tracks", frame: CGRect(x: 0, y: 0, width: 1000, height: 800), childCount: 2,
        children: [
            AXNode(role: "AXGroup", axDescription: "Toolbar", frame: CGRect(x: 0, y: 0, width: 1000, height: 40), childCount: 1, children: [
                AXNode(role: "AXPopUpButton", axDescription: "Scale Quantize", value: "Off", frame: CGRect(x: 500, y: 5, width: 80, height: 30), childCount: 0),
            ]),
            AXNode(role: "AXSplitGroup", frame: CGRect(x: 0, y: 40, width: 1000, height: 760), childCount: 2, children: [
                AXNode(role: "AXGroup", axDescription: "Tracks", frame: CGRect(x: 0, y: 40, width: 1000, height: 360), childCount: 0),
                AXNode(role: "AXGroup", axDescription: "Editor", frame: CGRect(x: 0, y: 400, width: 1000, height: 400), childCount: 2, children: [
                    AXNode(role: "AXGroup", axDescription: "Keyboard", frame: CGRect(x: 0, y: 420, width: 60, height: 380), childCount: 0),
                    AXNode(role: "AXScrollArea", frame: CGRect(x: 60, y: 420, width: 940, height: 380), childCount: 1, children: [
                        AXNode(role: "AXLayoutArea", axDescription: "Grid", frame: CGRect(x: 60, y: 420, width: 2000, height: 1200), childCount: 3, children: [
                            AXNode(role: "AXLayoutItem", axDescription: "C3", frame: CGRect(x: 100, y: 500, width: 40, height: 10)),
                            AXNode(role: "AXLayoutItem", axDescription: "E3", frame: CGRect(x: 150, y: 480, width: 40, height: 10)),
                            AXNode(role: "AXLayoutItem", axDescription: "G3", frame: CGRect(x: 200, y: 460, width: 40, height: 10)),
                        ]),
                    ]),
                ]),
            ]),
        ])

    /// Balanced fake tree: `fanout` children per node down to `depth` levels below the root.
    static func fakeTree(depth: Int, fanout: Int, counter: FakeElement.Counter) -> FakeElement {
        func make(_ d: Int, _ name: String) -> FakeElement {
            FakeElement(d == 0 ? "AXApplication" : "AXGroup", title: name, counter: counter,
                        d < depth ? (0..<fanout).map { make(d + 1, "\(name).\($0)") } : [])
        }
        return make(0, "n")
    }
}
