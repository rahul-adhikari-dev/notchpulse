#!/usr/bin/env bash
# Builds NotchPulse.app, signs it, and packages a DMG + ZIP into ./dist
#
#   ./scripts/build.sh                                   # native build (your Mac's chip), ad-hoc signed
#   SIGN_ID="Developer ID Application: Your Name (TEAMID)" \
#   BUNDLE_ID="io.github.rahul-adhikari-dev.notchpulse" VERSION=1.0.0 ./scripts/build.sh
#
# Every Mac with a notch is Apple silicon, so a native arm64 build covers them all.
# A universal binary (ARCHS="arm64 x86_64") needs full Xcode, because SwiftPM uses xcbuild for that.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="NotchPulse"
VERSION="${VERSION:-0.1.0}"
BUNDLE_ID="${BUNDLE_ID:-io.github.rahul-adhikari-dev.notchpulse}"
SIGN_ID="${SIGN_ID:--}"            # "-" means ad-hoc signing
DIST="dist"

ARCH_FLAGS=""
for a in ${ARCHS:-}; do ARCH_FLAGS="$ARCH_FLAGS --arch $a"; done

rm -rf "$DIST"
mkdir -p "$DIST"

echo "==> Building (${ARCHS:-native})"
swift build -c release $ARCH_FLAGS
BIN_DIR="$(swift build -c release $ARCH_FLAGS --show-bin-path)"

APP_DIR="$DIST/$APP.app"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_DIR/$APP" "$APP_DIR/Contents/MacOS/$APP"

if [ -f Resources/AppIcon.icns ]; then
  cp Resources/AppIcon.icns "$APP_DIR/Contents/Resources/AppIcon.icns"
fi

cat > "$APP_DIR/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>               <string>$APP</string>
  <key>CFBundleDisplayName</key>        <string>$APP</string>
  <key>CFBundleIdentifier</key>         <string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key>         <string>$APP</string>
  <key>CFBundleIconFile</key>           <string>AppIcon</string>
  <key>CFBundlePackageType</key>        <string>APPL</string>
  <key>CFBundleShortVersionString</key> <string>$VERSION</string>
  <key>CFBundleVersion</key>            <string>$VERSION</string>
  <key>LSMinimumSystemVersion</key>     <string>13.0</string>
  <key>LSUIElement</key>                <true/>
  <key>NSHighResolutionCapable</key>    <true/>
  <key>LSApplicationCategoryType</key>  <string>public.app-category.utilities</string>
  <key>NSAppleEventsUsageDescription</key>
  <string>NotchPulse controls Spotify or Music playback and switches dark mode from Quick toggles.</string>
  <key>NSCalendarsUsageDescription</key>
  <string>NotchPulse shows your next meeting in the notch, with a Join button.</string>
  <key>NSCalendarsFullAccessUsageDescription</key>
  <string>NotchPulse shows your next meeting in the notch, with a Join button.</string>
  <key>NSBluetoothAlwaysUsageDescription</key>
  <string>NotchPulse shows a Bluetooth device, like AirPods, and its battery when it connects.</string>
</dict>
</plist>
EOF

echo "==> Signing ($SIGN_ID)"
if [ "$SIGN_ID" = "-" ]; then
  # Ad-hoc builds would otherwise be identified by a hash of this exact build, so macOS would treat every
  # update as a new app and Calendar / Automation / Bluetooth permissions would silently stop working.
  # Pinning the requirement to the bundle ID keeps those permissions across updates.
  codesign --force --deep --sign - \
    -r="designated => identifier \"$BUNDLE_ID\"" "$APP_DIR"
else
  # Hardened runtime + secure timestamp are both required for notarization.
  # The Apple Events entitlement lets the hardened runtime send play/pause to Spotify and Music.
  codesign --force --deep --options runtime --timestamp \
    --entitlements Resources/NotchPulse.entitlements --sign "$SIGN_ID" "$APP_DIR"
fi
codesign --verify --deep --strict "$APP_DIR"

echo "==> Packaging"
ditto -c -k --keepParent "$APP_DIR" "$DIST/$APP-$VERSION.zip"

STAGE="$DIST/dmg-stage"
mkdir -p "$STAGE"
cp -R "$APP_DIR" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "$APP" -srcfolder "$STAGE" -ov -format UDZO "$DIST/$APP-$VERSION.dmg" >/dev/null
rm -rf "$STAGE"

if [ "$SIGN_ID" != "-" ]; then
  codesign --force --timestamp --sign "$SIGN_ID" "$DIST/$APP-$VERSION.dmg"
fi

echo
echo "Done:"
ls -1 "$DIST"
echo
if [ "$SIGN_ID" = "-" ]; then
  echo "Ad-hoc signed: fine on your own Mac, but other people will hit Gatekeeper warnings."
  echo "See README > Distribution for Developer ID signing + notarization."
else
  echo "Next: ./scripts/notarize.sh $DIST/$APP-$VERSION.dmg"
fi
