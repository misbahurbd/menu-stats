#!/bin/sh
# Builds MenuStats on this Mac and starts it now and at every login.
# Run it again to update after a git pull or a change under Sources/.
set -e
cd "$(dirname "$0")"

NAME=MenuStats
LABEL=local.menustats
APP="$HOME/Applications/$NAME.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"

if ! xcrun -f swiftc >/dev/null 2>&1; then
  echo "MenuStats needs Apple's command line tools. Run this, then run ./install.sh again:"
  echo "  xcode-select --install"
  exit 1
fi

echo "Building $NAME (about a minute)..."
mkdir -p "$APP/Contents/MacOS"
xcrun swiftc -O -target "$(uname -m)-apple-macos12.0" Sources/*.swift -o "$APP/Contents/MacOS/$NAME"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>$LABEL</string>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
EOF
codesign --force -s - "$APP" 2>/dev/null

# Replace a running copy, then start at login and now.
launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
mkdir -p "$(dirname "$PLIST")"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/$NAME</string></array>
  <key>RunAtLoad</key><true/>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
</dict></plist>
EOF
launchctl bootstrap "$DOMAIN" "$PLIST"

echo "Installed. MenuStats is at the right of your menu bar: hover it for details, click to keep it open."
echo "To remove it: ./uninstall.sh"
