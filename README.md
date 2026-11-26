# claude-dictate

Use the Claude desktop app's dictation in any app on macOS.

Claude's Quick Entry dictation only fills Claude's own input box. This small helper adds one hotkey: after you dictate, press **Control + Option + V** and it copies the text, closes Quick Entry without sending it, and pastes it into the app you were typing in (Slack, email, anything). The text also stays on your clipboard.

## How to use

1. In any app, start Claude's Quick Entry dictation with your voice shortcut (Claude → Settings → Desktop app) and speak.
2. When the text is in the Quick Entry box, press **⌃⌥V**.

Pressing ⌃⌥V anywhere else just beeps and does nothing.

## Install

Needs macOS with the Claude desktop app and the Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/georg-n8n/claude-dictate.git
cd claude-dictate
./install.sh
```

Then give it Accessibility permission (it needs it to read the focused window and send keystrokes): System Settings → Privacy & Security → Accessibility → **+** → add `claude-dictate` from the cloned folder and switch it on. Restart it once:

```bash
launchctl kickstart -k gui/$(id -u)/local.claude-dictate
```

To remove it: `./uninstall.sh`.

## How it works

- Registers a global hotkey (⌃⌥V) and runs in the background as a LaunchAgent.
- Only acts when the focused window belongs to Claude and is the Quick Entry overlay (accessibility subrole `AXSystemDialog`), so it never sends Escape to Claude's main window.
- Sends ⌘A ⌘C, checks the clipboard actually changed, sends Escape, re-activates the app you came from and sends ⌘V.
- Logs each press to `~/Library/Logs/claude-dictate.log`.

## Caveats

- Unofficial and not affiliated with Anthropic. It depends on how the Claude app's Quick Entry window looks to macOS, so an app update can break it. The log shows what it saw.
- Every rebuild changes the binary's signature and macOS silently drops the Accessibility permission. Switching the toggle off and on does not fix it: remove the entry with **−**, add it again with **+**, then restart the helper.
- To change the hotkey, edit `RegisterEventHotKey` at the bottom of `main.swift` and run `./install.sh` again.

## License

MIT
