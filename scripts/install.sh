#!/bin/bash
# Hearth installer:  curl -fsSL https://raw.githubusercontent.com/Chaitaneya/hearth/main/scripts/install.sh | bash
#
# Downloads the latest Hearth.app from GitHub Releases into /Applications (or ~/Applications if
# /Applications isn't writable) and opens it. Hearth isn't notarized by Apple; downloading with curl
# avoids the browser's "can't verify the developer" prompt. Read this script before running it.
set -euo pipefail

REPO="Chaitaneya/hearth"
URL="${HEARTH_URL:-https://github.com/$REPO/releases/latest/download/Hearth.zip}"
DEST="${HEARTH_DEST:-/Applications}"

say() { printf '\033[38;5;216m🔥 %s\033[0m\n' "$1"; }
fail() { printf '\033[31m✗ %s\033[0m\n' "$1" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || fail "Hearth is a Mac app."
[ "$(uname -m)" = "arm64" ] || fail "Hearth currently needs an Apple silicon Mac (M1 or newer)."
major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$major" -ge 14 ] || fail "Hearth needs macOS 14 (Sonoma) or newer."

if [ ! -w "$DEST" ]; then DEST="$HOME/Applications"; fi
mkdir -p "$DEST"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

say "Fetching Hearth…"
curl -fsSL "$URL" -o "$tmp/Hearth.zip" || fail "Couldn't download Hearth from $URL"
ditto -x -k "$tmp/Hearth.zip" "$tmp" || fail "The download looks damaged. Try again?"
[ -d "$tmp/Hearth.app" ] || fail "The download didn't contain Hearth.app."

pkill -x Hearth 2>/dev/null || true
rm -rf "$DEST/Hearth.app"
ditto "$tmp/Hearth.app" "$DEST/Hearth.app"
say "Installed to $DEST/Hearth.app"

if [ -z "${HEARTH_NO_OPEN:-}" ]; then
  open "$DEST/Hearth.app"
  say "Lighting the fire… look for the fireplace icon in your menu bar."
fi
say "To remove it later: quit Hearth from the menu bar, then delete $DEST/Hearth.app"
