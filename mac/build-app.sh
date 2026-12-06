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

# Signing. With a Developer ID certificate, set CLIPRELAY_SIGN_ID to its name ("Developer ID Application: …") and
# CLIPRELAY_NOTARY_PROFILE to a profile saved with `xcrun notarytool store-credentials`: the app is then signed,
# notarized by Apple and stapled, so it opens without any warning. Without them it's signed for this Mac only.
SIGN_ID="${CLIPRELAY_SIGN_ID:--}"
if [ "$SIGN_ID" = "-" ]; then
  codesign --force --sign - --options runtime "$APP"
else
  codesign --force --sign "$SIGN_ID" --options runtime --timestamp "$APP"
fi
codesign --verify --strict "$APP"

# Zipped with ditto, which keeps the bundle intact for download, leaving out Finder's extra attributes.
zipit() { rm -f build/ClipRelay-mac.zip; ditto -c -k --norsrc --noextattr --keepParent "$APP" build/ClipRelay-mac.zip; }
zipit
if [ "$SIGN_ID" != "-" ] && [ -n "${CLIPRELAY_NOTARY_PROFILE:-}" ]; then
  xcrun notarytool submit build/ClipRelay-mac.zip --keychain-profile "$CLIPRELAY_NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  zipit
fi

# Signed for the app's updater, which only installs zips signed with this key (see Tools/sign-update.swift).
if [ -f "$HOME/.config/cliprelay/update.key" ]; then
  swift Tools/sign-update.swift build/ClipRelay-mac.zip
else
  echo "No update key: the zip isn't signed for the updater." >&2
fi
echo "Built $(pwd)/$APP and build/ClipRelay-mac.zip"
