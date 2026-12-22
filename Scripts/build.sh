#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/djay Recorder.app"
MACOS="$APP/Contents/MacOS"
SDK="$(xcrun --sdk macosx --show-sdk-path)"

rm -rf "$APP"
mkdir -p "$MACOS"

swiftc -O -swift-version 5 \
  -sdk "$SDK" \
  -target arm64-apple-macos14.2 \
  -framework SwiftUI \
  -framework AppKit \
  -framework CoreAudio \
  -framework AudioToolbox \
  -framework AVFoundation \
  -framework Foundation \
  "$ROOT"/Sources/*.swift \
  "$ROOT"/Sources/Audio/*.swift \
  -o "$MACOS/DjayRecorder"

cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
codesign --force --sign - --entitlements "$ROOT/DjayRecorder.entitlements" "$APP"

echo "Built $APP"
