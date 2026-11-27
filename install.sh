#!/bin/sh
# Builds MenuStats on this Mac, installs it to ~/Applications and starts it now and at every login.
# Run it again to update after a git pull or a change under Sources/.
set -e
cd "$(dirname "$0")"

LABEL=io.github.misbahurbd.menustats
APP="$HOME/Applications/MenuStats.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"

if ! xcrun -f swiftc >/dev/null 2>&1; then
  echo "MenuStats needs Apple's command line tools. Run this, then run ./install.sh again:"
  echo "  xcode-select --install"
  exit 1
fi

echo "Building MenuStats (about a minute)..."
mkdir -p "$HOME/Applications"
scripts/build-app.sh "$HOME/Applications" >/dev/null

# Stop any running copy (including one from before the login item was renamed), so the new one starts.
for old in "$LABEL" local.menustats; do
  launchctl bootout "$DOMAIN/$old" 2>/dev/null || true
done
rm -f "$HOME/Library/LaunchAgents/local.menustats.plist"
pkill -x MenuStats 2>/dev/null || true
for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x MenuStats >/dev/null || break; sleep 0.5; done
# A copy installed from the DMG would be a second MenuStats; this build replaces it.
if [ -w /Applications/MenuStats.app ]; then rm -rf /Applications/MenuStats.app; fi

mkdir -p "$(dirname "$PLIST")"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/MenuStats</string></array>
  <key>RunAtLoad</key><true/>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
</dict></plist>
EOF
launchctl bootstrap "$DOMAIN" "$PLIST"

echo "Installed. MenuStats is at the right of your menu bar: hover it for details, click to keep it open."
echo "To remove it: ./uninstall.sh"
