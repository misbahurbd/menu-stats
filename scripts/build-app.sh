#!/bin/sh
# Builds MenuStats.app into a folder: scripts/build-app.sh <folder> [--universal]
# --universal builds one app for both Apple silicon and Intel (for the DMG); without it, for this Mac only.
set -e
cd "$(dirname "$0")/.."

OUT=${1:?usage: scripts/build-app.sh <folder> [--universal]}
NAME=MenuStats
ID=io.github.misbahurbd.menustats
VERSION=$(cat VERSION)
APP="$OUT/$NAME.app"

if [ "$2" = "--universal" ]; then ARCHS="arm64 x86_64"; else ARCHS=$(uname -m); fi
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
for arch in $ARCHS; do
  xcrun swiftc -O -target "$arch-apple-macos12.0" Sources/*.swift -o "$build/$NAME-$arch"
done

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "$build/$NAME"-* -output "$APP/Contents/MacOS/$NAME"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>$ID</string>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>LSUIElement</key><true/>
  <key>NSHumanReadableCopyright</key><string>MIT License. github.com/misbahurbd/menu-stats</string>
</dict></plist>
EOF
codesign --force -s - "$APP" 2>/dev/null
echo "built $APP ($(lipo -archs "$APP/Contents/MacOS/$NAME"))"
