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
# (a Terminal running under Rosetta says x86_64 even on Apple silicon, so ask the hardware)
[ "$(uname -m)" = "arm64" ] || [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = "1" ] \
  || fail "Hearth currently needs an Apple silicon Mac (M1 or newer)."
major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$major" -ge 14 ] || fail "Hearth needs macOS 14 (Sonoma) or newer."

if [ ! -w "$DEST" ]; then DEST="$HOME/Applications"; fi
mkdir -p "$DEST"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

say "Fetching Hearth…"
/usr/bin/curl -fsSL "$URL" -o "$tmp/Hearth.zip" \
  || fail "Couldn't download Hearth from $URL. Check your internet connection and try again in a minute."
ditto -x -k "$tmp/Hearth.zip" "$tmp" || fail "The download looks damaged. Try again?"
[ -d "$tmp/Hearth.app" ] || fail "The download didn't contain Hearth.app."

pkill -x Hearth 2>/dev/null || true
# wait for the old Hearth to finish quitting, or opening the new one may just wake the one that's closing
for _ in $(seq 1 25); do pgrep -x Hearth >/dev/null 2>&1 || break; sleep 0.2; done
if ! rm -rf "$DEST/Hearth.app" 2>/dev/null; then     # an old copy someone else installed: use your own Applications
  DEST="$HOME/Applications"; mkdir -p "$DEST"; rm -rf "$DEST/Hearth.app"
fi
ditto "$tmp/Hearth.app" "$DEST/Hearth.app"
say "Installed to $DEST/Hearth.app"

if [ -z "${HEARTH_NO_OPEN:-}" ]; then
  open "$DEST/Hearth.app"
  # make sure it's really running (once more if the first open landed on the old one)
  for _ in $(seq 1 15); do pgrep -x Hearth >/dev/null 2>&1 && break; sleep 0.2; done
  pgrep -x Hearth >/dev/null 2>&1 || { sleep 1; open "$DEST/Hearth.app"; }
  say "Lighting the fire… look for the fireplace icon in your menu bar."
fi
say "To remove it later: quit Hearth from the menu bar, then delete $DEST/Hearth.app"
