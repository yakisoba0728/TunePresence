#!/bin/bash
# Builds TunePresence and assembles a signed .app bundle in dist/.
# Usage: scripts/build_app.sh [--install] [--run] [--zip]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP_NAME="TunePresence"
BUNDLE_ID="dev.tunepresence.app"
CONFIG="${CONFIG:-release}"
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"

INSTALL=0
RUN=0
ZIP=0
for arg in "$@"; do
    case "$arg" in
        --install) INSTALL=1 ;;
        --run) RUN=1 ;;
        --zip) ZIP=1 ;;
        *) echo "unknown option: $arg" >&2; exit 2 ;;
    esac
done

echo "▸ Building $APP_NAME ($CONFIG)…"
swift build -c "$CONFIG" --product "$APP_NAME"
BIN_PATH="$(swift build -c "$CONFIG" --show-bin-path)/$APP_NAME"

echo "▸ Assembling bundle…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_PATH" "$APP/Contents/MacOS/$APP_NAME"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
    cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "▸ Signing (ad-hoc)…"
codesign --force --sign - --identifier "$BUNDLE_ID" "$APP" >/dev/null 2>&1 || codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
echo "  signature OK"

if [ "$ZIP" = "1" ]; then
    ZIP_PATH="$DIST/$APP_NAME-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Resources/Info.plist").zip"
    rm -f "$ZIP_PATH"
    ditto -c -k --keepParent "$APP" "$ZIP_PATH"
    echo "▸ Release archive: $ZIP_PATH"
fi

if [ "$INSTALL" = "1" ]; then
    echo "▸ Installing to /Applications…"
    rm -rf "/Applications/$APP_NAME.app"
    cp -R "$APP" "/Applications/$APP_NAME.app"
    echo "  installed /Applications/$APP_NAME.app"
    APP="/Applications/$APP_NAME.app"
fi

echo "✓ Built: $APP"

if [ "$RUN" = "1" ]; then
    open "$APP"
fi
