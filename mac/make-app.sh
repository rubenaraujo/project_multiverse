#!/usr/bin/env bash
# Builds Multiverse.app next to this script.
# Default (development): the app finds the Node backend by walking up from its location.
# BUNDLE_BACKEND=1: embeds the backend (src, skill, production node_modules) so the app can be moved anywhere; used by scripts/release.sh.
set -euo pipefail
cd "$(dirname "$0")"
VERSION=$(tr -d '[:space:]' < ../VERSION)
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)
swift build -c release
APP=Multiverse.app
rm -rf "$APP" && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Multiverse "$APP/Contents/MacOS/Multiverse"
cp Resources/AppIcon.icns Resources/logo-mark.png Resources/github-mark.png Resources/menu-bar-mark.png "$APP/Contents/Resources/"
if [ "${BUNDLE_BACKEND:-0}" = 1 ]; then
  B="$APP/Contents/Resources/backend"
  mkdir -p "$B"
  cp ../package.json ../package-lock.json ../VERSION "$B/"
  cp -R ../src ../skill "$B/"
  (cd "$B" && npm ci --omit=dev --no-audit --no-fund --loglevel=error)
fi
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Multiverse</string>
<key>CFBundleDisplayName</key><string>Multiverse</string>
<key>CFBundleIdentifier</key><string>com.multiverse.app</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleExecutable</key><string>Multiverse</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD</string>
<key>NSHumanReadableCopyright</key><string>Multiverse $VERSION</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
P
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $(pwd)/$APP"
