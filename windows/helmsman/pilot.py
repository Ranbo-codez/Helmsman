"""The decision each frame: a port of the macOS app's Sources/Pilot.swift.

Straight by default; dodge rocks to the clearer side (preferring the way back to the original heading);
hold the dodged heading until the rock is out of the way back, then turn back; outrun things that follow;
unstick; turn round when the danger level drops; patrol near the edge of level 6; handle sea events.

Heading is kept by counting how long ← / → were held (the game camera lags the boat, so steering
straight from the picture makes it circle).
"""
import math
from . import events as ev

UP, DOWN, LEFT, RIGHT = "up", "down", "left", "right"
SYMBOL = {UP: "↑", DOWN: "↓", LEFT: "←", RIGHT: "→"}

STOPPED, SAILING, YIELDING, NOT_FRONT, WAITING, HOLDING, ARRIVED, KEYTEST = (
    "Stopped", "Sailing", "Paused — you're using the mouse", "Paused — Roblox isn't the front app",
    "Waiting — sit in your boat", "Holding still for a sea event", "Target found — boat stopped", "Key test")


class Config:
    turn_rate = 30.0          # degrees/second while ← or → is held (rough)
    user_idle = 6.0           # hands off the mouse this long before it drives
    brake_seconds = 0.7
    emergency = 0.25          # share of the path just ahead that's blocked: hold the turn
    threat_on = 0.32          # something fills this much of the path ahead → dodge
    threat_off = 0.15
    pulse = 0.45              # dodge: turn this long…
    settle = 0.45             # …then straight this long so the camera catches up
    clear_before_return = 0.3
    return_block = 0.22       # the way back counts as blocked above this
    return_wait_max = 10.0
    focal = 0.45              # camera focal length as a share of picture width
    stay_in_level6 = True
    patrol_minutes = 0.0      # > 0: patrol the edge of level 6
    stuck_motion = 0.02


class Pilot:
    def __init__(self, keys, front, mouse_idle, emit, log):
        self.cfg = Config()
        self.keys, self.front, self.mouse_idle, self.emit, self.log = keys, front, mouse_idle, emit, log
        self.state = STOPPED
        self.running = False
        self.stop_after = None
        self.found_name = ""
        self.holding_for = ""
        self.steer_text = ""
        self.last_banner = ""
        self.reset()

    # ---- control

    def reset(self):
        self.debt_cont = self.debt_tap = 0.0
        self.abs_turn = 0.0
        self.avoid_dir = 0
        self.last_avoid_side = 0
        self.last_dodge_end = -1e9
        self.dodge_start = self.dodge_start_debt = 0.0
        self.outrun_until = 0.0
        self.pulse_until = 0.0
        self.clear_since = None
        self.last_blocked = -1e9
        self.return_tap_until = 0.0
        self.return_held_since = None
        self.return_forced = False
        self.returning = False
        self.hard_turn_time = 0.0
        self.tie_flip = -1
        self.side_text = ""
        self.maneuver = None              # (name, [(keys, secs)...], start)
        self.sailing_since = None
        self.still_since = None
        self.motion_ema = 0.0
        self.motion_hist = []
        self.danger_hist = []
        self.low_danger_since = None
        self.turn_cooldown = 0.0
        self.last_danger = -1
        self.in_boat_since = self.out_boat_since = None
        self.in_boat = False
        self.last_terror = -1e9
        self.last_event_t = {}
        self.steer_away_cooldown = {}
        self.sailing_secs = self.level6_secs = 0.0
        self.dodges = self.events_seen = 0
        self.patrol_active = False
        self.patrol_axis = self.patrol_out = 0.0
        self.patrol_inward = False
        self.patrol_cooldown = 0.0
        self.key_test = None

    @property
    def debt(self):
        return self.debt_cont + self.debt_tap

    @property
    def held_heading(self):
        return self.abs_turn - self.debt

    def start(self, now, key_test=False):
        self.reset()
        self.running = True
        self.run_start = now
        self.found_name = self.holding_for = ""
        self.state = KEYTEST if key_test else WAITING
        if key_test:
            self.key_test = {"phase": 0, "t": None}
            self.emit("start", "Key test started", "Sit in your boat and let go of the mouse — it presses each arrow key in turn.")
        else:
            extra = (" Stops by itself after %.0f min." % (self.stop_after / 60)) if self.stop_after else ""
            self.emit("start", "Started", "Drives once you're in a boat with Roblox in front and your hands off the mouse." + extra)

    def stop(self, reason, title=None, by_user=False):
        was = self.running
        self.keys.release_all()
        self.running = False
        self.maneuver = None
        if self.state != ARRIVED:
            self.state = STOPPED
        self.log("stop: " + reason)
        if was:
            self.emit("stop", title or ("Stopped — " + reason), self.summary(), by_user)

    def summary(self):
        def t(s):
            return "%.0f s" % s if s < 60 else "%.0f min" % (s / 60)
        parts = [t(self.sailing_secs) + " sailing"]
        if self.level6_secs > 0:
            parts.append(t(self.level6_secs) + " in level 6")
        parts.append("%d dodge%s" % (self.dodges, "" if self.dodges == 1 else "s"))
        if self.events_seen:
            parts.append("%d sea event%s" % (self.events_seen, "" if self.events_seen == 1 else "s"))
        return " · ".join(parts)

    # ---- per frame

    def frame(self, a, now, dt, actions):
        """a = vision Analysis; actions = {event id: action} from Settings."""
        if a.in_boat:
            self.out_boat_since = None
            self.in_boat_since = self.in_boat_since or now
        else:
            self.in_boat_since = None
            self.out_boat_since = self.out_boat_since or now
        if self.in_boat_since and now - self.in_boat_since > 0.8:
            self.in_boat = True
        if self.out_boat_since and now - self.out_boat_since > 1.5:
            self.in_boat = False
        if a.danger >= 0:
            self.track_danger(a.danger, now)
        self.last_analysis = a
        if not self.running:
            self.keys.release_all()
            return
        if self.stop_after and now - self.run_start > self.stop_after:
            self.stop("time limit", "Stopped — %.0f min time limit reached" % (self.stop_after / 60))
            return
        self.step(a, now, dt)

    def set_state(self, s):
        if s == self.state:
            return
        self.log("state: %s -> %s" % (self.state, s))
        self.state = s
        if s == YIELDING:
            self.emit("pause", "Paused — you touched the mouse", "Drives again %d s after you let go." % self.cfg.user_idle, True)
        elif s == NOT_FRONT:
            self.emit("pause", "Paused — Roblox isn't the front app", "Switch back to Roblox and it carries on.", True)
        elif s == WAITING:
            self.emit("pause", "Waiting — you're not in a boat", "Sit in a boat and it starts again.")
        elif s == SAILING:
            self.emit("resume", "Sailing", "Straight ahead = the way the boat points now.")
        if s != SAILING:
            self.sailing_since = None
            self.maneuver = None

    def step(self, a, now, dt):
        if self.state in (ARRIVED, STOPPED):
            self.keys.release_all(); return
        if self.state == KEYTEST:
            self.run_key_test(now); return
        if self.state == HOLDING:
            self.keys.release_all()
            if not self.in_boat and self.out_boat_since and now - self.out_boat_since > 2:
                self.state = WAITING
                self.emit("died", "Left the boat — probably killed by the " + self.holding_for, "Sit in a boat again and it carries on by itself.")
                self.holding_for = ""
            elif self.in_boat and now - self.last_terror > 120:
                self.state = SAILING; self.sailing_since = now
                self.emit("resume", "Sailing again — no %s for 2 minutes" % self.holding_for); self.holding_for = ""
            return
        if not self.front():
            self.set_state(NOT_FRONT); self.keys.release_all(); return
        if self.mouse_idle() < self.cfg.user_idle:
            self.set_state(YIELDING); self.keys.release_all(); return
        if not self.in_boat:
            self.set_state(WAITING); self.keys.release_all(); return
        if self.state != SAILING:
            if self.in_boat_since and now - self.in_boat_since < 2.5:
                self.keys.release_all(); return
            self.set_state(SAILING)
            self.sailing_since = now; self.still_since = None
            self.debt_cont = self.debt_tap = 0.0
            self.avoid_dir = self.last_avoid_side = 0
            self.last_blocked = -1e9; self.clear_since = None; self.outrun_until = 0.0
            self.return_held_since = None; self.return_forced = False
        self.sailing_secs += dt
        if self.last_danger == 6:
            self.level6_secs += dt
        self.keys.set(self.drive(a, now, dt))

    # ---- steering

    def drive(self, a, now, dt):
        p, c = a.plan, self.cfg
        # 1. scripted manoeuvre
        if self.maneuver:
            name, phases, start = self.maneuver
            acc = start
            for k, d in phases:
                acc += d
                if now < acc:
                    self.track(k, dt); self.steer_text = name; return k
            self.log(name + " done"); self.maneuver = None

        # 2. stuck?
        self.motion_ema = self.motion_ema * 0.7 + a.motion_rel * 0.3
        if a.motion_rel > 0:
            self.motion_hist = (self.motion_hist + [a.motion_rel])[-300:]
        moving = sorted(self.motion_hist)[len(self.motion_hist) // 2] if len(self.motion_hist) >= 50 else 0.05
        stuck_below = min(c.stuck_motion, max(0.004, 0.25 * moving))
        if self.sailing_since and now - self.sailing_since > 5:
            if self.motion_ema < stuck_below:
                self.still_since = self.still_since or now
            else:
                self.still_since = None
            if self.still_since and now - self.still_since > 3:
                self.still_since = None
                d = LEFT if self.side_less_cost(p) < 0 else RIGHT
                self.maneuver = ("unstick", [({DOWN}, 1.3), ({UP, d}, 1.0)], now)
                self.emit("warning", "Stuck — backing off and turning", "The picture stopped changing with ↑ held (probably against a rock).")
                return {DOWN}

        # 3. danger dropped / patrol
        patrolling = c.patrol_minutes > 0
        if self.low_danger_since and now - self.low_danger_since > 8 and now > self.turn_cooldown and (c.stay_in_level6 or patrolling):
            self.low_danger_since = None; self.danger_hist = []; self.turn_cooldown = now + 45
            if patrolling and self.patrol_active:
                side = self.shift_heading(160, "patrol: back at the edge")
                self.patrol_inward = False; self.patrol_out = 0.0; self.patrol_axis = self.held_heading; self.patrol_cooldown = now + 30
                self.emit("turn", "Patrol — back at the edge of level 6, turning out again", "Turning %s." % side)
            else:
                side = self.shift_heading(150, "danger fell")
                self.emit("turn", "Turned round — danger level fell to %d" % self.last_danger,
                          "Land was getting closer, so it turned %s to get back to deeper water." % side)
        if patrolling:
            if not self.patrol_active and self.last_danger == 6:
                self.patrol_active = True; self.patrol_axis = self.held_heading; self.patrol_out = 0.0; self.patrol_inward = False
                self.emit("info", "Reached danger level 6 — patrolling", "Sails %.1f min out past the edge, then back, and again." % c.patrol_minutes)
            if self.patrol_active and UP in self.keys.held and self.motion_ema > 0.01:
                self.patrol_out += math.cos(math.radians((self.abs_turn - self.patrol_axis) * c.turn_rate)) * dt
            depth = c.patrol_minutes * 60
            if self.patrol_active and not self.patrol_inward and self.patrol_out >= depth and now > self.patrol_cooldown:
                side = self.shift_heading(180, "patrol: far enough out")
                self.patrol_inward = True; self.patrol_cooldown = now + 30; self.turn_cooldown = 0
                self.emit("turn", "Patrol — %.1f min past the edge, heading back" % c.patrol_minutes, "Turning %s, back toward land." % side)
            elif self.patrol_active and self.patrol_inward and self.patrol_out < -max(30, 0.3 * depth) and now > self.patrol_cooldown:
                side = self.shift_heading(160, "patrol: edge not found")
                self.patrol_inward = False; self.patrol_out = 0.0; self.patrol_axis = self.held_heading; self.patrol_cooldown = now + 30
                self.emit("turn", "Patrol — didn't meet the edge on the way back, turning out again", "Turning %s." % side)

        # 4. dodge / return
        blocked = p.threat > c.threat_on or p.near_threat > c.emergency * 0.6
        clear_now = p.threat < c.threat_off and p.near_threat < 0.05
        self.clear_since = (self.clear_since or now) if clear_now else None
        if blocked:
            self.last_blocked = now

        if now < self.outrun_until:
            k = {UP}
            if p.near_threat > c.emergency:
                k.add(LEFT if self.side_less_cost(p) < 0 else RIGHT)
                self.track(k, dt, tap=False)
            self.steer_text = "outrunning it"
            return k

        if self.avoid_dir == 0 and blocked:
            self.avoid_dir = self.choose_side(p, now)
            self.returning = False; self.return_held_since = None; self.hard_turn_time = 0.0
            self.dodges += 1
            self.dodge_start = now; self.dodge_start_debt = self.debt; self.pulse_until = now + c.pulse
            side = "left" if self.avoid_dir < 0 else "right"
            self.log("obstacle ahead (%.0f%% at %.0f%%, near %.3f) — dodging %s (%s), offset %+.2fs" % (
                p.threat * 100, p.threat_distance * 100, p.near_threat, side, self.side_text, self.debt))
            self.emit("dodge", "Dodged " + side, "Something right at the bow." if p.near_threat > c.emergency
                      else "Rock ahead, %.0f%% of the way to the bow — %s was clearer." % (p.threat_distance * 100, side))
        if self.avoid_dir != 0:
            dk = LEFT if self.avoid_dir < 0 else RIGHT
            if self.clear_since and now - self.clear_since > 0.8:
                self.last_avoid_side = self.avoid_dir; self.last_dodge_end = now; self.avoid_dir = 0
            elif now - self.dodge_start > 5 or abs(self.debt - self.dodge_start_debt) * c.turn_rate > 100 or self.hard_turn_time > 2.0:
                self.last_avoid_side = self.avoid_dir; self.last_dodge_end = now; self.avoid_dir = 0
                self.outrun_until = now + 6
                self.emit("dodge", "Something kept following — outrunning it", "Straight ahead at full speed for 6 s instead of circling.")
                return {UP}
            else:
                k, tap = {UP}, True
                hard = p.near_threat > c.emergency
                if hard:
                    self.hard_turn_time += dt
                    k.add(dk); tap = False; self.steer_text = "rock close — hard " + dk
                elif now < self.pulse_until:
                    k.add(dk); self.steer_text = "dodging " + dk
                elif now < self.pulse_until + c.settle:
                    self.steer_text = "dodging — letting the camera catch up"
                elif not clear_now:
                    self.pulse_until = now + c.pulse; k.add(dk); self.steer_text = "dodging " + dk
                if abs(self.debt) * c.turn_rate > 200:
                    k = {UP}
                self.track(k, dt, tap=tap)
                return k

        may_return = False
        if abs(self.debt) > 0.12 and now - self.last_blocked > c.clear_before_return:
            near_ok, far_cost = self.way_back(p)
            far_ok = far_cost <= (c.threat_on if self.returning else c.return_block)
            if not near_ok:
                self.return_held_since = None
            elif far_ok:
                self.return_held_since = None; may_return = True
            else:
                self.return_held_since = self.return_held_since or now
                if now - self.return_held_since > c.return_wait_max:
                    may_return = True
        elif abs(self.debt) <= 0.12:
            self.return_held_since = None; self.return_forced = False
        self.returning = may_return
        if may_return:
            if abs(self.debt_cont) > 0.08:
                k = {UP, LEFT if self.debt_cont > 0 else RIGHT}
                self.track(k, dt, tap=False); self.steer_text = "back on course"
                return k
            if abs(self.debt_tap) > 0.12:
                dk = LEFT if self.debt_tap > 0 else RIGHT
                if now >= self.return_tap_until + c.settle:
                    self.return_tap_until = now + min(c.pulse, abs(self.debt_tap))
                k = {UP, dk} if now < self.return_tap_until else {UP}
                self.track(k, dt, tap=True); self.steer_text = "back on course in taps"
                return k
        self.steer_text = "straight — waiting to turn back" if abs(self.debt) > 0.12 else "straight"
        return {UP}

    def track(self, k, dt, tap=False):
        if UP not in k:
            return
        d = dt if RIGHT in k else (-dt if LEFT in k else 0)
        if not d:
            return
        self.abs_turn += d
        if tap:
            self.debt_tap += d
        else:
            self.debt_cont += d
        cap = 180 / max(5, self.cfg.turn_rate)
        self.debt_cont = max(-cap, min(cap, self.debt_cont))
        self.debt_tap = max(-cap, min(cap, self.debt_tap))

    def _span(self, p):
        return (p.candidates[1] - p.candidates[0]) / 0.04 if len(p.candidates) > 1 else 320

    def original_heading_d(self):
        deg = max(-60, min(60, self.debt * self.cfg.turn_rate))
        return max(-0.4, min(0.4, -math.tan(math.radians(deg)) * self.cfg.focal))

    def way_back(self, p):
        if not p.candidates or not p.obs_costs:
            return True, 0.0
        ox, span, target = p.candidates[p.straight], self._span(p), self.original_heading_d()
        near, far = True, 0.0
        for k, vx in enumerate(p.candidates):
            d = (vx - ox) / span
            toward = (-0.18 <= d <= 0) if target < 0 else (0 <= d <= 0.18)
            if toward and p.near_costs[k] > self.cfg.threat_on:
                near = False
            if abs(d - target) <= 0.045:
                far = max(far, p.obs_costs[k])
        return near, far

    def choose_side(self, p, now):
        if not p.obs_costs:
            return -1 if self.debt > 0 else 1
        ox, span, theta = p.candidates[p.straight], self._span(p), self.debt * self.cfg.turn_rate
        best_l = best_r = float("inf")
        sl = nl = sr = nr = 0.0
        for k, vx in enumerate(p.candidates):
            d = (vx - ox) / span
            ang = math.degrees(math.atan(d / self.cfg.focal))
            score = p.obs_costs[k] + 0.10 * abs(d) + 0.25 * abs(theta + ang) / 90
            if -0.7 <= d <= -0.08:
                best_l = min(best_l, score); sl += p.obs_costs[k]; nl += 1
            if 0.08 <= d <= 0.7:
                best_r = min(best_r, score); sr += p.obs_costs[k]; nr += 1
        self.side_text = "left %.2f vs right %.2f" % (best_l, best_r)
        if self.last_avoid_side and now - self.last_dodge_end < 2.5:
            same, other = (best_l, best_r) if self.last_avoid_side < 0 else (best_r, best_l)
            if same <= other + 0.05:
                return self.last_avoid_side
        open_l, open_r = (sl / nl if nl else 1), (sr / nr if nr else 1)
        if abs(best_l - best_r) >= 0.03:
            side = -1 if best_l < best_r else 1
        elif abs(self.debt) > 0.1:
            side = -1 if self.debt > 0 else 1
        elif abs(open_l - open_r) > 0.02:
            side = -1 if open_l < open_r else 1
        else:
            self.tie_flip = -self.tie_flip; side = self.tie_flip
        self.last_avoid_side = side
        return side

    def side_less_cost(self, p):
        lm = rm = 0.0
        if p.obs_costs:
            s = p.straight
            l, r = p.obs_costs[max(0, s - 10):s], p.obs_costs[s + 1:s + 11]
            lm = sum(l) / len(l) if l else 1
            rm = sum(r) / len(r) if r else 1
        if abs(lm - rm) > 0.02:
            return -1 if lm < rm else 1
        if abs(self.debt) > 0.1:
            return -1 if self.debt > 0 else 1
        self.tie_flip = -self.tie_flip
        return self.tie_flip

    def shift_heading(self, deg, reason):
        secs = min(8, deg / max(5, self.cfg.turn_rate))
        side = self.side_less_cost(self.last_analysis.plan) if getattr(self, "last_analysis", None) else 1
        self.debt_cont += -secs if side > 0 else secs
        self.last_blocked = min(self.last_blocked, -1e9)
        self.log("%s — new heading %.0f° %s" % (reason, deg, "right" if side > 0 else "left"))
        return "right" if side > 0 else "left"

    def track_danger(self, d, now):
        self.last_danger = d
        self.danger_hist = [(t, x) for t, x in self.danger_hist if now - t <= 60] + [(now, d)]
        recent_max = max(x for _, x in self.danger_hist)
        self.low_danger_since = (self.low_danger_since or now) if d < recent_max else None

    # ---- sea events (banner / name-tag text)

    def on_text(self, lines, from_banner, actions, now):
        if from_banner and lines:
            self.last_banner = " ".join(lines)
        if not self.running:
            return
        found = ev.match(lines, from_banner)
        if not found:
            return
        order = [ev.STOP, ev.HOLD_STILL, ev.STEER_AWAY, ev.DRIVE_PAST]
        found.sort(key=lambda e: order.index(actions.get(e.id, e.default)))
        for e in found:
            act = actions.get(e.id, e.default)
            first = now - self.last_event_t.get(e.id, -1e9) > 30
            self.last_event_t[e.id] = now
            if e.name == self.holding_for:
                self.last_terror = now
            if first:
                self.log("sea event: %s (%s) -> %s" % (e.name, lines, act))
                self.events_seen += 1
                if act == ev.DRIVE_PAST:
                    self.emit("seaEvent", e.name + " — driving past", "Seen: " + " · ".join(lines[:3]))
                elif act == ev.STEER_AWAY:
                    self.emit("seaEvent", e.name + " — steering away", "Turning round to leave it behind, then carrying on.")
            if act == ev.STOP:
                if self.state not in (ARRIVED, KEYTEST):
                    self.arrive(e.name, now)
                return
            if act == ev.HOLD_STILL:
                if self.state == WAITING:
                    return
                if self.state not in (HOLDING, ARRIVED, KEYTEST):
                    self.state = HOLDING; self.holding_for = e.name; self.last_terror = now
                    self.keys.release_all(); self.maneuver = None; self.avoid_dir = 0
                    self.emit("hold", "Holding still — %s appeared" % e.name,
                              "You can't outrun it, so every key is released. Sit in a boat afterwards and it carries on.")
                return
            if act == ev.STEER_AWAY and self.state == SAILING and now > self.steer_away_cooldown.get(e.id, 0):
                self.steer_away_cooldown[e.id] = now + 60
                self.shift_heading(150, "steering away from " + e.name)

    def arrive(self, name, now):
        self.state = ARRIVED
        self.found_name = name
        self.maneuver = None
        self.emit("target", "%s found — boat stopped" % name, "Seen in the banner: %s  ·  %s" % (self.last_banner, self.summary()))
        self.keys.set({DOWN})
        self.brake_until = now + self.cfg.brake_seconds
        self.running = False   # the app releases ↓ after brake_seconds

    # ---- key test: presses each key in turn (1 s each) so you can see the boat respond

    def run_key_test(self, now):
        kt = self.key_test
        if not self.front() or not self.in_boat or self.mouse_idle() < 3:
            self.keys.release_all()
            self.steer_text = "key test: waiting for Roblox in front, you in a boat, hands off the mouse"
            if now - self.run_start > 300:
                self.stop("key test timeout", "Key test gave up — you weren't in a boat with Roblox in front")
            return
        steps = [({UP}, "↑ forward"), (set(), "pause"), ({UP, LEFT}, "↑← turn left"), (set(), "pause"),
                 ({UP, RIGHT}, "↑→ turn right"), (set(), "pause"), ({DOWN}, "↓ back"), (set(), "done")]
        if kt["t"] is None:
            kt["t"] = now
        i = min(len(steps) - 1, int((now - kt["t"]) / 1.2))
        k, name = steps[i]
        self.keys.set(k)
        self.steer_text = "key test: " + name
        if i == len(steps) - 1:
            self.stop("key test finished", "Key test finished")
