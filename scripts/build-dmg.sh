#!/bin/sh
# Builds dist/MenuStats-<version>.dmg: a universal app, a link to Applications, and install notes.
set -e
cd "$(dirname "$0")/.."

VERSION=$(cat VERSION)
DMG="dist/MenuStats-$VERSION.dmg"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

scripts/build-app.sh "$stage" --universal
ln -s /Applications "$stage/Applications"
cat > "$stage/How to install.txt" <<'EOF'
1. Drag MenuStats into the Applications folder.
2. Open MenuStats from Applications. It appears at the right of your menu bar
   and opens at every login (you can turn that off in its Settings: hover
   or click MenuStats, then click the gear).

If macOS says MenuStats "can't be opened" or "Apple could not verify" it:
MenuStats is free and open source, so it isn't signed with a paid Apple
developer account. To open it once:

  - Open System Settings > Privacy & Security, scroll down, and click
    "Open Anyway" next to MenuStats. Then open it again.

  - Or run this in Terminal:
      xattr -dr com.apple.quarantine /Applications/MenuStats.app

Source and help: https://github.com/misbahurbd/menu-stats
EOF

mkdir -p dist
rm -f "$DMG"
hdiutil create -quiet -volname "MenuStats $VERSION" -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$DMG"
echo "wrote $DMG ($(du -h "$DMG" | cut -f1))"
