// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "BetterPianoRoll",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "BetterPianoRoll", targets: ["BetterPianoRoll"]),
        .executable(name: "axdump", targets: ["axdump"]),
    ],
    targets: [
        // Snapshot types shared by the bridge, the overlay and the features. No AppKit-heavy logic, no AX calls.
        .target(name: "PianoRollModel"),
        // Pure music theory. Foundation only.
        .target(name: "ScaleKit"),
        // Accessibility access to Logic Pro / GarageBand: finds the piano roll, reads geometry, notes and Scale Quantize.
        .target(name: "LogicBridge", dependencies: ["PianoRollModel", "ScaleKit"]),
        // Click-through overlay window, global hotkeys, menu-bar and login-item helpers.
        .target(name: "OverlayKit", dependencies: ["PianoRollModel"]),

        // Scale Highlighter feature: testable logic in Core, AppKit/SwiftUI on top.
        .target(name: "ScaleHighlighterCore", dependencies: ["PianoRollModel", "ScaleKit"],
                path: "Sources/ScaleHighlighter/Core"),
        .target(name: "ScaleHighlighter",
                dependencies: ["ScaleHighlighterCore", "PianoRollModel", "ScaleKit", "OverlayKit"],
                exclude: ["Core"]),

        // Underlay feature: testable logic in Core, AppKit/SwiftUI on top.
        .target(name: "UnderlayCore", dependencies: ["PianoRollModel"], path: "Sources/Underlay/Core"),
        .target(name: "Underlay",
                dependencies: ["UnderlayCore", "PianoRollModel", "LogicBridge", "OverlayKit"],
                exclude: ["Core"]),

        // The app: shared provider, permission flow, menu bar and settings window hosting both features.
        .executableTarget(name: "BetterPianoRoll",
                          dependencies: ["ScaleHighlighter", "Underlay", "UnderlayCore", "PianoRollModel",
                                         "LogicBridge", "OverlayKit"]),

        // Diagnostic CLI: dumps Logic's accessibility tree as JSON.
        .executableTarget(name: "axdump", dependencies: ["LogicBridge"]),

        .testTarget(name: "PianoRollModelTests", dependencies: ["PianoRollModel"]),
        .testTarget(name: "ScaleKitTests", dependencies: ["ScaleKit"]),
        .testTarget(name: "LogicBridgeTests", dependencies: ["LogicBridge"], resources: [.copy("Resources")]),
        .testTarget(name: "ScaleHighlighterCoreTests", dependencies: ["ScaleHighlighterCore", "PianoRollModel", "ScaleKit"]),
        .testTarget(name: "UnderlayCoreTests", dependencies: ["UnderlayCore", "PianoRollModel"]),
        .testTarget(name: "OverlayKitTests", dependencies: ["OverlayKit", "PianoRollModel"]),
    ]
)
