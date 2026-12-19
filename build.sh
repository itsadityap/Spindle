#!/bin/bash
# Builds build/Spindle.app (release, universal arm64 + x86_64). Needs only the Xcode Command Line Tools.
#   ./build.sh                 local build
#   VERSION=1.2.0 ./build.sh   also stamps the version and writes dist/Spindle-1.2.0.zip + .sha256
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${VERSION:-}"

# Command Line Tools can't build multi-arch in one go, so build each slice and lipo them.
# Separate scratch dirs: alternating --arch in one .build trips SwiftPM ("command not registered").
for arch in arm64 x86_64; do swift build -c release --arch "$arch" --scratch-path ".build/$arch"; done

APP=build/Spindle.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create .build/arm64/release/Spindle .build/x86_64/release/Spindle \
    -output "$APP/Contents/MacOS/Spindle"
cp Info.plist "$APP/Contents/"
if [ -n "$VERSION" ]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" \
        -c "Set :CFBundleVersion $(git rev-list --count HEAD)" "$APP/Contents/Info.plist"
fi
# arm64e: /usr/bin/perl runs arm64e on Apple Silicon and loads this bridge.
clang -dynamiclib -O2 -fobjc-arc -arch arm64e -arch x86_64 -mmacosx-version-min=14.0 -framework Foundation \
    Bridge/MRBridge.m -o "$APP/Contents/Resources/libmrbridge.dylib"
[ -f AppIcon.icns ] && cp AppIcon.icns "$APP/Contents/Resources/"

# Screen saver: the same SwiftUI views compiled into a Mach-O bundle, shipped inside the app.
SAVER="$APP/Contents/Resources/Spindle.saver"
mkdir -p "$SAVER/Contents/MacOS"
SHARED="Sources/Spindle/Look.swift Sources/Spindle/Lyrics.swift Sources/Spindle/Player.swift Sources/Spindle/LyricsView.swift Sources/Spindle/Turntable.swift Sources/Spindle/Shared.swift"
for arch in arm64 x86_64; do
    swiftc -O -sdk "$(xcrun --show-sdk-path)" -target "$arch-apple-macos14.0" -module-name SpindleSaver \
        -emit-executable -Xlinker -bundle -o ".build/SpindleSaver-$arch" $SHARED Saver/SpindleSaver.swift -framework ScreenSaver
done
lipo -create .build/SpindleSaver-arm64 .build/SpindleSaver-x86_64 -output "$SAVER/Contents/MacOS/SpindleSaver"
cp Saver/Info.plist "$SAVER/Contents/"
if [ -n "$VERSION" ]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" \
        -c "Set :CFBundleVersion $(git rev-list --count HEAD)" "$SAVER/Contents/Info.plist"
fi
codesign --force --sign - "$SAVER"
codesign --force --sign - "$APP/Contents/Resources/libmrbridge.dylib"
codesign --force --sign - "$APP"
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/Spindle"))"

if [ -n "$VERSION" ]; then
    mkdir -p dist
    ZIP="dist/Spindle-$VERSION.zip"
    rm -f "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"   # ditto keeps the bundle's signature and metadata intact
    (cd dist && shasum -a 256 "Spindle-$VERSION.zip" > "Spindle-$VERSION.zip.sha256")
    echo "Packaged $ZIP"
fi
