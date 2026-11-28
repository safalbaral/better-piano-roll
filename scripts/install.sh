#!/usr/bin/env bash
# Builds BetterPianoRoll as a signed menu-bar app and installs it.
#
#   scripts/install.sh [options]
#
# Options:
#   --dest DIR      install folder (default: /Applications, or ~/Applications if that isn't writable)
#   --build-only    build into dist/ and stop (no install, no quit, no launch)
#   --test          run the unit tests (swift test) before building
#   --no-launch     don't open the app after installing
#   --no-quit       don't quit a running copy first (it keeps running the old build)
#   --version X.Y.Z version written into Info.plist (default: 0.1.0)
#   --uninstall     quit and remove the installed app (settings and learned notes are kept)
#   -h, --help      show this help
#
# Environment (passed through to scripts/bundle.sh):
#   CODESIGN_IDENTITY  signing identity. If unset, the contents of .codesign-identity (a certificate
#                      name or SHA-1 hash) are used when that file exists, else "-" (ad-hoc).
#                      A stable identity keeps the Accessibility permission across rebuilds.
#   ARCHS              "arm64 x86_64" (default, universal) or "native"
#   DEVELOPER_DIR      toolchain (default: /Applications/Xcode.app/... if present, else xcode-select's)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

NAME="BetterPianoRoll"
PRODUCT="BetterPianoRoll"
BUNDLE_ID="local.betterpianoroll"

usage() { sed -n '2,21p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

DEST=""
BUILD_ONLY=0
RUN_TESTS=0
LAUNCH=1
QUIT=1
UNINSTALL=0
VERSION="0.1.0"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dest) DEST="${2:?--dest needs a folder}"; shift ;;
        --dest=*) DEST="${1#--dest=}" ;;
        --build-only) BUILD_ONLY=1 ;;
        --test) RUN_TESTS=1 ;;
        --no-launch) LAUNCH=0 ;;
        --no-quit) QUIT=0 ;;
        --version) VERSION="${2:?--version needs a value}"; shift ;;
        --version=*) VERSION="${1#--version=}" ;;
        --uninstall) UNINSTALL=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "error: unknown argument '$1' (see --help)" >&2; exit 64 ;;
    esac
    shift
done

# --- Destination ---------------------------------------------------------------------------------
if [[ -z "$DEST" ]]; then
    if [[ -w /Applications ]]; then DEST="/Applications"; else DEST="$HOME/Applications"; fi
fi
[[ -n "$DEST" && "$DEST" != "/" ]] || { echo "error: bad install folder '$DEST'" >&2; exit 64; }

# --- Helpers --------------------------------------------------------------------------------------
quit_app() {  # quit every running copy, wherever it runs from
    local i
    pgrep -f "/$NAME.app/Contents/MacOS/$NAME" >/dev/null 2>&1 || return 0
    echo "==> Quitting running $NAME"
    osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
    for i in $(seq 1 20); do
        pgrep -f "/$NAME.app/Contents/MacOS/$NAME" >/dev/null 2>&1 || return 0
        sleep 0.25
    done
    pkill -f "/$NAME.app/Contents/MacOS/$NAME" 2>/dev/null || true
    sleep 0.5
}

remove_bundle() {  # remove an app bundle; refuses anything that isn't a *.app path
    local path="$1"
    [[ "$path" == *"/$NAME.app" || "$path" == *"/.$NAME.app.installing" ]] || { echo "error: refusing to remove '$path'" >&2; exit 70; }
    rm -rf -- "$path"
}

# --- Uninstall ------------------------------------------------------------------------------------
if [[ $UNINSTALL -eq 1 ]]; then
    [[ $QUIT -eq 1 ]] && quit_app
    removed=0
    for d in "$DEST" /Applications "$HOME/Applications"; do
        if [[ -d "$d/$NAME.app" ]]; then
            echo "==> Removing $d/$NAME.app"
            remove_bundle "$d/$NAME.app"
            removed=1
        fi
    done
    [[ $removed -eq 1 ]] || echo "    $NAME is not installed"
    cat <<'EOF'

Settings and learned notes were left in place. To remove them too:
  defaults delete local.betterpianoroll
  rm -rf ~/Library/Application\ Support/BetterPianoRoll
To remove the Accessibility entry: System Settings › Privacy & Security › Accessibility.
EOF
    exit 0
fi

# --- Toolchain + signing --------------------------------------------------------------------------
if [[ -z "${DEVELOPER_DIR:-}" ]]; then
    if [[ -d /Applications/Xcode.app/Contents/Developer ]]; then
        export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    else
        DEVELOPER_DIR="$(xcode-select -p 2>/dev/null || true)"
        [[ -n "$DEVELOPER_DIR" ]] || { echo "error: no Xcode or Command Line Tools found (xcode-select --install)" >&2; exit 69; }
        export DEVELOPER_DIR
        # Universal builds need full Xcode; the Command Line Tools build the host architecture only.
        if [[ -z "${ARCHS:-}" && "$DEVELOPER_DIR" == *CommandLineTools* ]]; then
            export ARCHS=native
            echo "note: Xcode not found, building for this Mac's architecture only"
        fi
    fi
fi
command -v swift >/dev/null || { echo "error: swift not found" >&2; exit 69; }

if [[ -z "${CODESIGN_IDENTITY:-}" ]]; then
    if [[ -s "$ROOT/.codesign-identity" ]]; then
        CODESIGN_IDENTITY="$(tr -d '[:space:]' < "$ROOT/.codesign-identity")"
    else
        CODESIGN_IDENTITY="-"
        echo "note: signing ad-hoc. macOS will ask for Accessibility again after every rebuild."
        echo "      For a stable grant, put a signing identity in .codesign-identity"
        echo "      (list yours with: security find-identity -v -p codesigning)."
    fi
fi
export CODESIGN_IDENTITY

# --- Test -----------------------------------------------------------------------------------------
if [[ $RUN_TESTS -eq 1 ]]; then
    echo "==> Running tests"
    swift test --scratch-path "$ROOT/.build"
fi

# --- Build ----------------------------------------------------------------------------------------
"$ROOT/scripts/bundle.sh" "$PRODUCT" "$NAME" "$BUNDLE_ID" "$VERSION"
SRC="$ROOT/dist/$NAME.app"

if [[ $BUILD_ONLY -eq 1 ]]; then
    echo
    echo "Built: $SRC"
    exit 0
fi

# --- Install --------------------------------------------------------------------------------------
mkdir -p "$DEST"
TARGET="$DEST/$NAME.app"
TMP="$DEST/.$NAME.app.installing"
[[ $QUIT -eq 1 ]] && quit_app
echo "==> Installing $TARGET"
[[ -e "$TMP" ]] && remove_bundle "$TMP"
ditto "$SRC" "$TMP"
xattr -dr com.apple.quarantine "$TMP" 2>/dev/null || true
[[ -e "$TARGET" ]] && remove_bundle "$TARGET"
mv "$TMP" "$TARGET"
codesign --verify --strict "$TARGET"

if [[ $LAUNCH -eq 1 ]]; then
    echo "==> Launching $NAME"
    open "$TARGET"
fi

echo
echo "Installed: $TARGET"
echo "It lives in the menu bar (piano-keys icon)."
echo "On first launch, allow Accessibility access when asked:"
echo "  System Settings › Privacy & Security › Accessibility"
