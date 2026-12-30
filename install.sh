#!/bin/bash
# Installs the latest version of Caps Pulse, or updates it. Run it with:
# curl -fsSL https://raw.githubusercontent.com/ilyamiskov/caps-pulse/main/install.sh | bash
set -euo pipefail

fail() { echo "Caps Pulse was not installed: $1" >&2; exit 1; }

cleanup() {
  if [ -d "$work/disk/Caps Pulse.app" ]; then
    hdiutil detach "$work/disk" -quiet 2>/dev/null || true
  fi
  rm -rf "$work" 2>/dev/null || true
}

# Everything is in one function, so a download that breaks off runs nothing.
main() {
  [ "$(uname -s)" = Darwin ] || fail "it only works on a Mac."
  [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = 1 ] || fail "it needs a Mac with Apple silicon."
  [ -w /Applications ] || fail "this account can't change the Applications folder."

  local target="/Applications/Caps Pulse.app" id="local.caps-pulse" updating=no
  [ -d "$target" ] && updating=yes
  work=$(mktemp -d)
  trap cleanup EXIT

  echo "Downloading Caps Pulse…"
  curl -fL --progress-bar -o "$work/Caps-Pulse.dmg" \
    "https://github.com/ilyamiskov/caps-pulse/releases/latest/download/Caps-Pulse.dmg" \
    || fail "the download didn't work. Check your internet connection."

  mkdir "$work/disk"
  hdiutil attach "$work/Caps-Pulse.dmg" -nobrowse -readonly -quiet -mountpoint "$work/disk" 2>/dev/null \
    || fail "the download could not be opened."
  local app="$work/disk/Caps Pulse.app"
  [ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist" 2>/dev/null)" = "$id" ] \
    && codesign --verify --strict "$app" 2>/dev/null || fail "the download is damaged."

  # Follow the minimum of the release actually downloaded.
  local minimum
  minimum=$(plutil -extract LSMinimumSystemVersion raw "$app/Contents/Info.plist") \
    || fail "the download has no minimum macOS version."
  awk -v current="$(sw_vers -productVersion)" -v required="$minimum" 'BEGIN {
    split(current, have, "[.]"); split(required, need, "[.]")
    for (i = 1; i <= 3; i++)
      if (have[i]+0 != need[i]+0) exit (have[i]+0 < need[i]+0)
  }' || fail "this release needs macOS $minimum or later."

  # Copied next to the old version first, so a failed copy leaves that in place.
  local fresh="/Applications/.Caps Pulse.new.app"
  rm -rf "$fresh"
  ditto "$app" "$fresh" || { rm -rf "$fresh"; fail "the app could not be copied."; }
  pkill -x CapsPulse && sleep 1.5 || true
  rm -rf "$target" || fail "the old version could not be replaced."
  mv "$fresh" "$target" || fail "the app could not be put in Applications."
  # To macOS a new version is a new app, and the old permission would get in the way.
  [ "$updating" = no ] || tccutil reset Accessibility "$id" >/dev/null 2>&1 || true

  echo "Installed Caps Pulse $(plutil -extract CFBundleShortVersionString raw "$target/Contents/Info.plist")."
  open "$target"
  echo "Click the key icon in the menu bar, then Connect next to Claude or ChatGPT."
}

work=""
main
