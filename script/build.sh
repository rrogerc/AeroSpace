#!/bin/bash
# Builds AeroSpace.app into .release, signed with the certificate that has the permission for Accessibility
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
binary="$(swift build -c release --show-bin-path)/AeroSpace"
app=.release/AeroSpace.app

rm -rf .release/AeroSpace.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/"
cp App/Info.plist "$app/Contents/"
cp App/AppIcon.icns "$app/Contents/Resources/"

# The version is the commit, with a + if there's more in it than that
commit="$(git rev-parse --short HEAD)$(test -z "$(git status --porcelain)" || echo +)"
plutil -insert CFBundleShortVersionString -string "$commit" "$app/Contents/Info.plist"

codesign --force --sign aerospace-codesign-certificate "$app"
echo "Built $app, $commit"
