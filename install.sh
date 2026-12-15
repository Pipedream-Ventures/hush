#!/bin/zsh
# Build Hush.app, sign it for local use, install to ~/Applications and launch it.
set -euo pipefail
cd "${0:A:h}"

swift build -c release 2>&1 | grep -E "error|warning: unre" || true
swift build -c release >/dev/null

app="$HOME/Applications/Hush.app"
pkill -x Hush 2>/dev/null || true
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp .build/release/Hush "$app/Contents/MacOS/Hush"
cp Info.plist "$app/Contents/Info.plist"

# A stable signing identity keeps the audio-recording permission across rebuilds.
identity=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')
codesign --force --sign "${identity:--}" "$app" 2>/dev/null || { identity=""; codesign --force --sign - "$app"; }

open "$app"
echo "Installed $app (signed: ${identity:-ad-hoc})"
