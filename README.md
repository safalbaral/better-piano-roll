# BetterPianoRoll for Logic

<a href="docs/media/promo.mp4"><img src="docs/media/promo-preview.gif" width="100%" alt="BetterPianoRoll: scale highlighting and a note underlay on Logic's piano roll"></a>

**[▶ Watch the 1-minute demo (with sound)](docs/media/promo.mp4)**

A macOS menu-bar app that adds two things Logic Pro's piano roll is missing:

- **Scale Highlighter** tints the rows of the current key and scale.
- **Underlay** shows the notes of your other tracks as a faint underlay behind the region you're editing.

![Scale highlight and underlay notes on a piano roll](docs/images/piano-roll.png)

*Editing the lead line in A minor. The tinted rows are in the scale, the orange rows are the root, and the bass, chords and arp show through as underlay notes.*

The app reads Logic's UI through the macOS Accessibility API and draws into transparent, click-through windows on top of the piano roll. It doesn't modify your project.

## Features

**Scale Highlighter**
- Follows the key and scale set in Logic's **Scale Quantize**, or uses one you pick
- 28 scales, matching Logic's own list
- Highlight, Fade, or Roots highlight modes
- Toggle with a global shortcut (⌃⌥⌘S)

**Underlay**
- Logic only exposes the notes of the region open in the editor, so the app learns as you go. Open a track's region once and its notes are remembered. When you edit a different track, they show up as underlay notes, lined up in time.
- Colour per track, three underlay styles (filled, framed, outline)
- Show all learned tracks, or pick and solo specific ones
- Hover an underlay note to see which track it belongs to
- Learned notes are saved per project, locally
- Toggle with a global shortcut (⌃⌥⌘U)

<p>
  <img src="docs/images/settings-scale-highlighter.png" width="49%" alt="Scale Highlighter settings">
  <img src="docs/images/settings-underlay.png" width="49%" alt="Underlay settings">
</p>

## Requirements

- macOS 13 or later
- Logic Pro (tested on 12.4)
- Xcode 15 or later to build. The Command Line Tools alone also work, but only build for your Mac's own architecture.

## Build from source

```bash
git clone https://github.com/safalbaral/better-piano-roll.git
cd better-piano-roll
scripts/install.sh
```

This builds the app in release mode, signs it, copies it to `/Applications` and opens it. On first launch it asks for Accessibility access. Turn it on in **System Settings › Privacy & Security › Accessibility**.

Common options:

```bash
scripts/install.sh --build-only   # build into dist/ without installing
scripts/install.sh --test         # run the tests first
scripts/install.sh --uninstall
```

Run `scripts/install.sh --help` for the full list.

### Keeping the Accessibility permission across rebuilds

macOS ties the Accessibility permission to the app's code signature. Ad-hoc signatures change on every build, so you'd have to grant access again after each reinstall. To avoid that, put a signing identity in a `.codesign-identity` file at the repo root (it's git-ignored):

```bash
security find-identity -v -p codesigning
```

Copy the SHA-1 hash or the full certificate name from that list into the file.

### Building with SwiftPM directly

```bash
swift build
swift test
swift run BetterPianoRoll --demo
```

## Try it without Logic

Demo mode opens a fake piano roll with a few pre-learned tracks, so you can see both features without Logic or the Accessibility permission:

```bash
dist/BetterPianoRoll.app/Contents/MacOS/BetterPianoRoll --demo
```

## Project layout

| Module | Role |
|---|---|
| `BetterPianoRoll` | The app: menu-bar item, settings window, permission flow, and the shared piano-roll reader both features use |
| `ScaleHighlighter` | Scale highlighting feature. Its `Core/` folder (`ScaleHighlighterCore`) holds the testable logic. |
| `Underlay` | Underlay feature. Its `Core/` folder (`UnderlayCore`) holds capture, storage and layout. |
| `LogicBridge` | Finds Logic's piano roll through Accessibility and reads its geometry, notes, track name and Scale Quantize setting |
| `PianoRollModel` | Snapshot types shared by the bridge, the overlays and the features |
| `OverlayKit` | Click-through overlay windows, global hotkeys, menu helpers, login item |
| `ScaleKit` | Pitch classes, scales, and the scale catalog |
| `axdump` | CLI that dumps Logic's accessibility tree as JSON, for debugging the bridge |

## Docs

The [user manual](docs/MANUAL.md) covers every setting, troubleshooting, and where data is stored.

## License

[MIT](LICENSE)
