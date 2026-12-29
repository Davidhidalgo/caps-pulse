#!/bin/sh
set -eu
cd "$(dirname "$0")"
minimum=$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' Info.plist)
app="build/Caps Pulse.app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
swiftc -O -target "arm64-apple-macos$minimum" Sources/*.swift -o "$app/Contents/MacOS/CapsPulse"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto -c -k --sequesterRsrc --keepParent "$app" "build/Caps-Pulse-macOS$minimum-arm64.zip"
