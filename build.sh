#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="$PWD/build/Waypoint.app"
mkdir -p "$app/Contents/MacOS" "$PWD/build/cache"
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$PWD/build/cache" -O Sources/*.swift -o "$app/Contents/MacOS/Waypoint"
cp Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
