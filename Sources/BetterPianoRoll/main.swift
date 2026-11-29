// BetterPianoRoll — a menu-bar app that draws on top of Logic Pro's piano roll:
//   • Scale Highlighter: tints the rows of the current key and scale.
//   • Underlay: shows the notes of your other tracks as a faint underlay behind the region you edit.
// Reads Logic's UI via Accessibility and draws on transparent, click-through overlay windows.
// Never modifies the project (the one opt-in exception: clicking an underlay note to open its region).
//
// Launch arguments:
//   --demo          run against a fake, animated piano roll with pre-learned tracks (no Logic or
//                   Accessibility needed; separate settings and storage)
//   --demo-static   like --demo but without animation (stable screenshots)
//   --diagnose      print both features' status and the current snapshot every second
//   --show-settings open the settings window at launch
//   --settings-tab T open the settings window on a tab at launch: scale, underlay or general
//   --style S       set the underlay style at launch: filled, framed or outline

import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let controller = AppController(options: LaunchOptions(arguments: CommandLine.arguments))
    app.delegate = controller
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(controller) { app.run() }
}
