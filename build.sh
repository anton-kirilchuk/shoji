#!/bin/bash
# Build Shoji.app
set -e
cd "$(dirname "$0")"

APP="Shoji.app"
BID="com.limitrovvv.shoji"

# The icon is drawn from code, so there is no binary blob in the repo.
if [ ! -f Resources/Shoji.icns ]; then
  swift tools/makeicon.swift
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/Shoji.icns "$APP/Contents/Resources/Shoji.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Shoji</string>
  <key>CFBundleDisplayName</key><string>Shoji</string>
  <key>CFBundleExecutable</key><string>shoji</string>
  <key>CFBundleIdentifier</key><string>$BID</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleIconFile</key><string>Shoji</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSScreenCaptureUsageDescription</key>
  <string>To build a picture of your screen without the apps you chose to hide.</string>
</dict>
</plist>
PLIST

swiftc -O \\
  -target arm64-apple-macosx14.0 \\
  -framework Cocoa -framework ScreenCaptureKit -framework CoreMedia -framework AVFoundation \\
  src/*.swift -o "$APP/Contents/MacOS/shoji"

# Sign with your own Apple Development certificate when there is one: the code
# signature stays stable across rebuilds, so the Screen Recording permission is
# granted once and keeps working. With an ad-hoc signature macOS sees every
# rebuild as a brand-new app and asks for permission again.
IDENT=$(security find-identity -v -p codesigning \\
  | grep -m1 "Apple Development" | sed 's/.*"\\(.*\\)"/\\1/')
if [ -n "$IDENT" ]; then
  codesign --force --sign "$IDENT" --identifier "$BID" "$APP"
else
  echo "NOTE: no developer certificate found, signing ad-hoc — the Screen Recording"
  echo "      permission will have to be granted again after every rebuild."
  codesign --force --sign - --identifier "$BID" "$APP"
fi

echo "built: $(pwd)/$APP"
