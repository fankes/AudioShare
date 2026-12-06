#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDK_DIR="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
ANDROID_API="${ANDROID_API:-36}"
ANDROID_BUILD_TOOLS="${ANDROID_BUILD_TOOLS:-36.0.0}"
ANDROID_JAR="$SDK_DIR/platforms/android-$ANDROID_API/android.jar"
D8="$SDK_DIR/build-tools/$ANDROID_BUILD_TOOLS/d8"
BUILD_DIR="$ROOT_DIR/.build/receiver"
JAVAC="${JAVA_HOME:+$JAVA_HOME/bin/}javac"
JAR="${JAVA_HOME:+$JAVA_HOME/bin/}jar"

if [[ ! -f "$ANDROID_JAR" || ! -x "$D8" ]]; then
    printf 'Missing Android SDK platform or d8: %s, %s\n' "$ANDROID_JAR" "$D8" >&2
    exit 1
fi

mkdir -p "$BUILD_DIR"
rm -rf "$BUILD_DIR/classes"
rm -f "$BUILD_DIR/classes.jar" "$BUILD_DIR/receiver.jar"
mkdir -p "$BUILD_DIR/classes"
SOURCES=()
while IFS= read -r source; do
    SOURCES+=("$source")
done < <(find "$ROOT_DIR/AndroidReceiver/src" -name '*.java' -type f | sort)

"$JAVAC" --release 8 -encoding UTF-8 -classpath "$ANDROID_JAR" \
    -d "$BUILD_DIR/classes" "${SOURCES[@]}"
"$JAR" cf "$BUILD_DIR/classes.jar" -C "$BUILD_DIR/classes" .
"$D8" --release --min-api 23 --lib "$ANDROID_JAR" \
    --output "$BUILD_DIR/receiver.jar" "$BUILD_DIR/classes.jar"
printf 'Built: %s\n' "$BUILD_DIR/receiver.jar"
