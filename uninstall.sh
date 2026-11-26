#!/bin/bash
# Stops claude-dictate and removes it from login.
LABEL="local.claude-dictate"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
echo "Uninstalled. You can also remove claude-dictate from System Settings > Privacy & Security > Accessibility."
