#!/bin/sh
# Stops MenuStats and removes the app and its login item.
LABEL=local.menustats
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$HOME/Applications/MenuStats.app"
echo "MenuStats removed."
