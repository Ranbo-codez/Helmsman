"""Windows-only pieces: find the Roblox window, capture it, press arrow keys, watch the mouse, global hotkey.

EXPERIMENTAL and UNTESTED with Roblox: written for Windows 10/11 but never run against the real game.
Keys are sent with SendInput (scan codes) — the same path a physical keyboard's presses take — and only
while the Roblox window is the foreground window. Nothing here opens, reads or changes Roblox's files or memory.
"""
import ctypes
import ctypes.wintypes as wt
import threading
import time

import numpy as np

user32 = ctypes.WinDLL("user32", use_last_error=True)

try:  # real pixels, not scaled ones, so the capture rectangle matches the window
    ctypes.windll.shcore.SetProcessDpiAwareness(2)
except Exception:
    try:
        user32.SetProcessDPIAware()
    except Exception:
        pass

# ---------------------------------------------------------------- Roblox window

EnumWindowsProc = ctypes.WINFUNCTYPE(wt.BOOL, wt.HWND, wt.LPARAM)


def _title(hwnd):
    n = user32.GetWindowTextLengthW(hwnd)
    buf = ctypes.create_unicode_buffer(n + 1)
    user32.GetWindowTextW(hwnd, buf, n + 1)
    return buf.value


def find_roblox():
    """Largest visible top-level window titled exactly 'Roblox' (the game client), or None."""
    best = [None, 0]

    def cb(hwnd, _):
        if user32.IsWindowVisible(hwnd) and not user32.IsIconic(hwnd) and _title(hwnd) == "Roblox":
            r = wt.RECT()
            user32.GetClientRect(hwnd, ctypes.byref(r))
            area = (r.right - r.left) * (r.bottom - r.top)
            if area > best[1]:
                best[0], best[1] = hwnd, area
        return True
    user32.EnumWindows(EnumWindowsProc(cb), 0)
    return best[0]


def client_rect(hwnd):
    r = wt.RECT()
    if not user32.GetClientRect(hwnd, ctypes.byref(r)):
        return None
    pt = wt.POINT(0, 0)
    user32.ClientToScreen(hwnd, ctypes.byref(pt))
    w, h = r.right - r.left, r.bottom - r.top
    if w < 200 or h < 150:
        return None
    return pt.x, pt.y, w, h


def roblox_in_front():
    fg = user32.GetForegroundWindow()
    return bool(fg) and _title(fg) == "Roblox"


class Capture:
    """Grabs the Roblox window's client area from the screen (only meaningful while it's in front)."""

    def __init__(self):
        import mss
        self.sct = mss.mss()
        self.hwnd = None
        self.last_find = 0.0

    def grab(self):
        now = time.monotonic()
        if self.hwnd is None or not user32.IsWindow(self.hwnd) or now - self.last_find > 5:
            self.hwnd = find_roblox()
            self.last_find = now
        if not self.hwnd:
            return None
        rc = client_rect(self.hwnd)
        if rc is None:
            return None
        x, y, w, h = rc
        shot = self.sct.grab({"left": x, "top": y, "width": w, "height": h})
        a = np.asarray(shot)            # BGRA
        return a[..., 2::-1].copy()     # → RGB

# ---------------------------------------------------------------- keys (SendInput, scan codes)

ULONG_PTR = wt.WPARAM


class KEYBDINPUT(ctypes.Structure):
    _fields_ = [("wVk", wt.WORD), ("wScan", wt.WORD), ("dwFlags", wt.DWORD), ("time", wt.DWORD), ("dwExtraInfo", ULONG_PTR)]


class MOUSEINPUT(ctypes.Structure):
    _fields_ = [("dx", wt.LONG), ("dy", wt.LONG), ("mouseData", wt.DWORD), ("dwFlags", wt.DWORD), ("time", wt.DWORD), ("dwExtraInfo", ULONG_PTR)]


class HARDWAREINPUT(ctypes.Structure):
    _fields_ = [("uMsg", wt.DWORD), ("wParamL", wt.WORD), ("wParamH", wt.WORD)]


class _U(ctypes.Union):
    _fields_ = [("ki", KEYBDINPUT), ("mi", MOUSEINPUT), ("hi", HARDWAREINPUT)]


class INPUT(ctypes.Structure):
    _fields_ = [("type", wt.DWORD), ("u", _U)]


INPUT_KEYBOARD = 1
KEYEVENTF_EXTENDEDKEY, KEYEVENTF_KEYUP, KEYEVENTF_SCANCODE = 0x1, 0x2, 0x8
SCAN = {"up": 0x48, "down": 0x50, "left": 0x4B, "right": 0x4D}   # arrow keys (extended)


def _send(key, down):
    flags = KEYEVENTF_SCANCODE | KEYEVENTF_EXTENDEDKEY | (0 if down else KEYEVENTF_KEYUP)
    inp = INPUT(type=INPUT_KEYBOARD, u=_U(ki=KEYBDINPUT(0, SCAN[key], flags, 0, 0)))
    user32.SendInput(1, ctypes.byref(inp), ctypes.sizeof(INPUT))


class Keys:
    """Holds a set of arrow keys down. Presses nothing unless Roblox is the foreground window."""

    def __init__(self):
        self.held = set()
        self.lock = threading.Lock()

    def set(self, keys):
        keys = set(keys) if roblox_in_front() else set()
        with self.lock:
            for k in self.held - keys:
                _send(k, False)
            for k in keys - self.held:
                _send(k, True)
            self.held = keys

    def release_all(self):
        with self.lock:
            for k in self.held:
                _send(k, False)
            self.held = set()

    def release_all_hard(self):
        with self.lock:
            for k in SCAN:
                _send(k, False)
            self.held = set()

# ---------------------------------------------------------------- mouse activity (take-over)

VK_LBUTTON, VK_RBUTTON, VK_MBUTTON = 0x01, 0x02, 0x04


class MouseWatch(threading.Thread):
    """Seconds since the mouse last moved or a mouse button was pressed (our own key presses don't count)."""

    def __init__(self):
        super().__init__(daemon=True)
        self.last = time.monotonic()
        self.pos = None

    def run(self):
        while True:
            pt = wt.POINT()
            user32.GetCursorPos(ctypes.byref(pt))
            p = (pt.x, pt.y)
            pressed = any(user32.GetAsyncKeyState(v) & 0x8000 for v in (VK_LBUTTON, VK_RBUTTON, VK_MBUTTON))
            if p != self.pos or pressed:
                if self.pos is not None:
                    self.last = time.monotonic()
                self.pos = p
            time.sleep(0.05)

    def idle(self):
        return time.monotonic() - self.last

# ---------------------------------------------------------------- Ctrl+Alt+H from anywhere

MOD_ALT, MOD_CONTROL, WM_HOTKEY = 0x1, 0x2, 0x0312


class HotKey(threading.Thread):
    def __init__(self, callback):
        super().__init__(daemon=True)
        self.callback = callback
        self.ok = False

    def run(self):
        self.ok = bool(user32.RegisterHotKey(None, 1, MOD_CONTROL | MOD_ALT, ord("H")))
        msg = wt.MSG()
        while user32.GetMessageW(ctypes.byref(msg), None, 0, 0) != 0:
            if msg.message == WM_HOTKEY:
                self.callback()
