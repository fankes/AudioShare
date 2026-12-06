#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIGURATION="${1:-release}"

case "$CONFIGURATION" in
    debug|release) ;;
    *) printf 'Usage: %s [debug|release]\n' "$0" >&2; exit 1 ;;
esac

cd "$ROOT_DIR"
"$ROOT_DIR/Scripts/build_receiver.sh"
swift build --configuration "$CONFIGURATION" --product AudioShare
BIN_DIR="$(swift build --configuration "$CONFIGURATION" --show-bin-path)"
APP_DIR="$ROOT_DIR/dist/AudioShare.app"

mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_DIR/AudioShare" "$APP_DIR/Contents/MacOS/AudioShare"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$ROOT_DIR/.build/receiver/receiver.jar" "$APP_DIR/Contents/Resources/receiver.jar"
cp "$ROOT_DIR/LICENSE" "$ROOT_DIR/COPYING" "$ROOT_DIR/README.md" "$APP_DIR/Contents/Resources/"

codesign --force --sign - "$APP_DIR"
codesign --verify --strict "$APP_DIR"
printf '\nBuilt: %s\n' "$APP_DIR"
