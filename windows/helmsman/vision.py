"""What the pilot sees: a numpy port of the macOS app's Sources/Vision.swift.

Works on a small copy of the game picture (320 px wide). Positions are fractions of the game area,
so any window size works. Frames are H x W x 3 uint8 RGB arrays.
"""
from collections import deque
import math
import numpy as np

# Screen areas covered by Blox Fruits' own buttons and bars (x0, y0, x1, y1 as fractions).
HUD = [
    (0.00, 0.00, 0.13, 0.10),   # Roblox menu buttons
    (0.93, 0.00, 1.00, 0.10),   # top-right icon
    (0.00, 0.39, 0.215, 1.00),  # left column: compass, menu, money, health, energy
    (0.30, 0.79, 0.70, 1.00),   # ship bar + hotbar
    (0.25, 0.02, 0.75, 0.20),   # area-name banner / boss bar
]
CHAT = (0.00, 0.08, 0.35, 0.40)
BANNER = (0.22, 0.02, 0.78, 0.30)
SHIP_BAR = (0.36, 0.80, 0.64, 0.88)
COMPASS = (0.00, 0.44, 0.10, 0.68)
CHAT_TEXT = (0.01, 0.13, 0.30, 0.37)


def hsv(r, g, b):
    """Vectorised HSV: hue 0..360, saturation 0..1, value 0..255."""
    r = np.asarray(r, np.float32); g = np.asarray(g, np.float32); b = np.asarray(b, np.float32)
    mx = np.maximum(np.maximum(r, g), b)
    mn = np.minimum(np.minimum(r, g), b)
    d = mx - mn
    safe = np.where(d > 0, d, 1)
    h = np.where(mx == r, 60 * ((g - b) / safe),
                 np.where(mx == g, 60 * ((b - r) / safe + 2), 60 * ((r - g) / safe + 4)))
    h = np.where(d > 0, h, 0)
    h = np.where(h < 0, h + 360, h)
    s = np.where(mx > 0, d / np.where(mx > 0, mx, 1), 0)
    return h, s, mx


def obstacle_score(r, g, b, wr, wg, wb):
    """Is this pixel something other than open water, compared with its row's water colour? (> 0.45 = obstacle)"""
    lp = r + g + b
    lw = wr + wg + wb
    dR, dG, dB = r - wr, g - wg, b - wb
    foam = (dR > 18) & (dR >= dG - 6) & (dB <= 0.6 * dR + 12) & (lp > lw) & (b >= g - 4) & (g >= r - 4) & (b - r > 6)
    vp = np.maximum(np.maximum(r, g), b)
    vw = np.maximum(np.maximum(wr, wg), wb)
    sp = np.where(vp > 1, (vp - np.minimum(np.minimum(r, g), b)) / np.maximum(vp, 1), 0)
    sw = np.where(vw > 1, (vw - np.minimum(np.minimum(wr, wg), wb)) / np.maximum(vw, 1), 0)
    white = (vp > 228) & (sp < 0.13)
    hp, _, _ = hsv(r, g, b)
    spray = (vw < 90) & (lp > lw * 1.15) & (((hp >= 160) & (hp <= 250)) | (sp < 0.35))
    ratio = (lp + 14) / (lw + 14)
    s = np.maximum(0, 1 - ratio) * 1.5
    s = s + 4 * np.maximum(0, r / (lp + 1) - wr / (lw + 1))
    s = s + np.where(vp > 60, 1.2 * np.maximum(0, sw - sp), 0)
    s = s + np.where((vp > 110) & (ratio > 1.3), (ratio - 1.3) * 1.5, 0)
    return np.where(foam | white | spray, 0, s)


class Frame:
    """Full-size RGB frame with the helpers that read Blox Fruits' HUD."""

    def __init__(self, rgb):
        self.img = rgb
        self.h, self.w = rgb.shape[:2]

    def _rect(self, rc):
        x0, y0, x1, y1 = rc
        return int(x0 * self.w), int(y0 * self.h), int(x1 * self.w), int(y1 * self.h)

    def downsample(self, out_w=320):
        out_h = max(1, int(round(self.h * out_w / self.w)))
        cell_h, cell_w = self.h / out_h, self.w / out_w
        ys = (np.arange(out_h)[:, None] * cell_h + np.arange(3)[None, :] * cell_h / 3).astype(int).clip(0, self.h - 1)
        xs = (np.arange(out_w)[:, None] * cell_w + np.arange(3)[None, :] * cell_w / 3).astype(int).clip(0, self.w - 1)
        sub = self.img[ys[:, :, None, None], xs[None, None, :, :]].astype(np.float32)   # out_h,3,out_w,3,C
        return sub.mean(axis=(1, 3))

    def chat_edge_density(self):
        x0, y0, x1, y1 = self._rect(CHAT_TEXT)
        step = max(1, self.w // 1000)
        a = self.img[y0:y1:max(1, 2 * step), x0:x1:step].astype(np.int32).sum(axis=2)
        if a.shape[1] < 2:
            return 0.0
        d = np.abs(a[:, 1:] - a[:, :-1]) > 240
        return float(d.mean())

    def ship_bar_orange(self):
        x0, y0, x1, y1 = self._rect(SHIP_BAR)
        step = max(1, self.w // 640)
        c = self.img[y0:y1:step, x0:x1:step].astype(np.int32)
        if c.size == 0:
            return 0.0
        r, g, b = c[..., 0], c[..., 1], c[..., 2]
        hit = (r > 190) & (g > 80) & (g < 200) & (b < 90) & (r - g > 55)
        return float(hit.mean())

    def danger_level(self):
        """Danger level 0..6 from the compass ring colour, or -1 when the compass isn't visible (menu hidden)."""
        x0, y0, x1, y1 = self._rect(COMPASS)
        step = max(1, self.w // 800)
        c = self.img[y0:y1:step, x0:x1:step].astype(np.float32)
        if c.size == 0:
            return -1
        h, s, v = hsv(c[..., 0], c[..., 1], c[..., 2])
        face = (h > 95) & (h < 175) & (s > 0.12) & (s < 0.65) & (v > 160)
        fn = int(face.sum())
        if fn <= 20:
            return -1
        yy, xx = np.nonzero(face)
        cy, cx = yy.mean(), xx.mean()
        face_r = math.sqrt(fn / math.pi)      # in sampled pixels
        gy, gx = np.mgrid[0:c.shape[0], 0:c.shape[1]]
        dx, dy = gx - cx, gy - cy
        d2 = dx * dx + dy * dy
        below = (dy > 0) & (np.abs(dx) < dy * 1.2)
        ring = (d2 > (face_r * 1.03) ** 2) & (d2 < (face_r * 1.32) ** 2) & ~below & (s > 0.55) & (v > 110)
        votes = [0] * 7
        votes[6] = int((ring & (h >= 255) & (h <= 305)).sum())
        votes[4] = int((ring & ((h >= 330) | (h < 14))).sum())
        votes[3] = int((ring & (h >= 18) & (h < 42)).sum())
        votes[2] = int((ring & (h >= 46) & (h < 68)).sum())
        votes[1] = int((ring & (h >= 85) & (h < 150) & (s > 0.6)).sum())
        if sum(votes) < 12:
            return 0
        return int(np.argmax(votes))


class Plan:
    def __init__(self):
        self.candidates = []
        self.straight = 0
        self.obs_costs = []
        self.near_costs = []
        self.threat = 0.0
        self.threat_distance = 0.0
        self.near_threat = 0.0


class Analysis:
    pass


class Analyzer:
    def __init__(self, width=320):
        self.width = width
        self.reset()

    def reset(self):
        self.row_model = None
        self.horizon_ema = None
        self.boat_box = None
        self.prev_luma = None
        self.chat_ema = None

    def analyze(self, rgb, history=True):
        fr = Frame(rgb)
        sm = fr.downsample(self.width)
        h, w = sm.shape[:2]
        R, G, B = sm[..., 0], sm[..., 1], sm[..., 2]

        cd = fr.chat_edge_density()
        cds = cd if (not history or self.chat_ema is None) else self.chat_ema * 0.8 + cd * 0.2
        self.chat_ema = cds
        chat = cds > 0.012

        valid = np.ones((h, w), bool)

        def mask(rc):
            x0, y0 = int(rc[0] * w), int(rc[1] * h)
            x1, y1 = min(w, int(math.ceil(rc[2] * w))), min(h, int(math.ceil(rc[3] * h)))
            if x0 < x1 and y0 < y1:
                valid[y0:y1, x0:x1] = False
        for rc in HUD:
            mask(rc)
        if chat:
            mask(CHAT)

        # per-row water colour (median of the row, smoothed over time)
        if self.row_model is None or self.row_model.shape[0] != h or not history:
            self.row_model = None
        model = np.zeros((h, 3), np.float32)
        for y in range(h):
            vm = valid[y]
            if vm.sum() < 8:
                model[y] = model[y - 1] if y > 0 else 0
                continue
            px = np.sort(sm[y][vm], axis=0)
            m = px[len(px) // 2]          # upper median, same as the macOS app
            if self.row_model is None:
                model[y] = m
            else:
                old = self.row_model[y]
                a = 0.05 if np.abs(m - old).sum() > 60 else 0.3
                model[y] = old + a * (m - old)
        self.row_model = model

        # horizon: sharpest change of the row colour in the upper half
        hz = 0.22 * h
        lo, hi = int(0.05 * h), int(0.55 * h)
        best_d, best_y = 0.0, -1
        for y in range(lo, hi):
            d = float(np.abs(model[max(0, y - 3)] - model[min(h - 1, y + 3)]).sum())
            if d > best_d:
                best_d, best_y = d, y
        if best_y >= 0 and best_d > 25:
            hz = float(best_y)
        if history and self.horizon_ema is not None:
            hz = self.horizon_ema * 0.9 + hz * 0.1
        self.horizon_ema = hz

        # classify pixels
        score = obstacle_score(R, G, B, model[:, 0:1], model[:, 1:2], model[:, 2:3])
        obstacle = (score > 0.45) & valid
        remove_speckle(obstacle, max(5, (w * h) // 6000))

        # our own boat
        geo = self.find_boat(sm, obstacle, hz, history)
        bx0, bx1, by0, by1 = geo["box"]
        mx = max(3, int(0.3 * (bx1 - bx0)))
        valid[max(0, by0 - 2):min(h, by1 + 3), max(0, bx0 - mx):min(w, bx1 + mx + 1)] = False
        cx = int(round(geo["ox"]))
        mast_top = max(0, by0 - int(0.14 * h))
        if mast_top < by0:
            valid[mast_top:by0, max(0, cx - 3):min(w, cx + 4)] = False
        obstacle &= valid

        # motion (stuck detection)
        luma = R + G + B
        motion, mean_luma = 0.0, 0.0
        if history and self.prev_luma is not None and self.prev_luma.shape == luma.shape:
            y0 = int(hz) + 2
            vm = valid[y0:]
            if vm.any():
                motion = float(np.abs(luma[y0:] - self.prev_luma[y0:])[vm].mean())
                mean_luma = float(luma[y0:][vm].mean())
        self.prev_luma = luma

        a = Analysis()
        a.small, a.valid, a.obstacle, a.horizon = sm, valid, obstacle, hz
        a.boat_found, a.box, a.ox, a.oy, a.half_width = geo["found"], geo["box"], geo["ox"], geo["oy"], geo["hw"]
        a.chat, a.motion = chat, motion
        a.motion_rel = motion / (mean_luma + 20)
        a.ship_orange = fr.ship_bar_orange()
        a.danger = fr.danger_level()
        a.hud_hidden = a.danger == -1
        a.in_boat = a.ship_orange > 0.04 or (a.hud_hidden and a.boat_found)
        a.plan = self.plan(a)
        return a

    def find_boat(self, sm, obstacle, hz, history):
        h, w = sm.shape[:2]
        xa, xb = int(0.40 * w), int(0.60 * w)
        ya, yb = int(0.26 * h), int(0.78 * h)
        reg = sm[ya:yb, xa:xb]
        hu, sa, va = hsv(reg[..., 0], reg[..., 1], reg[..., 2])
        hull = ((hu <= 20) | (hu >= 335)) & (sa >= 0.35) & (va >= 30)
        ys, xs = np.nonzero(hull)
        found = None
        if len(xs) >= 6:
            xs = np.sort(xs + xa); ys = np.sort(ys + ya)

            def q(v, f):
                return float(v[min(len(v) - 1, int(len(v) * f))])
            hx0, hx1, hy0, hy1 = q(xs, 0.05), q(xs, 0.95), q(ys, 0.05), q(ys, 0.95)
            hcx = (hx0 + hx1) / 2
            hull_h = max(2.0, hy1 - hy0 + 1)
            half = max((hx1 - hx0 + 1) * 1.15, 0.035 * w)
            top = max(0.0, hy0 - 2.6 * hull_h)
            if hull_h < 0.2 * h and half < 0.13 * w:
                bx0, bx1, by0 = hcx - half, hcx + half, top
                lx0, lx1 = max(0, int(hcx - 0.12 * w)), min(w - 1, int(hcx + 0.12 * w))
                ly0, ly1 = max(0, int(top - 0.06 * h)), min(h - 1, int(hy1))
                H, S, V = hsv(sm[..., 0], sm[..., 1], sm[..., 2])
                sailish = ((S < 0.3) & (V > 35) & ~((V > 228) & (S < 0.13) & ~obstacle)) | ((H <= 50) & (S > 0.15) & (V < 110))
                seen = set()
                stack = []
                for y in range(max(ly0, int(by0)), ly1 + 1):
                    for x in (int(bx0) - 1, int(bx1) + 1):
                        if lx0 <= x <= lx1 and sailish[y, x]:
                            stack.append((x, y)); seen.add((x, y))
                while stack:
                    x, y = stack.pop()
                    bx0, bx1, by0 = min(bx0, x), max(bx1, x), min(by0, y)
                    for nx, ny in ((x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)):
                        if lx0 <= nx <= lx1 and ly0 <= ny <= ly1 and (nx, ny) not in seen and sailish[ny, nx]:
                            seen.add((nx, ny)); stack.append((nx, ny))
                found = (bx0, bx1, max(0.0, by0 - 0.025 * h), hy1 + 1)
        if found is not None:
            if history and self.boat_box is not None:
                k = 0.15
                self.boat_box = tuple(o + k * (f - o) for o, f in zip(self.boat_box, found))
            else:
                self.boat_box = found
        elif self.boat_box is None or not history:
            self.boat_box = (0.45 * w, 0.55 * w, 0.36 * h, 0.62 * h)
        b = self.boat_box
        x0, x1 = max(0, int(math.floor(b[0]))), min(w - 1, int(math.ceil(b[1])))
        y0, y1 = max(0, int(math.floor(b[2]))), min(h - 1, int(math.ceil(b[3])))
        return {"found": found is not None, "box": (x0, x1, y0, y1),
                "ox": (x0 + x1) / 2, "oy": y0 + 0.35 * (y1 - y0), "hw": 0.6 * (x1 - x0) + 2}

    def plan(self, a):
        p = Plan()
        h, w = a.small.shape[:2]
        hz, oy, ox = a.horizon, a.oy, a.ox
        if oy - hz <= 6:
            return p
        cands = [v * w for v in np.arange(-0.6, 1.6001, 0.04)]
        p.candidates = cands
        p.straight = int(np.argmin([abs(c - ox) for c in cands]))
        y_top, y_bot = int(hz) + 2, int(oy)
        valid, obst = a.valid, a.obstacle

        # near threat straight ahead
        nt, nw = 0.0, 0
        for y in range(y_top, y_bot + 1):
            t = (y - hz) / (oy - hz)
            if t < 0.55:
                continue
            hw = a.half_width * t * 1.4 + 1
            xa, xb = max(0, int(ox - hw)), min(w - 1, int(ox + hw))
            v = valid[y, xa:xb + 1]
            nv = int(v.sum())
            if nv > 0:
                nt += float(obst[y, xa:xb + 1][v].sum()) / nv
                nw += 1
        p.near_threat = nt / nw if nw else 0.0

        # obstacles with lookahead: worst 3-row average occupancy along each heading
        obs, near, first = [], [], []
        rows = [(y, (y - hz) / (oy - hz)) for y in range(y_top, y_bot + 1)]
        rows = [(y, t) for y, t in rows if 0.12 <= t <= 0.93]
        for vx in cands:
            occs = []
            for y, t in rows:
                cx = vx + (ox - vx) * t
                hw = a.half_width * t * 1.4 + 1.5
                xa, xb = int(math.floor(cx - hw)), int(math.ceil(cx + hw))
                total = xb - xa + 1
                ca, cb = max(0, xa), min(w - 1, xb)
                out = total - max(0, cb - ca + 1)
                if cb >= ca:
                    v = valid[y, ca:cb + 1]
                    nv = int(v.sum())
                    no = int(obst[y, ca:cb + 1][v].sum()) if nv else 0
                else:
                    nv, no = 0, 0
                tot = nv + out
                off = tot > 0 and out * 2 >= tot
                if not off and nv < 3:
                    continue
                occ = no / nv if nv else 0.0
                if off:
                    occ = max(occ, 0.5)
                occs.append((t, occ))
            worst = worst_near = wt = 0.0
            for i in range(1, len(occs) - 1):
                m = (occs[i - 1][1] + occs[i][1] + occs[i + 1][1]) / 3
                ramp = min(1.0, (occs[i][0] - 0.12) / 0.2)
                worst = max(worst, m * ramp)
                if occs[i][0] >= 0.45:
                    worst_near = max(worst_near, m)
                if m > 0.3:
                    wt = max(wt, occs[i][0])
            obs.append(worst); near.append(worst_near); first.append(wt)
        p.obs_costs, p.near_costs = obs, near
        p.threat = obs[p.straight]
        p.threat_distance = first[p.straight]
        return p


def remove_speckle(m, min_area):
    """Drops tiny specks, thin wispy shapes and one-row slivers from the obstacle mask (in place)."""
    h, w = m.shape
    seen = np.zeros_like(m)
    for sy, sx in zip(*np.nonzero(m)):
        if seen[sy, sx]:
            continue
        comp = []
        dq = deque([(sy, sx)])
        seen[sy, sx] = True
        while dq:
            y, x = dq.pop()
            comp.append((y, x))
            for ny, nx in ((y, x - 1), (y, x + 1), (y - 1, x), (y + 1, x)):
                if 0 <= ny < h and 0 <= nx < w and m[ny, nx] and not seen[ny, nx]:
                    seen[ny, nx] = True
                    dq.append((ny, nx))
        ys = [c[0] for c in comp]; xs = [c[1] for c in comp]
        bw, bh = max(xs) - min(xs) + 1, max(ys) - min(ys) + 1
        fill = len(comp) / (bw * bh)
        if len(comp) < min_area or (fill < 0.18 and min(bw, bh) > 6) or (bh <= 1 and bw > 6):
            for y, x in comp:
                m[y, x] = False


def summary(a):
    p = a.plan
    return "boat=%s ship=%.3f inBoat=%s danger=%d chat=%s horizon=%.0f/%d threat=%.2f@%.2f near=%.3f" % (
        "y" if a.boat_found else "n", a.ship_orange, "y" if a.in_boat else "n", a.danger,
        "y" if a.chat else "n", a.horizon, a.small.shape[0], p.threat, p.threat_distance, p.near_threat)
