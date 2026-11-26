# claude-dictate

Use the Claude desktop app's dictation in any app on macOS.

![Hold right Command, speak, release: the text is pasted into the field you were typing in](docs/demo.gif)

<sub>Illustration of the flow, not a screen recording.</sub>

Claude's Quick Entry dictation only fills Claude's own input box. This helper turns it into system-wide hold-to-talk: **hold Right Command, speak, release**, and the text is pasted into the text field you're in (Slack, email, anything). If no text field is focused, the text is copied to the clipboard instead (you hear a Pop).

## How to use

**Hold-to-talk**
1. Click into any text field.
2. Hold **Right ⌘**. After about 0.3 s Claude's dictation opens.
3. Speak, then release. The text is pasted as soon as Claude has finished it, usually within a second.

A short tap of Right ⌘, or using it in a shortcut like ⌘C, does nothing extra.

**Manual**: if you dictated into Quick Entry yourself, press **⌃⌥V** (Control + Option + V) to copy the text, close Quick Entry and paste it into the app you came from.

## Requirements

- macOS with the Claude desktop app and the Xcode Command Line Tools (`xcode-select --install`).
- In Claude → Settings → Desktop app, set the Quick Entry dictation shortcut to **Caps Lock**. The helper starts and stops dictation by switching Caps Lock on and off (your Caps Lock light flickers; that's expected).

## Install

```bash
git clone https://github.com/georg-n8n/claude-dictate.git
cd claude-dictate
./install.sh
```

Then give it Accessibility permission (it needs it to see key presses, read the focused window and send keystrokes): System Settings → Privacy & Security → Accessibility → **+** → add `claude-dictate` from the cloned folder and switch it on. The helper notices the permission and restarts itself within a few seconds.

To remove it: `./uninstall.sh`.

## Settings

Optional `~/.config/claude-dictate.json`, read on every press, so changes need no rebuild:

```json
{
  "holdKeyCode": 54,
  "holdMs": 300,
  "capsMode": "state",
  "stopDelayMs": 150,
  "maxWaitMs": 8000,
  "stableMs": 300,
  "pollMs": 150
}
```

- `holdKeyCode`: the key to hold. 54 Right Command, 61 Right Option, 63 Fn.
- `holdMs`: how long to hold before dictation starts.
- `stopDelayMs`: how long it keeps listening after you release.
- `stableMs`: Claude keeps polishing the transcript for a moment after you stop (punctuation, corrected words). The helper waits until the text has not changed for this long. Raise it (e.g. 600) if you sometimes get the rougher first version; lower it if it feels slow.
- `pollMs`: how often it re-reads the text while waiting.
- `maxWaitMs`: upper limit for that wait.
- `capsMode`: `state` switches the real Caps Lock state (default). `single` / `double` send simulated key events instead.

## How it works

- Runs in the background as a LaunchAgent and listens for the hold key.
- On hold: notes whether the focused element in the front app is a text field, then switches Caps Lock on, which starts Claude's Quick Entry dictation.
- On release: switches Caps Lock off (stops dictation), copies the Quick Entry text (⌘A ⌘C) every `pollMs` until it stops changing, then presses Escape until Quick Entry closes (usually twice). It then pastes into the original app, or leaves the text on the clipboard.
- Only sends keys to Quick Entry when it is the focused window (accessibility subrole `AXSystemDialog`), so it never sends Escape to Claude's main window.
- Logs every step to `~/Library/Logs/claude-dictate.log`.

## Caveats

- Unofficial and not affiliated with Anthropic. It uses only the Claude app's normal interface, but depends on how Quick Entry looks to macOS, so an app update can break it. The log shows what it saw.
- Every rebuild changes the binary's signature and macOS silently drops the Accessibility permission. Switching the toggle off and on does not fix it: remove the entry with **−** and add it again with **+**.
- Detecting "is a text field focused" can be patchy in some apps; when unsure it copies instead of pasting.

## License

MIT
