#!/usr/bin/env bash
# Builds a self-contained Multiverse.app and packs it into dist/Multiverse-<version>.dmg.
# Usage: ./scripts/release.sh            (uses ./VERSION)
#        ./scripts/release.sh --tag      (also creates the git tag v<version>; the tree must be clean)
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(tr -d '[:space:]' < VERSION)
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "VERSION must look like 1.2.3 (got '$VERSION')"; exit 1; }
[ "$(uname -m)" = arm64 ] || echo "note: building on $(uname -m); the DMG will only run on this architecture"

if [ "${1:-}" = "--tag" ] && [ -n "$(git status --porcelain)" ]; then echo "Commit your changes before tagging"; exit 1; fi

npm ci --no-audit --no-fund --loglevel=error
npm run typecheck
npm test
BUNDLE_BACKEND=1 ./mac/make-app.sh

DMG="dist/Multiverse-$VERSION.dmg"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R mac/Multiverse.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
mkdir -p dist && rm -f "$DMG"
hdiutil create -volname "Multiverse $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
(cd dist && shasum -a 256 "Multiverse-$VERSION.dmg" > "Multiverse-$VERSION.dmg.sha256")
echo "Built $DMG ($(du -h "$DMG" | cut -f1))"

if [ "${1:-}" = "--tag" ]; then git tag -a "v$VERSION" -m "Multiverse $VERSION" && echo "Tagged v$VERSION"; fi
