#!/usr/bin/env bash
# Builds a SwiftPM executable in release mode and wraps it in a menu-bar (LSUIElement) .app.
#
#   scripts/bundle.sh <ExecutableName> <AppDisplayName> <bundle.id> [version]
#
# Output: dist/<AppDisplayName>.app (replaced on every run — idempotent).
#
# Environment overrides:
#   ARCHS="arm64 x86_64"   architectures (default: universal; set ARCHS=native for host arch only)
#   SCRATCH_PATH=...       SwiftPM scratch dir (default: .build-bundle, separate from dev builds)
#   CODESIGN_IDENTITY=-    signing identity (default "-" = ad-hoc). Use a stable identity such as
#                          "Apple Development: …" to keep the Accessibility grant across rebuilds:
#                          TCC keys the grant to the code signature, and an ad-hoc signature changes
#                          with every build.
#   BUILD_NUMBER=...       CFBundleVersion (default: version)
set -euo pipefail

if [[ $# -lt 3 || $# -gt 4 ]]; then
    echo "usage: $0 <ExecutableName> <AppDisplayName> <bundle.id> [version]" >&2
    exit 64
fi

EXECUTABLE="$1"
DISPLAY_NAME="$2"
BUNDLE_ID="$3"
VERSION="${4:-0.1.0}"
BUILD_NUMBER="${BUILD_NUMBER:-$VERSION}"
ARCHS="${ARCHS:-arm64 x86_64}"
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
SCRATCH_PATH="${SCRATCH_PATH:-$ROOT/.build-bundle}"

if [[ ! "$BUNDLE_ID" =~ ^[A-Za-z0-9.-]+$ ]]; then
    echo "error: bundle id '$BUNDLE_ID' may contain only letters, digits, '.' and '-'" >&2
    exit 65
fi

# --- Build -----------------------------------------------------------------------------------------
ARCH_FLAGS=()
if [[ "$ARCHS" != "native" ]]; then
    for a in $ARCHS; do ARCH_FLAGS+=(--arch "$a"); done
fi
BUILD_CMD=(swift build -c release --product "$EXECUTABLE" --scratch-path "$SCRATCH_PATH")

echo "==> Building $EXECUTABLE (release, archs: $ARCHS)"
"${BUILD_CMD[@]}" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN_DIR="$("${BUILD_CMD[@]}" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)"
BINARY="$BIN_DIR/$EXECUTABLE"
[[ -x "$BINARY" ]] || { echo "error: built binary not found at $BINARY" >&2; exit 1; }
echo "    binary: $BINARY ($(lipo -archs "$BINARY"))"

# --- Assemble --------------------------------------------------------------------------------------
DIST="$ROOT/dist"
APP="$DIST/$DISPLAY_NAME.app"
STAGING_DIR="$DIST/.staging"
STAGING="$STAGING_DIR/$DISPLAY_NAME.app"
rm -rf "$STAGING"
mkdir -p "$STAGING/Contents/MacOS" "$STAGING/Contents/Resources"

cp "$BINARY" "$STAGING/Contents/MacOS/$EXECUTABLE"

# SwiftPM resource bundles, if any target has resources. Note: SwiftPM's generated Bundle.module
# looks next to the .app (not in Contents/Resources), so prefer Bundle.main lookups in app code.
shopt -s nullglob
for b in "$BIN_DIR"/*.bundle; do
    echo "    warning: copying resource bundle $(basename "$b") into Contents/Resources" >&2
    cp -R "$b" "$STAGING/Contents/Resources/"
done
shopt -u nullglob

# Optional icon: scripts/resources/<ExecutableName>/AppIcon.icns
ICON_KEY=""
ICON_SRC="$ROOT/scripts/resources/$EXECUTABLE/AppIcon.icns"
if [[ -f "$ICON_SRC" ]]; then
    cp "$ICON_SRC" "$STAGING/Contents/Resources/AppIcon.icns"
    ICON_KEY="    <key>CFBundleIconFile</key>
    <string>AppIcon</string>"
fi

xml_escape() { local s="$1"; s="${s//&/&amp;}"; s="${s//</&lt;}"; s="${s//>/&gt;}"; printf '%s' "$s"; }

cat > "$STAGING/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>$(xml_escape "$EXECUTABLE")</string>
    <key>CFBundleIdentifier</key>
    <string>$(xml_escape "$BUNDLE_ID")</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$(xml_escape "$DISPLAY_NAME")</string>
    <key>CFBundleDisplayName</key>
    <string>$(xml_escape "$DISPLAY_NAME")</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$(xml_escape "$VERSION")</string>
    <key>CFBundleVersion</key>
    <string>$(xml_escape "$BUILD_NUMBER")</string>
    <key>CFBundleSupportedPlatforms</key>
    <array><string>MacOSX</string></array>
$ICON_KEY
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.music</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSHumanReadableCopyright</key>
    <string></string>
</dict>
</plist>
PLIST
plutil -lint "$STAGING/Contents/Info.plist" >/dev/null
printf 'APPL????' > "$STAGING/Contents/PkgInfo"

# --- Sign ------------------------------------------------------------------------------------------
echo "==> Signing (identity: $CODESIGN_IDENTITY)"
codesign --force --sign "$CODESIGN_IDENTITY" --timestamp=none \
    --identifier "$BUNDLE_ID" "$STAGING"
codesign --verify --strict --verbose=1 "$STAGING"

# Atomic-ish replace so a running copy / Finder never sees a half-built bundle.
rm -rf "$APP"
mv "$STAGING" "$APP"
rmdir "$STAGING_DIR" 2>/dev/null || true
echo "==> $APP"
