#!/bin/zsh
# Builds Stay Awake.app (Apple Silicon + Intel). With SIGN_IDENTITY and NOTARY_PROFILE set,
# also signs with Developer ID, notarizes, staples and zips it for sharing.
set -euo pipefail
cd "${0:A:h}"
rm -rf build && mkdir -p build
APP="build/Stay Awake.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
for arch in arm64 x86_64; do
  swiftc -O -parse-as-library -target $arch-apple-macos13.0 StayAwake.swift -o build/StayAwake-$arch
done
lipo -create build/StayAwake-arm64 build/StayAwake-x86_64 -output "$APP/Contents/MacOS/StayAwake"
cp Info.plist "$APP/Contents/Info.plist"
cp stayawake-helper.sh "$APP/Contents/Resources/stayawake-helper.sh"
swiftc -O icon.swift -o build/icon && build/icon build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
  ditto -c -k --keepParent "$APP" build/submit.zip
  xcrun notarytool submit build/submit.zip --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  spctl -a -vv "$APP"
  ditto -c -k --keepParent "$APP" "build/Stay Awake.zip"
  echo "Ready to share: $(pwd)/build/Stay Awake.zip"
else
  codesign --force --sign - "$APP"
  echo "Built (ad-hoc): $(pwd)/$APP"
fi
