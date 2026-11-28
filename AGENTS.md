# AGENTS.md

Notes for coding agents working on BetterPianoRoll. User-facing docs are in `README.md` and `docs/MANUAL.md`.

## What this is

A macOS 13+ menu-bar app (Swift 5.9, SwiftPM, AppKit + SwiftUI) that reads Logic Pro's piano roll through the Accessibility API and draws on transparent, click-through overlay windows. Two features: Scale Highlighter and Underlay.

## Build and test

```bash
swift build
swift test
scripts/install.sh --build-only   # release .app in dist/
```

If `swift` fails with "Unknown error parsing property list", set `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

There is no way to drive Logic from tests. To check UI changes, run the demo, which uses a fake piano roll and needs no Accessibility permission:

```bash
swift run BetterPianoRoll --demo-static --settings-tab underlay --diagnose
```

`--diagnose` prints both features' state to stderr every second, and the menu-bar menu's contents once after launch.

## Layout and dependency rules

```
Sources/
  PianoRollModel/     snapshot types + PianoRollProvider protocol. Foundation/CoreGraphics only.
  ScaleKit/           pitch classes, scales, catalog. Foundation only.
  LogicBridge/        Accessibility reading of Logic. The only module that talks to AX.
  OverlayKit/         overlay windows, hotkeys, menu helpers, login item. No feature logic.
  ScaleHighlighter/   feature UI (AppKit/SwiftUI)
    Core/             ScaleHighlighterCore: pure logic, no AppKit, unit-tested
  Underlay/         feature UI (AppKit/SwiftUI)
    Core/             UnderlayCore: capture, cache, storage, layout. No AppKit, unit-tested
  BetterPianoRoll/    the app shell: main, AppController, settings window, demo provider
  axdump/             CLI that dumps Logic's AX tree, for debugging LogicBridge
```

- `PianoRollModel` is the contract between the bridge, the overlays and the features. Changing it touches every module, so keep changes small and additive.
- `Core` targets must stay free of AppKit/SwiftUI so they stay testable. Put logic there and keep the UI layers thin.
- The feature modules don't depend on each other. Shared code goes in `OverlayKit`, `PianoRollModel` or `ScaleKit`.
- The two feature modules both define internal types with the same names (`SettingsModel`, `SettingsView`, `Diagnostics`, `PreviewScene`, ...). That's fine because they're separate modules. The app shell imports the feature modules, not their `Core` modules, except where it needs a specific type.

## How the app is wired

- `AppController` (in `BetterPianoRoll`) owns the single `PianoRollProvider` (`LogicPianoRollProvider`, or `DemoProvider` with `--demo`), the Accessibility permission flow, the menu-bar item, the settings window and launch-at-login.
- On every provider change it calls `ScaleHighlighterFeature.refresh(...)` and `UnderlayFeature.refresh(...)`.
- Each feature owns its settings (`UserDefaults` key `ScaleHighlighterSettings` / `UnderlaySettings`), its own overlay window, its menu section (`addMenuItems(to:)`), its settings tab (`makeSettingsView()`) and its global shortcuts.
- The provider always runs, because Underlay keeps learning while the underlay is hidden.
- Host-level problems (no permission, Logic not running, no piano roll) are shown once by the shell. Features shouldn't repeat them in the menu.

## Rules

- **Read-only towards Logic.** The only code path that changes anything in Logic is `LogicRegionOpener` (Underlay, "Click an underlay note to open its region"), which is opt-in and gated by `HostActions.isEnabled`. Don't add other writes.
- Overlays must stay click-through by default. Only Underlay's clickable mode takes mouse events, and only over underlay notes.
- Everything is main-thread (`@MainActor`); providers call `onChange` on the main thread.
- Settings are versioned JSON blobs. When adding a field, decode it with a default so older saved settings still load (see `HighlighterSettings.init(from:)` and `UnderlaySettings.init(from:)`), and add a test.
- `Tests/LogicBridgeTests/Resources` holds real AX dumps from Logic 12.4. Don't commit new dumps without removing personal paths and project names.
- Keep `docs/MANUAL.md` in sync when changing user-visible behaviour, menu titles or launch flags.
