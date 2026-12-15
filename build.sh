#!/bin/bash
# Builds build/Spindle.app (release). Needs only the Xcode Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP=build/Spindle.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Spindle "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/"
# arm64e: /usr/bin/perl runs arm64e on Apple Silicon and loads this bridge.
clang -dynamiclib -O2 -fobjc-arc -arch arm64e -arch x86_64 -framework Foundation \
    Bridge/MRBridge.m -o "$APP/Contents/Resources/libmrbridge.dylib"
[ -f AppIcon.icns ] && cp AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP/Contents/Resources/libmrbridge.dylib"
codesign --force --sign - "$APP"
echo "Built $APP"
