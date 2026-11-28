#!/bin/bash
# Build Server Box Lite.app — native AppKit, zero dependencies.
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Server Box Lite"
BUILD="build"
BUNDLE="$BUILD/$APP_NAME.app"

rm -rf "$BUILD"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources" "$BUILD/obj"

echo "==> compiling app binary"
clang -fobjc-arc -O2 -Wall -Wno-unused-parameter \
  -framework Cocoa -framework Security \
  src/main.m src/Model.m src/Store.m src/Probe.m src/StatsView.m \
  src/VTScreen.m src/TerminalView.m src/AddSheetController.m src/AppDelegate.m \
  -o "$BUNDLE/Contents/MacOS/serverboxlite"

echo "==> generating icon"
clang -fobjc-arc -framework Cocoa src/icon.m -o "$BUILD/mkicon"
"$BUILD/mkicon" "$BUILD/AppIcon_1024.png"
mkdir -p "$BUILD/AppIcon.iconset"
for s in 16 32 64 128 256 512; do
  sips -z $s $s "$BUILD/AppIcon_1024.png" --out "$BUILD/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d "$BUILD/AppIcon_1024.png" --out "$BUILD/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$BUILD/AppIcon.iconset" -o "$BUNDLE/Contents/Resources/AppIcon.icns"

echo "==> copying resources"
cp Info.plist "$BUNDLE/Contents/Info.plist"
cp Resources/askpass.sh "$BUNDLE/Contents/Resources/askpass.sh"
chmod +x "$BUNDLE/Contents/Resources/askpass.sh"

echo "==> ad-hoc signing"
codesign --force -s - "$BUNDLE"

echo "==> done: $BUNDLE"
