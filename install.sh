#!/bin/bash
# Builds claude-dictate and starts it now and at every login.
set -euo pipefail
cd "$(dirname "$0")"
DIR="$PWD"
LABEL="local.claude-dictate"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

swiftc -O main.swift -o claude-dictate

mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$DIR/claude-dictate</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
</dict></plist>
EOF

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"

echo "Installed. Now allow it in System Settings > Privacy & Security > Accessibility:"
echo "  remove any old claude-dictate entry, click +, add $DIR/claude-dictate, switch it on."
echo "It restarts itself within a few seconds once permission is granted."
