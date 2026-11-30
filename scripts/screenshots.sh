#!/bin/sh
# Renders the README images in docs/images from the app's own drawing code.
set -e
cd "$(dirname "$0")/.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
xcrun swiftc -O Sources/Model.swift Sources/MenuBarImage.swift Sources/StatsView.swift Sources/SettingsView.swift Sources/PanelWindow.swift scripts/screenshots/main.swift -o "$build/screenshots"
"$build/screenshots" docs/images
