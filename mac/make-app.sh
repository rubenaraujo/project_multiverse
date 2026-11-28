#!/usr/bin/env bash
# Builds Multiverse.app next to this script. The app finds the Node backend by walking up from its location.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP=Multiverse.app
rm -rf "$APP" && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Multiverse "$APP/Contents/MacOS/Multiverse"
cp Resources/AppIcon.icns Resources/logo-mark.png Resources/github-mark.png "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Multiverse</string>
<key>CFBundleDisplayName</key><string>Multiverse</string>
<key>CFBundleIdentifier</key><string>local.pr-review</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleExecutable</key><string>Multiverse</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
P
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $(pwd)/$APP"
