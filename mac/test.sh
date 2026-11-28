#!/bin/bash
# Runs the Swift tests. With only the Command Line Tools (no Xcode) SwiftPM does not find
# the Testing framework by itself, so its location is passed explicitly.
set -e
cd "$(dirname "$0")"
DEV="$(xcode-select -p)"
if [ -d "$DEV/Library/Developer/Frameworks/Testing.framework" ]; then
  F="$DEV/Library/Developer/Frameworks"
  L="$DEV/Library/Developer/usr/lib"
  exec swift test -Xswiftc -F"$F" -Xlinker -F"$F" -Xlinker -rpath -Xlinker "$F" -Xlinker -rpath -Xlinker "$L" "$@"
fi
exec swift test "$@"
