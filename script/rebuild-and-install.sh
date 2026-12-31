#!/bin/bash
# Builds AeroSpace, installs it, and restarts it. The windows stay where they are.
#
# `aerospace-rebuild` in ~/.local/bin is a link to this script
set -euo pipefail
cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/.."

app=/Applications/AeroSpace.app
cli=~/.local/bin/aerospace

./script/build.sh

osascript -e 'quit app "AeroSpace"'
for _ in {1..50}; do pgrep -xq AeroSpace || break; sleep 0.1; done
pkill -x AeroSpace || true # It hangs
rm -rf "$app"
ditto .release/AeroSpace.app "$app"
ln -sf "$app/Contents/MacOS/AeroSpace" "$cli"
open "$app"

echo "Waiting for AeroSpace. It may ask for the permission for Accessibility"
until version="$("$cli" version)"; do sleep 0.3; done
echo "AeroSpace $version is running"
