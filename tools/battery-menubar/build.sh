#!/bin/bash
# Builds release and assembles an ad-hoc signed KeyboardBattery.app next to this script.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
BIN="$(swift build -c release --show-bin-path)/KeyboardBattery"
APP="KeyboardBattery.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/KeyboardBattery"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/bunny.png Resources/bunny@2x.png "$APP/Contents/Resources/"
codesign --force --deep -s - "$APP"
codesign -dv "$APP" 2>&1 | head -5
echo "Built $(pwd)/$APP"
