#!/bin/bash
# Wrap the iPhone build of spring-headless in an unsigned app bundle, for a first
# device run. Signing and install need an Apple team, a profile and a device.
#   BUNDLE_ID=<your registered id> package-headless-app.sh [OUT_DIR]
# Makes OUT_DIR/BarHeadless.app (default $BAR_BUILD_ROOT/ios/app-dev). Never guesses the id.
set -eu
: "${BUNDLE_ID:?set BUNDLE_ID to the bundle id you registered; it is not guessed}"
. "$(dirname "$0")/env.sh"
ENG=$IOS/engine-dev
OUT=${1:-$IOS/app-dev}
APP=$OUT/BarHeadless.app
rm -rf "$APP"; mkdir -p "$APP"
cp "$ENG/spring-headless" "$APP/"
cp -R "$ENG/base" "$APP/"   # engine base content; the game, maps and demo go in the data container
cat > "$APP/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>spring-headless</string>
  <key>CFBundleName</key><string>BarHeadless</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>2026.09.03</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
  <key>MinimumOSVersion</key><string>17.0</string>
  <key>UIDeviceFamily</key><array><integer>1</integer></array>
  <key>UIRequiredDeviceCapabilities</key><array><string>arm64</string></array>
  <key>LSRequiresIPhoneOS</key><true/>
</dict>
</plist>
PLIST
plutil -lint "$APP/Info.plist"
echo "unsigned bundle: $APP"
