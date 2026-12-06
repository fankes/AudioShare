#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/.build/receiver/tests"
JAVAC="${JAVA_HOME:+$JAVA_HOME/bin/}javac"
JAVA="${JAVA_HOME:+$JAVA_HOME/bin/}java"

rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"
"$JAVAC" --release 8 -encoding UTF-8 -d "$BUILD_DIR" \
    "$ROOT_DIR/AndroidReceiver/src/io/github/fankes/audioshare/Protocol.java" \
    "$ROOT_DIR/AndroidReceiver/tests/io/github/fankes/audioshare/ProtocolTest.java"
"$JAVA" -ea -cp "$BUILD_DIR" io.github.fankes.audioshare.ProtocolTest
