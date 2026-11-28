# Contributing to Helmsman

Bug reports and ideas are welcome as [issues](https://github.com/Ranbo-codez/Helmsman/issues) — especially from
anyone who tries the **experimental Windows version** (please include your run log from `%APPDATA%\Helmsman\runs`).
Pull requests are limited to collaborators.

## Code map (macOS app, Swift)

| File | What it does |
| --- | --- |
| `Sources/Vision.swift` | Reads the game picture: water model, horizon, obstacles, our boat, danger level, Ship bar, heading planner |
| `Sources/Pilot.swift` | The decision each frame: dodge, turn back, outrun, unstick, level-6 / patrol, sea events, run logs |
| `Sources/OCR.swift` | Reads the area banner and name tags (Apple Vision) |
| `Sources/SeaEvents.swift` | The sea-event list and the per-event choices |
| `Sources/Keys.swift` | Arrow key presses (only while Roblox is in front) and mouse take-over |
| `Sources/Capture.swift` | ScreenCaptureKit capture of the Roblox window only |
| `Sources/Model.swift`, `Views.swift`, `Settings.swift`, `Activity.swift` | The window (SwiftUI), settings, voice, alarm, activity history |
| `Sources/App.swift` | App shell: menus, menu bar icon, ⌃⌥H, snapshots |
| `windows/helmsman/` | The experimental Windows port (Python): `vision.py`, `pilot.py`, `platform_win.py`, `ocr_win.py`, `app.py` |

## Developer tools

```bash
tools/launch.sh [--keytest | --autostart --duration 120]   # rebuild, reinstall, relaunch
build/Helmsman.app/Contents/MacOS/Helmsman --analyze out/ shots/*.png   # vision on your own screenshots
build/Helmsman.app/Contents/MacOS/Helmsman --snapshot docs/status.png --tab status --fake-sailing --dark
cd windows && python -m helmsman --analyze ../shots/*.png             # same vision, Python port
```

`--snapshot` renders the window off-screen with made-up sample data: it never shows a window, never takes focus and
saves nothing. SwiftUI's `@State` is a macro in current SDKs and the Command Line Tools don't ship its plugin, so view
state lives in `AppModel`.

## Ground rules

- Keystrokes and screen reading only: never read, change or inject into Roblox's files, memory or network traffic.
- Keys only while Roblox is the front app; any mouse touch hands control back.
- Don't commit screenshots of your own game (they show your username, stats and other players' chat) — the
  `samples/` folder is git-ignored for that reason.
