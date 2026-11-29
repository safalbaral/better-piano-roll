# BetterPianoRoll — User Manual

BetterPianoRoll is a macOS menu-bar app that draws on top of Logic Pro's piano roll. It has two features, which you can turn on and off independently:

| Feature | What it does |
|---|---|
| **Scale Highlighter** | Highlights the rows of a key and scale, so you can see which notes are "in key" while you write. |
| **Underlay** | Shows the notes of your *other* tracks as a faint underlay behind the region you're editing. |

The app **only reads** Logic's screen through macOS Accessibility and draws on transparent, click-through windows. It never changes your project. (The one exception is an opt-in Underlay setting, *Click an underlay note to open its region*, described below.)

Requirements: macOS 13 or later, Logic Pro (GarageBand is detected too, but Logic is the main target).

---

## 1. Installing

### Requirements to build

- Xcode (full Xcode gives a universal Apple-silicon + Intel build). With only the Command Line Tools
  the script builds for your Mac's own architecture.
- About a minute for the first build.

### Install

From the project folder:

```bash
scripts/install.sh
```

This:

1. Builds BetterPianoRoll in release mode (`scripts/bundle.sh`) into `dist/`.
2. Signs it with the identity in `.codesign-identity` (or ad-hoc if that file is missing).
3. Quits any running copy.
4. Copies it to `/Applications` (or `~/Applications` if `/Applications` isn't writable).
5. Opens it.

| Option | Meaning |
|---|---|
| `--dest DIR` | Install folder |
| `--build-only` | Build into `dist/` and stop |
| `--test` | Run `swift test` before building |
| `--no-launch` | Don't open the app afterwards |
| `--no-quit` | Don't quit a running copy first |
| `--version X.Y.Z` | Version written into the app's Info.plist |
| `--uninstall` | Quit and remove the installed app |

| Environment variable | Meaning |
|---|---|
| `CODESIGN_IDENTITY` | Signing identity; overrides `.codesign-identity` |
| `ARCHS` | `"arm64 x86_64"` (default) or `native` |
| `DEVELOPER_DIR` | Which Xcode / toolchain to use |

### Signing and the Accessibility permission

macOS remembers the Accessibility permission per **code signature**. With an ad-hoc signature the
signature changes on every build, so macOS forgets the permission and you have to grant it again
after each reinstall. To avoid that, put a stable signing identity in `.codesign-identity`: the
SHA-1 hash or the full name of a certificate from:

```bash
security find-identity -v -p codesigning
```

`.codesign-identity` is git-ignored; it's a local setting.

### First launch: grant Accessibility

The app shows a **Welcome** window the first time it runs:

1. Click **Grant Access…**. macOS opens **System Settings › Privacy & Security › Accessibility**.
2. Turn on **BetterPianoRoll**.
3. That's it. The app notices the change and starts working, no relaunch needed.

If you clicked **Later**, the menu-bar menu shows **⚠︎ Accessibility access needed — Grant…**.

### Launch at login

Turn on **Launch at Login** in the menu or in **Settings › General**. If macOS asks you to approve it,
allow the app in **System Settings › General › Login Items**.

---

## 2. The menu and settings window

The menu-bar icon is a **piano keyboard**. It's dimmed while nothing is being drawn, e.g. when Logic
isn't running, no piano roll is open, or both features are off.

The menu has a line at the top when something stops both features (no permission, Logic not running,
no piano roll open), then a **Scale Highlighter** section, an **Underlay** section, and finally
**Settings…**, **Launch at Login** and **Quit**.

Open the settings window with **Settings…** (⌘,) in the menu, or by opening BetterPianoRoll again from
Finder or Spotlight while it's running. It has three tabs: **Scale Highlighter**, **Underlay** and
**General**. Each feature tab starts with a live preview of the current look.

---

## 3. Scale Highlighter

### Quick start

1. Open a MIDI region in Logic's piano roll.
2. In Logic's piano roll inspector, set **Scale Quantize** to a key and scale (e.g. *C Major*).
3. The in-scale rows are tinted. Change the scale in Logic and the highlight follows it.

If you don't use Scale Quantize, choose **Source › Manual** in the menu, then pick a **Key** and
**Scale** yourself.

### Show / hide

- Menu: **Show Scale Highlight**
- Global shortcut: **⌃⌥⌘S** (Control-Option-Command-S). You can change it in Settings.

### Where the key & scale come from

**Source**

- **Follow Logic's Scale Quantize** (default). Reads the key and scale set in the piano roll
  inspector.
- **Manual**. Uses the key and scale you picked.

**When Logic's scale is unavailable** (while following Logic, if Scale Quantize is *Off*, can't be
read, or uses a scale the app doesn't know):

- **Keep Last Scale from Logic** (default). Keeps showing the last scale read from Logic, or your
  manual one if there isn't one yet.
- **Use Manual Key & Scale**.
- **Hide Highlight**.

Tip: turning Scale Quantize *Off* in Logic is a quick way to switch to your fallback.

Picking a **Key** or **Scale** from the menu switches to **Manual**. The other half stays on what was
shown, so only the part you picked changes.

The bold line in the Scale Highlighter section tells you what's on screen and why, e.g.
*D Dorian — From Logic's Scale Quantize*.

### Scales

Chromatic, Major (Ionian), Major Pentatonic, Major Blues, Lydian, Mixolydian, Mixolydian ♯11,
Bebop Major, Bebop Dominant, Half-Whole Diminished, Super Locrian (Altered), Phrygian Dominant,
Natural Minor (Aeolian), Minor Pentatonic, Melodic Minor, Harmonic Minor, Minor Blues, Dorian,
Phrygian, Locrian, Locrian 9, Bebop Melodic Minor, Bebop Harmonic Minor, Whole-Half Diminished,
Major / Minor, South-East Asian, Miyako-Bushi (Japanese), Double Harmonic (Byzantine).

These match the scales in Logic's Scale Quantize menu.

### Highlight modes

| Mode | Look |
|---|---|
| **Highlight** (default) | Colours the in-scale rows |
| **Fade** | Darkens the out-of-scale rows and leaves in-scale rows untouched |
| **Roots** | Marks only the rows of the root note |

### Settings tab

**Scale**: Source, fallback, manual Key and Scale, and **Note names**: *Sharps (C♯)* or *Flats (D♭)*.

**Highlight**

- **Mode**: Highlight / Fade / Roots.
- **In-scale rows**: colour and opacity (Highlight).
- **Fade strength** (Fade).
- **Separate root colour**: draws the root rows in their own colour (default orange).
- **Separate colour for black-key rows** (Highlight).
- **Mark in-scale keys on the keyboard**: also marks the piano keyboard at the left edge.

**General**

- **Show scale highlight**.
- **Toggle shortcut**: click the box and press a new combination. Clear it to have no shortcut.
  If another app already uses the combination, a red message says so and the old one stays active.
- **Restore Default Look**: resets colours and mode, not your scale settings.

---

## 4. Underlay

### How it learns (important)

Logic only reveals the notes of the region that's **open in the piano roll**. So Underlay
*learns*: every time you open a region, it remembers that track's notes. Later, while you edit a
different track, the remembered notes appear as a faint underlay behind it.

- Open each track's region once and it's learned.
- Opening it again refreshes it, so edits show up.
- The track you're editing is never shown in the underlay. Its real notes are already there.
- What it learns is saved per project under `~/Library/Application Support/BetterPianoRoll/`, so it's
  still there next time you open the project. Nothing leaves your Mac.
- Learning continues while the underlay is hidden.

### Quick start

1. Open a project in Logic.
2. Open the bass region in the piano roll, then the chords region, and so on: one region per track
   you want to see.
3. Now edit your melody track. The bass and chords appear as underlay notes behind it, lined up in time.

The status line in the Underlay section shows what's going on, e.g.
*Learning: 3 tracks cached · editing "Melody"*.

### Show / hide

- Menu: **Show Underlay**
- Global shortcut: **⌃⌥⌘U** (Control-Option-Command-U)

### Choosing which tracks are shown in the underlay

The **Tracks** submenu lists the tracks learned in the current project, each with its colour swatch
and note count.

- **All Tracks** (default): every learned track is shown in the underlay. Click a track to **hide** or show it.
- **Picked Tracks Only**: only the tracks you pick are shown in the underlay. Click a track to pick or unpick it.
- **⌥-click** (hold Option) a track to **solo** it, so only that track is shown in the underlay. **Clear Solo**
  undoes it.
- **Add "‹track›" to Picked** / **Remove from Picked** applies to the track you're editing right now.
  Shortcut: **⌃⌥⌘P**. Handy while you move through tracks in Logic.
- Tracks Logic lists that haven't been learned yet show as *‹name› — not learned yet*.

These choices are remembered **per project**.

### Stale tracks

If the project's length changes (for example you add bars at the end) after a track was learned, its
stored positions may no longer line up. That track is marked **stale** and hidden by default. Open one
of its regions again to refresh it, or turn on **Show Stale Tracks** to draw it anyway.

### Underlay Style menu

- **Filled** (default): low opacity, slightly rounded.
- **Framed**: thin outline with a very faint fill.
- **Outline**: outline only.
- **Colour per Track** (default) or **One Colour for All**.
- **Show Stale Tracks**.

### Forgetting notes

**Forget Notes for "‹project›"…** deletes everything learned for that project. It asks for
confirmation first. To wipe everything for all projects:

```bash
rm -rf ~/Library/Application\ Support/BetterPianoRoll
```

### Settings tab

The preview at the top shows green notes for the track you're editing and faint underlay notes for the others.

**Underlay**: on/off, Style, Colour (per track / one colour), Underlay colour, **Strength** (overall
opacity), Show stale tracks.

**Tracks · ‹project›**: All / Picked mode, plus one row per learned track. In each row you can set
its colour (per-track mode), and mark it *Picked* or *Hidden*. There's also **Clear Solo** and
**Forget Notes for This Project…**.

**Pointer**

- **Show the track name when resting the pointer on an underlay note** (default on). Clicks still go
  straight through to Logic.
- **Click an underlay note to open its region** (off by default). When it's on, clicking an underlay note asks Logic
  to select that track's region so the piano roll switches to it. **This is the only feature in
  the app that acts on Logic.** While it's on, clicks on underlay notes don't reach Logic.

**Shortcuts**: *Show/hide underlay* (⌃⌥⌘U) and *Add/remove edited track to picked* (⌃⌥⌘P).

**Restore Default Look** resets the underlay style, colours and strength.

---

## 5. Troubleshooting

| Symptom | What to do |
|---|---|
| Menu says **Accessibility access needed** | Click it, or open System Settings › Privacy & Security › Accessibility and turn the app on. |
| Permission is on but the app still says it's missing (often after a rebuild) | The signature changed. In the Accessibility list, remove the app with **–** and add it again, or reset it (see below) and relaunch. Use a stable `.codesign-identity` to stop this happening. |
| **Logic Pro isn't running** | Start Logic. The app sits idle until it's running. |
| **Open a piano roll in Logic** | Open a MIDI region in the piano roll (the window or the bottom editor pane). |
| Scale Highlighter: **Highlight hidden — Logic's Scale Quantize is Off** | Set Scale Quantize in Logic, switch the fallback to *Keep Last* / *Manual*, or use Source › Manual. |
| Underlay: no underlay notes | Open the *other* tracks' regions once so they're learned. Also check that the tracks aren't hidden, unpicked, or stale. |
| Underlay: **Can't tell which track is open — not learning** | Click inside the piano roll or reselect the region so Logic shows its track name. |
| A shortcut does nothing / shows **⚠︎ Shortcut: …** | Another app owns that combination. Pick a different one in Settings. |
| Overlay is offset after moving windows or screens | It follows automatically within a moment. If not, toggle the feature off and on. |

Resetting the Accessibility permission (then relaunch and grant it again):

```bash
tccutil reset Accessibility local.betterpianoroll
```

### Diagnostic launch options

Start the app from Terminal with these flags to test or debug:

| Flag | Effect |
|---|---|
| `--demo` | Runs against a fake, animated piano roll with pre-learned tracks; no Logic or permission needed. Uses separate settings and storage. |
| `--demo-static` | Same as `--demo`, without the animation |
| `--diagnose` | Prints both features' status and the current snapshot to the terminal every second |
| `--show-settings` | Opens the settings window at launch |
| `--settings-tab scale\|underlay\|general` | Opens the settings window on that tab |
| `--style filled\|framed\|outline` | Sets the underlay style at launch |

For example:

```bash
/Applications/BetterPianoRoll.app/Contents/MacOS/BetterPianoRoll --demo
```

There's also a developer tool, `axdump`, which dumps Logic's accessibility tree as JSON. Run
`swift run axdump --help` for its usage.

### Where things are stored

| What | Where |
|---|---|
| Settings | `defaults read local.betterpianoroll` (keys `ScaleHighlighterSettings` and `UnderlaySettings`) |
| Learned notes and per-project track choices | `~/Library/Application Support/BetterPianoRoll/` (one JSON file per project) |

Uninstalling everything:

```bash
scripts/install.sh --uninstall
```

```bash
defaults delete local.betterpianoroll
```

```bash
rm -rf ~/Library/Application\ Support/BetterPianoRoll
```
