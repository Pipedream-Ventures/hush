#!/usr/bin/env bash
# Hush: see what's playing audio on your Mac and shut it up.
# From a clone:  ./install.sh
# One-liner:     curl -fsSL https://raw.githubusercontent.com/Pipedream-Ventures/hush/main/install.sh | bash
# Build scratch: HUSH_BUILD_DIR=/path/to/cache ./install.sh  (defaults to .build)
set -euo pipefail

BOLD="\033[1m"; GREEN="\033[32m"; RED="\033[31m"; CYAN="\033[36m"; RESET="\033[0m"
info() { echo -e "${CYAN}${BOLD}==>${RESET} $1"; }
ok()   { echo -e "${GREEN}${BOLD} ✓${RESET} $1"; }
fail() { echo -e "${RED}${BOLD} ✗${RESET} $1"; exit 1; }

[[ "$OSTYPE" == darwin* ]] || fail "Hush is macOS only."
command -v swift >/dev/null || fail "Needs Swift. Run: xcode-select --install"

# Work from this clone, or fetch one.
src="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)"
if [[ ! -f "$src/Package.swift" ]]; then
  src="$HOME/.hush/src"
  if [[ -d "$src/.git" ]]; then git -C "$src" pull -q
  else
    command -v git >/dev/null || fail "Needs git. Run: xcode-select --install"
    mkdir -p "$(dirname "$src")"; git clone -q https://github.com/Pipedream-Ventures/hush.git "$src"
  fi
fi
cd "$src"

build="${HUSH_BUILD_DIR:-.build}"
info "Building…"
swift build -c release --scratch-path "$build" 2>&1 | grep -E "error:" && fail "Build failed." || true
swift build -c release --scratch-path "$build" >/dev/null

app="$HOME/Applications/Hush.app"
pkill -x Hush 2>/dev/null || true
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Hush.icns "$app/Contents/Resources/"
cp "$build/release/Hush" "$app/Contents/MacOS/Hush"
cp Info.plist "$app/Contents/Info.plist"

# A stable signing identity keeps the audio permission across rebuilds. Ad hoc if the keychain is locked (SSH).
identity=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')
codesign --force --sign "${identity:--}" "$app" 2>/dev/null || { identity=""; codesign --force --sign - "$app"; }
ok "Installed $app (${identity:-ad hoc})"

bin=/usr/local/bin; [[ -w "$bin" ]] || { bin="$HOME/.local/bin"; mkdir -p "$bin"; }
ln -sf "$app/Contents/MacOS/Hush" "$bin/hush"
ok "CLI: $bin/hush"

open "$app"
ok "Hush is in your menu bar. Try: hush ls"
