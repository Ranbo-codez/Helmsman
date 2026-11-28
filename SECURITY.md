# Security

Helmsman records the Roblox window and presses keys, so security problems matter.

**Please report security problems privately**, not as a public issue:
[report a vulnerability](https://github.com/Ranbo-codez/Helmsman/security/advisories/new).
Include what you found, how to reproduce it and which version you used.

## What Helmsman does with its permissions (macOS)

- **Screen Recording** lets it capture the Roblox window only (never the rest of the screen). Frames stay in memory;
  if "Save what it sees" is on, a small picture per second goes to `~/Library/Application Support/Helmsman/runs`.
- **Accessibility** lets it press ↑ ← → ↓, only while Roblox is the front app. It never reads or logs what you type.
- It has no network code. Settings and history stay on your Mac.

The Windows version captures the Roblox window's area of the screen and sends arrow keys with `SendInput`, only while
Roblox is the foreground window; it also has no network code.

## Downloads

Only the latest release gets fixes. Download Helmsman only from this repository's
[Releases](https://github.com/Ranbo-codez/Helmsman/releases) page; copies from anywhere else may have been changed.
Each release lists the SHA-256 of its files so you can check your download:

```bash
shasum -a 256 ~/Downloads/Helmsman.dmg
```

Releases are ad-hoc signed (macOS) or unsigned (Windows), not notarised or code-signed (that needs paid accounts).
If you'd rather not trust a prebuilt app, build it yourself from source (see the README).
