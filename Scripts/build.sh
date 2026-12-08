#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIGURATION="${1:-release}"

case "$CONFIGURATION" in
    debug|release) ;;
    *) printf 'Usage: %s [debug|release]\n' "$0" >&2; exit 1 ;;
esac

SIGNING_IDENTITY="${CODESIGN_IDENTITY:-}"
if [[ -z "$SIGNING_IDENTITY" && -f "$ROOT_DIR/.codesign-identity" ]]; then
    IFS= read -r SIGNING_IDENTITY < "$ROOT_DIR/.codesign-identity"
fi
if [[ -z "$SIGNING_IDENTITY" || "$SIGNING_IDENTITY" == "-" ]]; then
    printf 'Set CODESIGN_IDENTITY or save a development certificate SHA-1 in .codesign-identity. Ad-hoc signing is not supported.\n' >&2
    exit 1
fi

cd "$ROOT_DIR"
"$ROOT_DIR/Scripts/build_receiver.sh"
swift build --configuration "$CONFIGURATION" --product AudioShare
BIN_DIR="$(swift build --configuration "$CONFIGURATION" --show-bin-path)"
APP_DIR="$ROOT_DIR/dist/AudioShare.app"

mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_DIR/AudioShare" "$APP_DIR/Contents/MacOS/AudioShare"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
cp "$ROOT_DIR/.build/receiver/receiver.jar" "$APP_DIR/Contents/Resources/receiver.jar"
cp "$ROOT_DIR/LICENSE" "$ROOT_DIR/COPYING" "$ROOT_DIR/README.md" "$ROOT_DIR/README-zh-CN.md" "$APP_DIR/Contents/Resources/"
RESOURCE_BUNDLE="AudioShare_AudioShare.bundle"
rm -rf "$APP_DIR/Contents/Resources/$RESOURCE_BUNDLE"
cp -R "$BIN_DIR/$RESOURCE_BUNDLE" "$APP_DIR/Contents/Resources/$RESOURCE_BUNDLE"

codesign --force --sign "$SIGNING_IDENTITY" "$APP_DIR"
codesign --verify --strict "$APP_DIR"
printf '\nBuilt: %s\n' "$APP_DIR"
