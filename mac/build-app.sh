#!/bin/bash
# Builds ClipRelay.app into mac/build. Needs only the Xcode Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"

# One build for each kind of Mac, in separate folders so they don't trip over each other, then joined.
swift build -c release --arch arm64
swift build -c release --triple x86_64-apple-macosx14.0 --scratch-path .build-x86

APP=build/ClipRelay.app
rm -rf "$APP" build/AppIcon.iconset
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create .build/arm64-apple-macosx/release/ClipRelay .build-x86/x86_64-apple-macosx/release/ClipRelay -output "$APP/Contents/MacOS/ClipRelay"
cp Resources/Info.plist "$APP/Contents/"

swift Tools/make-icon.swift build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

# Signed for this Mac only. macOS will ask once whether it may accept incoming connections.
codesign --force --sign - --options runtime "$APP"
# Zipped with ditto, which keeps the bundle intact for download.
ditto -c -k --keepParent "$APP" build/ClipRelay-mac.zip
echo "Built $(pwd)/$APP and build/ClipRelay-mac.zip"
