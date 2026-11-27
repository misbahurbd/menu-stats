#!/bin/sh
# Stops MenuStats and removes the app (from either Applications folder) and its login item.
for label in io.github.misbahurbd.menustats local.menustats; do
  launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
  rm -f "$HOME/Library/LaunchAgents/$label.plist"
done
pkill -x MenuStats 2>/dev/null || true
rm -rf "$HOME/Applications/MenuStats.app"
[ -w /Applications/MenuStats.app ] && rm -rf /Applications/MenuStats.app
defaults delete io.github.misbahurbd.menustats 2>/dev/null || true
echo "MenuStats removed."
