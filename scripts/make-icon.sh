#!/bin/sh
# Renders Resources/AppIcon.icns from scripts/icon/main.swift.
set -e
cd "$(dirname "$0")/.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
xcrun swiftc -O scripts/icon/main.swift -o "$build/icon"
"$build/icon" "$build/AppIcon.iconset"
mkdir -p Resources
iconutil -c icns "$build/AppIcon.iconset" -o Resources/AppIcon.icns
mkdir -p docs/images
cp "$build/AppIcon.iconset/icon_128x128@2x.png" docs/images/icon.png  # for the README
echo "wrote Resources/AppIcon.icns and docs/images/icon.png"
