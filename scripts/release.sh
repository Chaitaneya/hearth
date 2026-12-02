#!/bin/zsh
# Builds Hearth.app and packs it as dist/Hearth.zip, ready to upload to a GitHub Release.
# Upload the zip as an asset named exactly "Hearth.zip" so the install script's
# ".../releases/latest/download/Hearth.zip" link always points at the newest version.
set -e
cd "$(dirname "$0")/.."
./build.sh
mkdir -p dist
rm -f dist/Hearth.zip
ditto -c -k --keepParent Hearth.app dist/Hearth.zip
echo "Packed $(pwd)/dist/Hearth.zip ($(du -h dist/Hearth.zip | cut -f1))"
shasum -a 256 dist/Hearth.zip
