"""Helmsman for Windows — EXPERIMENTAL, UNTESTED beta. Engine loop + tkinter window."""
import datetime as dt
import json
import os
import queue
import threading
import time
import tkinter as tk
from tkinter import ttk, messagebox

from . import events as ev
from . import pilot as pl
from . import vision
from .version import VERSION

WARNING = ("EXPERIMENTAL WINDOWS BETA — NEVER TESTED ON WINDOWS. It may not work at all, may steer badly, "
           "or may press keys when you don't expect it. No guarantees. Watch it closely, and press Stop "
           "(or Ctrl+Alt+H) if anything looks wrong.")

DATA = os.path.join(os.environ.get("APPDATA", os.path.expanduser("~")), "Helmsman")
SOUNDS = ["SystemExclamation", "SystemAsterisk", "SystemHand", "SystemQuestion", "SystemNotification", "SystemDefault"]
DEFAULTS = {
    "acknowledged": False, "speak_stops": True, "speak_pauses": False, "speak_events": False,
    "alarm_sound": "SystemExclamation", "alarm_until_mouse": True, "alarm_count": 8,
    "patrol": False, "patrol_minutes": 3.0, "stay_in_level6": True, "hands_off": 6.0,
    "stop_after": 0, "save_log": True, "keep_runs": 30, "actions": {},
}
IMPORTANT = {"start", "stop", "target", "hold", "died", "warning", "turn", "seaEvent"}


def load_json(name, default):
    try:
        with open(os.path.join(DATA, name), encoding="utf-8") as f:
            return json.load(f)
    except Exception:  # noqa: BLE001
        return default


def save_json(name, obj):
    os.makedirs(DATA, exist_ok=True)
    tmp = os.path.join(DATA, name + ".tmp")
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(obj, f, indent=1)
    os.replace(tmp, os.path.join(DATA, name))


class Voice:
    def __init__(self):
        self.q = queue.Queue()
        threading.Thread(target=self.run, daemon=True).start()

    def run(self):
        try:
            import pyttsx3
            eng = pyttsx3.init()
        except Exception:  # noqa: BLE001
            return
        while True:
            text = self.q.get()
            try:
                eng.say(text); eng.runAndWait()
            except Exception:  # noqa: BLE001
                pass

    def say(self, text):
        self.q.put(text)


def play_sound(name):
    import winsound
    winsound.PlaySound(name, winsound.SND_ALIAS | winsound.SND_ASYNC)


class Engine(threading.Thread):
    """Capture → vision → pilot, about 6–10 times a second, plus text reading for sea events."""

    def __init__(self, app):
        super().__init__(daemon=True)
        from . import platform_win as pw, ocr_win
        self.pw, self.ocr = pw, ocr_win
        self.app = app
        self.keys = pw.Keys()
        self.mouse = pw.MouseWatch(); self.mouse.start()
        self.capture = pw.Capture()
        self.analyzer = vision.Analyzer()
        self.pilot = pl.Pilot(self.keys, pw.roblox_in_front, self.mouse.idle, app.emit_threadsafe, self.log)
        self.cmd = queue.Queue()
        self.log_file = None
        self.last_frame_t = 0.0
        self.fps = 0.0
        self.ocr_busy = False
        self.last_banner_t = self.last_world_t = 0.0
        self.banner_text = "—"
        self.banner_seen_t = 0.0

    def log(self, s):
        if self.log_file:
            self.log_file.write("%s %s\n" % (dt.datetime.now().strftime("%H:%M:%S.%f")[:-3], s))
            self.log_file.flush()

    def open_log(self):
        if not self.app.settings["save_log"]:
            self.log_file = None; return
        runs = os.path.join(DATA, "runs")
        os.makedirs(runs, exist_ok=True)
        old = sorted(f for f in os.listdir(runs) if f.endswith(".log"))
        for f in old[:max(0, len(old) - int(self.app.settings["keep_runs"]) + 1)]:
            try:
                os.remove(os.path.join(runs, f))
            except OSError:
                pass
        self.log_file = open(os.path.join(runs, dt.datetime.now().strftime("%Y-%m-%d_%H-%M-%S.log")), "w", encoding="utf-8")

    def apply_settings(self, s):
        c = self.pilot.cfg
        c.user_idle = float(s["hands_off"])
        c.stay_in_level6 = bool(s["stay_in_level6"])
        c.patrol_minutes = float(s["patrol_minutes"]) if s["patrol"] else 0.0
        self.pilot.stop_after = int(s["stop_after"]) * 60 or None

    def run(self):
        last = time.monotonic()
        while True:
            try:
                while True:
                    c = self.cmd.get_nowait()
                    now = time.monotonic()
                    if c[0] == "start":
                        self.analyzer.reset(); self.open_log()
                        self.log("start key_test=%s" % c[1])
                        self.pilot.start(now, key_test=c[1])
                    elif c[0] == "stop":
                        self.pilot.stop("user pressed stop", "Stopped — you pressed Stop", by_user=True)
                    elif c[0] == "settings":
                        self.apply_settings(c[1])
            except queue.Empty:
                pass
            frame = None
            try:
                frame = self.capture.grab()
            except Exception as e:  # noqa: BLE001
                self.log("capture error: %s" % e)
            now = time.monotonic()
            if frame is None:
                self.keys.release_all()
                time.sleep(0.2)
                continue
            dt_ = min(0.5, now - last); last = now
            self.fps = 0.8 * self.fps + 0.2 / max(dt_, 1e-3)
            self.last_frame_t = now
            a = self.analyzer.analyze(frame)
            actions = dict(self.app.settings["actions"])
            self.pilot.frame(a, now, dt_, actions)
            if getattr(self.pilot, "brake_until", 0) and now > self.pilot.brake_until:
                self.keys.release_all(); self.pilot.brake_until = 0
            # sea events: banner ~3×/s, name tags every 1.5 s (in a helper thread)
            if not self.ocr_busy and (now - self.last_banner_t > 0.33):
                self.ocr_busy = True
                world = self.pilot.running and now - self.last_world_t > 1.5 and self.pilot.state in (pl.SAILING, pl.HOLDING)
                if world:
                    self.last_world_t = now
                self.last_banner_t = now
                threading.Thread(target=self.read_text, args=(frame, world, actions), daemon=True).start()
            if self.pilot.running and now - getattr(self, "last_log_t", 0) > 0.5:
                self.last_log_t = now
                self.log("%s keys=%s danger=%d boat=%s %s debt=%+.2f fps=%.1f %s" % (
                    self.pilot.state, "".join(sorted(pl.SYMBOL[k] for k in self.keys.held)), a.danger,
                    "y" if self.pilot.in_boat else "n", vision.summary(a), self.pilot.debt, self.fps, self.pilot.steer_text))
            time.sleep(max(0.0, 0.1 - (time.monotonic() - now)))

    def read_text(self, frame, world, actions):
        try:
            lines = self.ocr.read_banner(frame)
            now = time.monotonic()
            if lines:
                self.banner_text = " ".join(lines); self.banner_seen_t = now
                self.log("banner: %s" % lines)
            self.pilot.on_text(lines, True, actions, now)
            if world:
                tags = self.ocr.read_world(frame)
                low = [t.lower() for t in tags]
                menu_open = any(m in l for l in low for m in ("shop", "purchase", "select a boat", "accessory", "inventory"))
                tags = [t for t in tags if "$" not in t and "[free" not in t.lower()]
                if tags and not menu_open:
                    self.pilot.on_text(tags, False, actions, time.monotonic())
        finally:
            self.ocr_busy = False


class App:
    def __init__(self):
        self.settings = dict(DEFAULTS); self.settings.update(load_json("settings.json", {}))
        self.activity = load_json("activity.json", [])
        self.events_q = queue.Queue()
        self.voice = Voice()
        self.alarm_until = 0.0
        self.root = tk.Tk()
        self.root.title("Helmsman %s — EXPERIMENTAL Windows beta (untested)" % VERSION)
        self.root.geometry("900x680")
        self.root.minsize(780, 560)
        self.build()
        if not self.settings["acknowledged"]:
            self.root.after(300, self.first_run)
        self.engine = Engine(self)
        self.engine.apply_settings(self.settings)
        self.engine.start()
        from . import platform_win as pw
        self.hotkey = pw.HotKey(lambda: self.events_q.put(("toggle",)))
        self.hotkey.start()
        self.root.protocol("WM_DELETE_WINDOW", self.quit)
        self.root.after(250, self.tick)

    # ---------------- events from the pilot (any thread)

    def emit_threadsafe(self, kind, title, detail="", by_user=False):
        self.events_q.put(("activity", {"date": time.time(), "kind": kind, "title": title, "detail": detail, "byUser": by_user}))

    def record(self, a):
        self.activity = (self.activity + [a])[-1500:]
        save_json("activity.json", self.activity)
        self.refresh_activity()
        s, k = self.settings, a["kind"]
        spoken = a["title"].replace(" — ", ". ") + "."
        if k == "target":
            self.root.bell()
            if s["speak_stops"]:
                self.voice.say(spoken)
            self.alarm_until = time.time() + 150
            self.alarm_left = 10 ** 6 if s["alarm_until_mouse"] else int(s["alarm_count"])
            self.alarm_start = time.time()
            self.root.deiconify()
        elif k in ("hold", "died") or (k == "stop" and not a["byUser"]):
            if s["speak_stops"]:
                self.voice.say(spoken)
        elif k == "pause" and s["speak_pauses"]:
            self.voice.say(spoken)
        elif k == "seaEvent" and s["speak_events"]:
            self.voice.say(spoken)

    def tick(self):
        try:
            while True:
                m = self.events_q.get_nowait()
                if m[0] == "activity":
                    self.record(m[1])
                elif m[0] == "toggle":
                    self.toggle()
        except queue.Empty:
            pass
        now = time.time()
        if self.alarm_until > now and self.alarm_left > 0 and now - getattr(self, "last_ring", 0) > 1.2:
            moved = self.engine.mouse.idle() < 1.0 and now - self.alarm_start > 4
            if moved and self.settings["alarm_until_mouse"]:
                self.alarm_until = 0
            else:
                self.last_ring = now; self.alarm_left -= 1
                try:
                    play_sound(self.settings["alarm_sound"])
                except Exception:  # noqa: BLE001
                    self.root.bell()
        self.refresh_status()
        self.root.after(250, self.tick)

    # ---------------- control

    def toggle(self):
        if self.engine.pilot.running:
            self.engine.cmd.put(("stop",)); self.alarm_until = 0
        else:
            self.start(False)

    def start(self, key_test):
        if not self.settings["acknowledged"]:
            self.first_run()
            if not self.settings["acknowledged"]:
                return
        self.alarm_until = 0
        self.engine.cmd.put(("start", key_test))

    def first_run(self):
        ok = messagebox.askokcancel(
            "Experimental — untested on Windows",
            "Helmsman for Windows has NEVER been tested on Windows.\n\n"
            "It was ported from the macOS app and has not been run against Roblox on a Windows PC. "
            "It may not work at all, may steer badly, or may press arrow keys when you don't expect it. "
            "There is no guarantee of how well it will work.\n\n"
            "It only looks at the Roblox window and presses the arrow keys — it never opens or changes Roblox's files.\n\n"
            "Watch it closely the first times. Touch the mouse to take over; press Stop or Ctrl+Alt+H to stop it.\n\n"
            "Click OK if you understand and want to try it anyway.", icon="warning")
        if ok:
            self.settings["acknowledged"] = True
            self.save_settings()

    def save_settings(self):
        save_json("settings.json", self.settings)
        if hasattr(self, "engine"):
            self.engine.cmd.put(("settings", dict(self.settings)))

    def quit(self):
        try:
            self.engine.keys.release_all_hard()
        finally:
            self.root.destroy()

    # ---------------- UI

    def build(self):
        st = ttk.Style()
        try:
            st.theme_use("vista")
        except tk.TclError:
            pass
        st.configure("Title.TLabel", font=("Segoe UI", 20, "bold"))
        st.configure("Sub.TLabel", font=("Segoe UI", 11), foreground="#555")
        st.configure("Value.TLabel", font=("Segoe UI", 15, "bold"))
        st.configure("Cap.TLabel", font=("Segoe UI", 9), foreground="#666")
        st.configure("Big.TButton", font=("Segoe UI", 12, "bold"), padding=(18, 8))

        warn = tk.Label(self.root, text="⚠  " + WARNING, bg="#B00020", fg="white", font=("Segoe UI", 10, "bold"),
                        wraplength=860, justify="left", padx=12, pady=8)
        warn.pack(fill="x")
        nb = ttk.Notebook(self.root)
        nb.pack(fill="both", expand=True, padx=10, pady=10)
        self.nb = nb
        nb.add(self.build_status(nb), text="  Status  ")
        nb.add(self.build_activity(nb), text="  Activity  ")
        nb.add(self.build_events(nb), text="  Sea Events  ")
        nb.add(self.build_settings(nb), text="  Settings  ")

    def build_status(self, parent):
        f = ttk.Frame(parent, padding=18)
        top = ttk.Frame(f); top.pack(fill="x")
        left = ttk.Frame(top); left.pack(side="left", fill="x", expand=True)
        self.state_lbl = ttk.Label(left, text="Ready to sail", style="Title.TLabel"); self.state_lbl.pack(anchor="w")
        self.sub_lbl = ttk.Label(left, text="", style="Sub.TLabel", wraplength=560); self.sub_lbl.pack(anchor="w", pady=(2, 0))
        right = ttk.Frame(top); right.pack(side="right")
        self.start_btn = ttk.Button(right, text="▶  Start", style="Big.TButton", command=self.toggle); self.start_btn.pack()
        ttk.Label(right, text="or Ctrl+Alt+H anywhere", style="Cap.TLabel").pack(pady=(4, 0))

        grid = ttk.Frame(f); grid.pack(fill="x", pady=18)
        self.tiles = {}
        for i, (key, cap) in enumerate([("danger", "Danger level"), ("boat", "In a boat"), ("front", "Roblox"),
                                        ("course", "Course"), ("keys", "Keys held"), ("banner", "Banner")]):
            box = ttk.LabelFrame(grid, text=" " + cap + " ", padding=10)
            box.grid(row=i // 3, column=i % 3, sticky="nsew", padx=6, pady=6)
            grid.columnconfigure(i % 3, weight=1)
            lbl = ttk.Label(box, text="—", style="Value.TLabel"); lbl.pack(anchor="w")
            self.tiles[key] = lbl
        self.run_lbl = ttk.Label(f, text="", style="Sub.TLabel"); self.run_lbl.pack(anchor="w", pady=(4, 0))
        self.last_lbl = ttk.Label(f, text="", style="Sub.TLabel", wraplength=820); self.last_lbl.pack(anchor="w", pady=(10, 0))
        ttk.Label(f, text="Helmsman only looks at the Roblox window and presses the arrow keys — it never opens or changes Roblox's files.",
                  style="Cap.TLabel").pack(side="bottom", anchor="w")
        return f

    def refresh_status(self):
        e, p = self.engine, self.engine.pilot
        live = time.monotonic() - e.last_frame_t < 3
        a = getattr(p, "last_analysis", None)
        titles = {pl.STOPPED: "Ready to sail", pl.SAILING: "Sailing", pl.YIELDING: "Paused — you're using the mouse",
                  pl.NOT_FRONT: "Paused — Roblox is in the background", pl.WAITING: "Waiting for a boat",
                  pl.HOLDING: "Holding still — " + (p.holding_for or "sea event"), pl.KEYTEST: "Key test",
                  pl.ARRIVED: (p.found_name or "Target") + " found!"}
        self.state_lbl.configure(text=titles.get(p.state, p.state))
        if not live:
            sub = "Can't see a Roblox window. Open Blox Fruits (fullscreen works best) and keep it in front."
        elif p.state == pl.STOPPED:
            sub = "Sit in your boat, point it away from land, and press Start."
        elif p.state == pl.YIELDING:
            sub = "Let go of the mouse and it drives again in %.0f s." % max(1, p.cfg.user_idle - e.mouse.idle())
        else:
            sub = p.steer_text
        self.sub_lbl.configure(text=sub)
        self.start_btn.configure(text="■  Stop" if p.running else "▶  Start")
        if a is not None:
            d = a.danger
            self.tiles["danger"].configure(text="Menu hidden" if a.hud_hidden else ("—" if d < 1 else ("6 · ????" if d == 6 else str(d))))
        self.tiles["boat"].configure(text=("Yes" if p.in_boat else "No") if live else "—")
        self.tiles["front"].configure(text="In front" if e.pw.roblox_in_front() else "In background")
        deg = p.debt * p.cfg.turn_rate
        self.tiles["course"].configure(text="—" if p.state != pl.SAILING else ("On course" if abs(deg) < 8 else "%.0f° %s" % (abs(deg), "right" if deg > 0 else "left")))
        self.tiles["keys"].configure(text="".join(sorted(pl.SYMBOL[k] for k in e.keys.held)) or "None")
        self.tiles["banner"].configure(text=e.banner_text if time.monotonic() - e.banner_seen_t < 4 else "—")
        self.run_lbl.configure(text=("This run: " if p.running else "Last run: ") + p.summary() + (
            "   ·   %.0f frames/s" % e.fps if p.running else ""))
        stops = [x for x in self.activity if x["kind"] in ("stop", "target", "hold", "died")]
        if stops and not p.running:
            s = stops[-1]
            self.last_lbl.configure(text="Last stop (%s): %s — %s" % (
                dt.datetime.fromtimestamp(s["date"]).strftime("%H:%M"), s["title"], s["detail"]))

    def build_activity(self, parent):
        f = ttk.Frame(parent, padding=12)
        bar = ttk.Frame(f); bar.pack(fill="x")
        ttk.Label(bar, text="Why it stopped, paused or turned — kept between launches.", style="Sub.TLabel").pack(side="left")
        self.everything = tk.BooleanVar(value=False)
        ttk.Checkbutton(bar, text="Show pauses and dodges too", variable=self.everything, command=self.refresh_activity).pack(side="right")
        ttk.Button(bar, text="Clear…", command=self.clear_activity).pack(side="right", padx=8)
        cols = ("time", "what", "detail")
        tv = ttk.Treeview(f, columns=cols, show="headings")
        for c, w in zip(cols, (140, 330, 380)):
            tv.heading(c, text=c.capitalize()); tv.column(c, width=w, anchor="w")
        tv.pack(fill="both", expand=True, pady=(10, 0))
        self.tv = tv
        self.refresh_activity()
        return f

    def refresh_activity(self):
        if not hasattr(self, "tv"):
            return
        self.tv.delete(*self.tv.get_children())
        for a in reversed(self.activity[-600:]):
            if not self.everything.get() and a["kind"] not in IMPORTANT:
                continue
            t = dt.datetime.fromtimestamp(a["date"]).strftime("%a %H:%M:%S")
            self.tv.insert("", "end", values=(t, a["title"] + ("  (you)" if a.get("byUser") else ""), a.get("detail", "")))

    def clear_activity(self):
        if messagebox.askyesno("Clear activity", "Clear the whole activity history?"):
            self.activity = []
            save_json("activity.json", [])
            self.refresh_activity()

    def build_events(self, parent):
        outer = ttk.Frame(parent, padding=12)
        ttk.Label(outer, text="What to do when each sea event shows up. Pick “Stop here” for as many targets as you like.",
                  style="Sub.TLabel").pack(anchor="w", pady=(0, 10))
        grid = ttk.Frame(outer); grid.pack(fill="both", expand=True)
        self.event_vars = {}
        for i, e in enumerate(ev.ALL):
            ttk.Label(grid, text=e.name, font=("Segoe UI", 10, "bold")).grid(row=i, column=0, sticky="w", pady=3)
            var = tk.StringVar(value=self.settings["actions"].get(e.id, e.default))
            cb = ttk.Combobox(grid, textvariable=var, values=ev.ACTIONS, state="readonly", width=14)
            cb.grid(row=i, column=1, padx=10)
            cb.bind("<<ComboboxSelected>>", lambda _e, eid=e.id, v=var: self.set_action(eid, v.get()))
            self.event_vars[e.id] = var
            ttk.Label(grid, text=("✓ name confirmed in game. " if e.verified else "Not seen yet. ") + e.note,
                      style="Cap.TLabel").grid(row=i, column=2, sticky="w")
        ttk.Button(outer, text="Reset to defaults", command=self.reset_actions).pack(anchor="e", pady=(10, 0))
        return outer

    def set_action(self, eid, value):
        self.settings["actions"][eid] = value
        self.save_settings()

    def reset_actions(self):
        self.settings["actions"] = {}
        for e in ev.ALL:
            self.event_vars[e.id].set(e.default)
        self.save_settings()

    def build_settings(self, parent):
        f = ttk.Frame(parent, padding=14)
        s = self.settings

        def check(box, key, text):
            v = tk.BooleanVar(value=s[key])
            ttk.Checkbutton(box, text=text, variable=v, command=lambda: (s.__setitem__(key, v.get()), self.save_settings())).pack(anchor="w", pady=2)

        voice = ttk.LabelFrame(f, text=" Voice ", padding=10); voice.pack(fill="x", pady=5)
        check(voice, "speak_stops", "Say why it stopped (target found, Terrorshark, died, time limit)")
        check(voice, "speak_pauses", "Also say when it pauses (mouse, Roblox in background, left the boat)")
        check(voice, "speak_events", "Say sea events it drives past")

        alarm = ttk.LabelFrame(f, text=" When a target is found (e.g. Prehistoric Island) ", padding=10); alarm.pack(fill="x", pady=5)
        row = ttk.Frame(alarm); row.pack(fill="x")
        ttk.Label(row, text="Alarm sound").pack(side="left")
        sv = tk.StringVar(value=s["alarm_sound"])
        cb = ttk.Combobox(row, textvariable=sv, values=SOUNDS, state="readonly", width=22); cb.pack(side="left", padx=8)
        cb.bind("<<ComboboxSelected>>", lambda _e: (s.__setitem__("alarm_sound", sv.get()), self.save_settings()))
        ttk.Button(row, text="Play", command=lambda: play_sound(sv.get())).pack(side="left")
        check(alarm, "alarm_until_mouse", "Keep ringing until I move the mouse (stops by itself after 2½ minutes)")

        course = ttk.LabelFrame(f, text=" Course in danger level 6 ", padding=10); course.pack(fill="x", pady=5)
        pv = tk.BooleanVar(value=s["patrol"])
        ttk.Radiobutton(course, text="Keep sailing out", variable=pv, value=False,
                        command=lambda: (s.__setitem__("patrol", False), self.save_settings())).pack(anchor="w")
        ttk.Radiobutton(course, text="Patrol near the edge of level 6 (e.g. near Tiki Outpost)", variable=pv, value=True,
                        command=lambda: (s.__setitem__("patrol", True), self.save_settings())).pack(anchor="w")
        prow = ttk.Frame(course); prow.pack(fill="x", pady=(4, 0))
        ttk.Label(prow, text="How far past the edge (minutes of sailing)").pack(side="left")
        mv = tk.DoubleVar(value=s["patrol_minutes"])
        ml = ttk.Label(prow, text="%.1f" % s["patrol_minutes"], width=5)

        def set_m(_v):
            v = round(mv.get() * 2) / 2
            ml.configure(text="%.1f" % v); s["patrol_minutes"] = v; self.save_settings()
        ttk.Scale(prow, from_=0.5, to=15, variable=mv, command=set_m, length=260).pack(side="left", padx=8)
        ml.pack(side="left")
        ttk.Label(course, text="Sails out past the edge of level 6 this long, turns back toward land, and turns out again when the "
                               "danger level drops. Distance is counted in sailing time, so it's approximate.",
                  style="Cap.TLabel", wraplength=780).pack(anchor="w", pady=(4, 0))
        check(course, "stay_in_level6", "Turn round if the danger level drops (always on while patrolling)")

        drive = ttk.LabelFrame(f, text=" Driving ", padding=10); drive.pack(fill="x", pady=5)
        drow = ttk.Frame(drive); drow.pack(fill="x")
        ttk.Label(drow, text="Drive again after I let go of the mouse (seconds)").pack(side="left")
        hv = tk.DoubleVar(value=s["hands_off"])
        hl = ttk.Label(drow, text="%d" % s["hands_off"], width=4)

        def set_h(_v):
            v = int(round(hv.get())); hl.configure(text="%d" % v); s["hands_off"] = v; self.save_settings()
        ttk.Scale(drow, from_=2, to=20, variable=hv, command=set_h, length=200).pack(side="left", padx=8)
        hl.pack(side="left")
        srow = ttk.Frame(drive); srow.pack(fill="x", pady=(6, 0))
        ttk.Label(srow, text="Stop by itself after").pack(side="left")
        opts = {"Never": 0, "15 minutes": 15, "30 minutes": 30, "1 hour": 60, "2 hours": 120, "4 hours": 240}
        ov = tk.StringVar(value=next((k for k, v in opts.items() if v == s["stop_after"]), "Never"))
        oc = ttk.Combobox(srow, textvariable=ov, values=list(opts), state="readonly", width=12); oc.pack(side="left", padx=8)
        oc.bind("<<ComboboxSelected>>", lambda _e: (s.__setitem__("stop_after", opts[ov.get()]), self.save_settings()))
        ttk.Button(srow, text="Run key test", command=lambda: self.start(True)).pack(side="right")

        rec = ttk.LabelFrame(f, text=" Recording ", padding=10); rec.pack(fill="x", pady=5)
        check(rec, "save_log", "Save a log of each run (%s)" % os.path.join(DATA, "runs"))
        return f


def main():
    App().root.mainloop()
