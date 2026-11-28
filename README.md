<p align="center"><img src="docs/icon.png" width="128" alt="Helmsman icon"></p>

<h1 align="center">Helmsman</h1>

<p align="center"><b>A lazy way to sail your Blox Fruits boat without touching it.</b><br>
Helmsman holds the arrow keys for you: it keeps a straight course, steers round rocks, stays out in danger level 6,
and stops and sounds an alarm when Prehistoric Island (or any sea event you pick) appears.</p>

<p align="center">
  <a href="https://github.com/Ranbo-codez/Helmsman/releases/latest/download/Helmsman.dmg"><b>⬇ Download for macOS (Helmsman.dmg)</b></a> · macOS 14+ · Apple silicon &amp; Intel
</p>

<p align="center">
  <a href="https://github.com/Ranbo-codez/Helmsman/releases/latest/download/Helmsman-Windows-EXPERIMENTAL-untested.zip">Windows: experimental beta</a> —
  <b>⚠️ never tested on Windows, no guarantees</b> (<a href="#windows-experimental-beta--untested">read this first</a>)
</p>

<p align="center">
  <img src="docs/status.png" width="420" alt="Helmsman sailing">
  <img src="docs/activity.png" width="420" alt="Activity: why it stopped">
</p>

## What it is — and isn't

Sailing out to danger level 6 and waiting for Prehistoric Island means holding ↑ for a long time and nudging round
rocks. Helmsman does exactly that for you, the way you would:

- It **looks** at the Roblox window (a screen recording of that one window) to see rocks, the danger level and the
  name banner at the top of the screen.
- It **presses** only ↑ ← → ↓, as ordinary key presses — the same ones your keyboard sends — and only while Roblox is the
  front app.
- It **never** opens, reads, edits or deletes any Roblox file, and never touches the game's memory or code. No
  injection, no exploits, no speed or teleport tricks: the boat goes exactly as fast as it would if you held the keys
  yourself.

**About Roblox's rules:** Helmsman doesn't hack, modify or read the game. It only presses the arrow keys like a
keyboard, so there's nothing for anti-cheat to detect, and it gives you no advantage over another player holding the
same keys. Roblox's rules don't mention key-pressing helpers like this either way, though, so we can't promise
anything on Roblox's behalf. Use it at your own discretion.

## Features

- **Straight by default.** Whatever way the boat points when you start (or hand back control) is "straight".
- **Dodges rocks early** and to the clearer side, then turns back onto the original heading once the rock is out of
  the way.
- **Stays in danger level 6**, where Prehistoric Island has the best odds: if the danger level drops, it turns round.
- **Patrol mode:** instead of sailing out forever, it patrols near the edge of level 6 (e.g. near Tiki Outpost). It
  sails out a set number of minutes past the edge, comes back, and goes out again.
- **Sea events:** choose per event **Stop here** (targets — as many as you like), **Steer away**, **Drive past** or
  **Hold still**. Terrorshark defaults to Hold still: you can't outrun it, so it lets go and carries on once you're
  back in a boat.
- **Target alarm:** speaks "Prehistoric Island found", rings the sound you choose until you move the mouse, can show a
  notification, and bounces the Dock icon.
- **Activity history:** every start, stop, pause and turn, with the reason ("Holding still — Terrorshark appeared",
  "Paused — you touched the mouse", "Prehistoric Island found — boat stopped"), kept between launches.
- **Voice:** optionally says why it stopped or paused.
- **You're always in charge:** touch the mouse to take over (it lets go of every key), and it carries on a few seconds
  after you stop. **⌃⌥H** starts or stops it from anywhere, even inside Roblox.

<p align="center">
  <img src="docs/settings.png" width="420" alt="Settings: course and patrol">
  <img src="docs/events.png" width="420" alt="Sea events">
</p>

## Install (macOS)

1. [Download Helmsman.dmg](https://github.com/Ranbo-codez/Helmsman/releases/latest/download/Helmsman.dmg), open it and
   drag **Helmsman** to **Applications**.
2. Open it. Helmsman isn't notarised by Apple (that needs a paid developer account), so the first time macOS says it
   can't verify it: open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
   (Or run `xattr -dr com.apple.quarantine /Applications/Helmsman.app` once.)
3. On the **Status** page, click **Allow Screen Recording** and **Allow Arrow Keys** and turn Helmsman on in each System
   Settings page, then click **Reopen Helmsman**. The card disappears once both are on.

Prefer not to run a downloaded app? [Build it yourself](#build-it-yourself) in about a minute.

## Using it

1. Blox Fruits (Third Sea) in **fullscreen**, chat **closed**, camera zoomed out a little. Keep the in-game menu showing
   if you can: Helmsman reads the compass (danger level) and the Ship health bar (in a boat) from it.
2. Sit in your boat, pointed away from land.
3. Press **Start** (or ⌃⌥H). It switches to Roblox and drives.

The window has four pages: **Status** (what it's doing and why, danger level, course, this run's numbers),
**Activity**, **Sea Events** and **Settings** (voice, alarm, course/patrol, driving, recording, menu bar icon).
With the menu bar icon on, closing the window keeps it sailing.

## How it steers

- It keeps its heading by counting how long it held ← and →, because the game camera lags the boat by a second or
  two (steering straight from the picture makes boats circle).
- **Obstacle ahead:** it picks the clearer side, preferring the one that leads back toward the original heading, and
  turns in short pulses so the camera can catch up.
- **Back on course:** it waits until the rock it dodged is out of the way back, then turns back as far as it dodged.
- **Something follows it** (a creature on the bow): it stops turning and outruns it.
- **Stuck:** it reverses straight back, then turns.

## Windows (experimental beta — untested)

> [!WARNING]
> **The Windows version has never been tested on Windows.** It's a port of the macOS app's vision and steering to
> Python, built automatically. Before each build it passes a self-test on a Windows machine: its vision on a made-up
> picture, its steering logic, its sea-event matching, and Windows' text recognition reading a made-up
> "&lt;Prehistoric Island&gt;" banner. **It has never seen or steered a real Blox Fruits boat on Windows.**
>
> It may not work at all, may steer badly, crash, miss Prehistoric Island, or press arrow keys when you don't expect it.
> **There is no guarantee of how well it will work on Windows.** Watch it closely, and press Stop or Ctrl+Alt+H if
> anything looks wrong. Bug reports are very welcome.

[Download Helmsman-Windows-EXPERIMENTAL-untested.zip](https://github.com/Ranbo-codez/Helmsman/releases/latest/download/Helmsman-Windows-EXPERIMENTAL-untested.zip),
unzip it, read `READ-ME-FIRST.txt`, and run `Helmsman.exe`. It isn't code-signed, so SmartScreen may warn about an
unknown publisher: **More info → Run anyway**. Same rules as the Mac app: it only looks at the Roblox window and presses
arrow keys while Roblox is in front. Its settings, history and run logs live in `%APPDATA%\Helmsman`. It doesn't save
pictures of what it sees and has no menu bar/tray icon yet.

## Limitations

- Made for Blox Fruits' **Third Sea** at the HUD layout it had in November 2026; a big UI change in the game could
  confuse it.
- Sea-event names confirmed in game: Prehistoric Island, Terrorshark, Sea Beast, Rumbling Waters, Rough Sea. The others
  come from the Blox Fruits Wiki and are marked "Not seen yet".
- Distances for patrol mode are counted in sailing time, so they're approximate.
- With the in-game menu hidden it can't read the danger level, and goes by your boat's hull to know you're aboard.
- It can't save you from a Terrorshark or a Sea Beast that's already on top of the boat.

## Build it yourself

macOS — only Apple's Command Line Tools (`xcode-select --install`), no Xcode project, no dependencies:

```bash
./build.sh            # build/Helmsman.app
./build.sh --install  # also copy to /Applications and open it
./build.sh --dmg      # universal build packaged as build/Helmsman.dmg
```

Windows — Python 3.12:

```bash
cd windows
pip install -r requirements.txt
python -m helmsman --selftest
python -m helmsman
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for the code map and developer tools.

## Licence

[PolyForm Noncommercial 1.0.0](LICENSE): free to use, study, modify and share, not to sell. Created by Ranbir Dhall.
Roblox and Blox Fruits are trademarks of their owners; Helmsman isn't affiliated with or endorsed by them.
