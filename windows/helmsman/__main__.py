"""Helmsman for Windows (EXPERIMENTAL, UNTESTED).

  Helmsman.exe                 open the app
  Helmsman.exe --selftest      check vision, steering, sea-event matching and (on Windows) text recognition
  Helmsman.exe --analyze a.png run the vision on screenshots and print what it sees
  Helmsman.exe --version
"""
import sys
import time

import numpy as np

from .version import VERSION


def synthetic_frame(rock=True):
    """A fake game picture: sky, sea, our red hull in the middle, the orange Ship bar, optionally a rock ahead."""
    h, w = 720, 1280
    img = np.zeros((h, w, 3), np.uint8)
    img[:200] = (150, 190, 230)                           # sky
    for y in range(200, h):                                # sea, darker toward the camera
        f = (y - 200) / (h - 200)
        img[y] = (int(30 + 20 * f), int(110 - 20 * f), int(190 - 30 * f))
    if rock:
        img[250:330, 560:720] = (90, 85, 80)               # grey rock straight ahead
    img[430:470, 610:670] = (170, 40, 30)                  # our hull (red)
    img[300:430, 636:644] = (60, 45, 30)                   # mast
    img[580:630, 461:819] = (245, 140, 40)                 # orange "Ship 1000/1000" bar
    return img


class FakeKeys:
    def __init__(self):
        self.held, self.history = set(), []

    def set(self, k):
        self.held = set(k); self.history.append(set(k))

    def release_all(self):
        self.held = set()

    release_all_hard = release_all


def selftest():
    from . import vision, pilot as pl, events as ev
    ok = True

    def check(name, cond, info=""):
        nonlocal ok
        print("%s  %s %s" % ("PASS" if cond else "FAIL", name, info))
        ok = ok and bool(cond)

    an = vision.Analyzer()
    a = an.analyze(synthetic_frame(rock=True), history=False)
    check("vision: sees the boat (Ship bar)", a.in_boat, "ship=%.2f" % a.ship_orange)
    check("vision: rock ahead blocks the path", a.plan.threat > 0.3, "threat=%.2f" % a.plan.threat)
    b = vision.Analyzer().analyze(synthetic_frame(rock=False), history=False)
    check("vision: open water is clear", b.plan.threat < 0.15, "threat=%.2f" % b.plan.threat)

    keys, log = FakeKeys(), []
    p = pl.Pilot(keys, lambda: True, lambda: 99.0, lambda *x: log.append(x), lambda s: None)
    t = 0.0
    p.start(t)
    for i in range(40):           # 4 s in the boat on open water
        t += 0.1; p.frame(b, t, 0.1, {})
    check("pilot: sails straight on open water", keys.held == {pl.UP}, str(keys.held))
    for i in range(10):
        t += 0.1; p.frame(a, t, 0.1, {})
    turned = any(pl.LEFT in k or pl.RIGHT in k for k in keys.history[-10:])
    check("pilot: dodges the rock", turned, p.side_text)

    check("events: <Prehistoric Island> = target", [e.id for e in ev.match(["<Prehistoric Island>"])] == ["prehistoric"])
    check("events: Terrorshark boss bar", [e.id for e in ev.match(["Terrorshark [Lv. 2000] [Raid Boss]"])] == ["terrorshark"])
    check("events: shop text isn't a sea event from name tags", ev.match(["Prehistoric"], from_banner=False) == [])

    if sys.platform == "win32":
        from PIL import Image, ImageDraw, ImageFont
        from . import ocr_win, platform_win
        check("windows: window search runs", True, "roblox window=%s" % platform_win.find_roblox())
        err = ocr_win.error()
        check("windows: text recognition available", err is None, err or "")
        if err is None:
            img = Image.new("RGB", (900, 160), (20, 40, 80))
            d = ImageDraw.Draw(img)
            try:
                font = ImageFont.truetype("arialbd.ttf", 56)
            except OSError:
                font = ImageFont.load_default(size=56)
            d.text((60, 45), "<Prehistoric Island>", fill=(255, 255, 255), font=font)
            lines = [t for t, _, _ in ocr_win.recognize(np.asarray(img))]
            check("windows: reads a banner", any(e.id == "prehistoric" for e in ev.match(lines)), str(lines))
    else:
        print("SKIP  windows-only checks (not on Windows)")
    print("ALL PASSED" if ok else "SOME CHECKS FAILED")
    return 0 if ok else 1


def analyze(paths):
    from PIL import Image
    from . import vision
    for f in paths:
        img = np.asarray(Image.open(f).convert("RGB"))
        cap, y = img.shape[0] * 8 // 100, 0
        while y < cap and img[y, ::16].max() <= 10:
            y += 1
        t = time.time()
        a = vision.Analyzer().analyze(img[y if y > 2 else 0:], history=False)
        print(f, vision.summary(a), "%.0f ms" % ((time.time() - t) * 1000))


def main():
    args = sys.argv[1:]
    if sys.stdout is None:   # windowed .exe has no console: write results next to the exe instead
        import os
        out = open(os.path.join(os.path.dirname(sys.executable), "helmsman-output.txt"), "w", encoding="utf-8")
        sys.stdout = sys.stderr = out
    if "--version" in args:
        print("Helmsman for Windows", VERSION, "(experimental, untested)"); return 0
    if "--selftest" in args:
        return selftest()
    if "--analyze" in args:
        analyze([a for a in args if not a.startswith("--")]); return 0
    if sys.platform != "win32":
        print("This is the Windows version. On a Mac, use the macOS app."); return 1
    from .app import main as run
    run()
    return 0


if __name__ == "__main__":
    sys.exit(main())
