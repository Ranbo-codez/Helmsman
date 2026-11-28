import Foundation
import CoreGraphics

// Everything in here works on a small copy of the game picture (about 320 px wide).
// Positions are fractions of the game area (0...1), so it works at any window size.

struct NRect {
    let x0, y0, x1, y1: Double
    init(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) { self.x0 = x0; self.y0 = y0; self.x1 = x1; self.y1 = y1 }
}

/// Screen areas covered by Blox Fruits' own buttons and bars. The pilot never treats them as sea.
enum Layout {
    static let hud: [NRect] = [
        NRect(0.00, 0.00, 0.13, 0.10),   // Roblox menu buttons
        NRect(0.93, 0.00, 1.00, 0.10),   // top-right icon
        NRect(0.00, 0.39, 0.215, 1.00),  // left column: icons, compass, menu, money, health, energy
        NRect(0.30, 0.79, 0.70, 1.00),   // ship bar + hotbar
        NRect(0.25, 0.02, 0.75, 0.20),   // area-name banner / boss bar (kept out of the obstacle map)
    ]
    static let chat = NRect(0.00, 0.08, 0.35, 0.40)
    static let banner = NRect(0.22, 0.02, 0.78, 0.30)      // area-name banner + boss bars (a 2nd boss bar can sit lower)
    static let shipBar = NRect(0.36, 0.80, 0.64, 0.88)     // orange "Ship 1000/1000" bar = sitting in a boat
    static let compass = NRect(0.00, 0.44, 0.10, 0.68)     // danger ring + label
    static let chatText = NRect(0.01, 0.13, 0.30, 0.37)
}

struct Small {
    let w: Int, h: Int
    var r: [Float], g: [Float], b: [Float]
}

/// Raw frame as delivered by ScreenCaptureKit (BGRA) or loaded from a file (RGBA).
struct RawFrame {
    let ptr: UnsafePointer<UInt8>
    let width: Int, height: Int, bytesPerRow: Int
    let bgra: Bool

    @inline(__always) func rgb(_ x: Int, _ y: Int) -> (Float, Float, Float) {
        let p = ptr + y * bytesPerRow + x * 4
        return bgra ? (Float(p[2]), Float(p[1]), Float(p[0])) : (Float(p[0]), Float(p[1]), Float(p[2]))
    }

    /// Fullscreen captures on a notched MacBook have a black strip on top. Returns how many rows to skip.
    func blackTopRows() -> Int {
        let cap = height * 8 / 100
        var y = 0
        while y < cap {
            var mx: Float = 0
            var x = 0
            while x < width { let c = rgb(x, y); mx = max(mx, c.0, c.1, c.2); x += 16 }
            if mx > 10 { break }
            y += 1
        }
        return y > 2 ? y : 0
    }

    func downsample(top: Int, outW: Int) -> Small {
        let gh = height - top
        let outH = max(1, Int((Double(gh) * Double(outW) / Double(width)).rounded()))
        var r = [Float](repeating: 0, count: outW * outH), g = r, b = r
        let ri = bgra ? 2 : 0, bi = bgra ? 0 : 2
        for oy in 0..<outH {
            let y0 = top + oy * gh / outH, y1 = max(y0 + 1, top + (oy + 1) * gh / outH)
            let sy = max(1, (y1 - y0) / 3)
            for ox in 0..<outW {
                let x0 = ox * width / outW, x1 = max(x0 + 1, (ox + 1) * width / outW)
                let sx = max(1, (x1 - x0) / 3)
                var sr: UInt32 = 0, sg: UInt32 = 0, sb: UInt32 = 0, n: UInt32 = 0
                var y = y0
                while y < y1 {
                    let row = ptr + y * bytesPerRow
                    var x = x0
                    while x < x1 { let p = row + x * 4; sr += UInt32(p[ri]); sg += UInt32(p[1]); sb += UInt32(p[bi]); n += 1; x += sx }
                    y += sy
                }
                let i = oy * outW + ox
                r[i] = Float(sr) / Float(n); g[i] = Float(sg) / Float(n); b[i] = Float(sb) / Float(n)
            }
        }
        return Small(w: outW, h: outH, r: r, g: g, b: b)
    }

    /// Chat text makes lots of sharp light/dark edges. Returns the share of sampled pixel pairs with a hard edge.
    func chatEdgeDensity(top: Int) -> Double {
        let gh = height - top
        let rc = Layout.chatText
        let x0 = Int(rc.x0 * Double(width)), x1 = Int(rc.x1 * Double(width))
        let y0 = top + Int(rc.y0 * Double(gh)), y1 = top + Int(rc.y1 * Double(gh))
        let step = max(1, width / 1000)
        var hits = 0, n = 0
        var y = y0
        while y < y1 {
            var x = x0
            while x + step < x1 {
                let a = rgb(x, y), c = rgb(x + step, y)
                let la = a.0 + a.1 + a.2, lc = c.0 + c.1 + c.2
                if abs(la - lc) > 240 { hits += 1 }
                n += 1
                x += step
            }
            y += max(1, 2 * step)
        }
        return n > 0 ? Double(hits) / Double(n) : 0
    }

    /// Share of the ship-bar area that is the bar's orange fill.
    func shipBarOrange(top: Int) -> Double {
        let gh = height - top
        let rc = Layout.shipBar
        let x0 = Int(rc.x0 * Double(width)), x1 = Int(rc.x1 * Double(width))
        let y0 = top + Int(rc.y0 * Double(gh)), y1 = top + Int(rc.y1 * Double(gh))
        let step = max(1, width / 640)
        var hits = 0, n = 0
        var y = y0
        while y < y1 {
            var x = x0
            while x < x1 {
                let c = rgb(x, y)
                if c.0 > 190 && c.1 > 80 && c.1 < 200 && c.2 < 90 && c.0 - c.1 > 55 { hits += 1 }
                n += 1
                x += step
            }
            y += step
        }
        return n > 0 ? Double(hits) / Double(n) : 0
    }

    /// Reads the danger level from the colour of the compass ring and its label.
    /// Returns (level, votes) where level is 0...6, or -1 when the compass isn't visible.
    func dangerLevel(top: Int) -> (Int, [Int]) {
        let gh = height - top
        let rc = Layout.compass
        let x0 = Int(rc.x0 * Double(width)), x1 = Int(rc.x1 * Double(width))
        let y0 = top + Int(rc.y0 * Double(gh)), y1 = top + Int(rc.y1 * Double(gh))
        let step = max(1, width / 800)
        // 1. find the pale green compass face
        var fx = 0.0, fy = 0.0, fn = 0.0
        var y = y0
        while y < y1 {
            var x = x0
            while x < x1 {
                let (h, s, v) = hsv(rgb(x, y))
                if h > 95 && h < 175 && s > 0.12 && s < 0.65 && v > 160 { fx += Double(x); fy += Double(y); fn += 1 }
                x += step
            }
            y += step
        }
        guard fn > 20 else { return (-1, []) }
        let cx = fx / fn, cy = fy / fn
        let faceR = sqrt(fn * Double(step * step) / Double.pi)   // radius of the pale face
        // 2. vote on saturated colours outside the face (ring, warning digit, label)
        var votes = [Int](repeating: 0, count: 7)  // index = level
        y = y0
        while y < y1 {
            var x = x0
            while x < x1 {
                let dx = Double(x) - cx, dy = Double(y) - cy
                let d2 = dx * dx + dy * dy
                // only the ring and the warning digit: skip the face, the label and the buttons below
                let below = dy > 0 && abs(dx) < dy * 1.2
                if d2 > (faceR * 1.03) * (faceR * 1.03) && d2 < (faceR * 1.32) * (faceR * 1.32) && !below {
                    let (h, s, v) = hsv(rgb(x, y))
                    if s > 0.55 && v > 110 {
                        if h >= 255 && h <= 305 { votes[6] += 1 }
                        else if h >= 330 || h < 14 { votes[4] += 1 }      // red ring: Extreme (4) - also used for 5
                        else if h >= 18 && h < 42 { votes[3] += 1 }       // orange: High
                        else if h >= 46 && h < 68 { votes[2] += 1 }       // yellow: Medium
                        else if h >= 85 && h < 150 && s > 0.6 { votes[1] += 1 }  // green: Low
                    }
                }
                x += step
            }
            y += step
        }
        let total = votes.reduce(0, +)
        if total < 12 { return (0, votes) }
        let best = votes.indices.max { votes[$0] < votes[$1] }!
        return (best, votes)
    }
}

@inline(__always) func hsv(_ c: (Float, Float, Float)) -> (Float, Float, Float) {
    let (r, g, b) = c
    let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
    var h: Float = 0
    if d > 0 {
        if mx == r { h = 60 * ((g - b) / d) } else if mx == g { h = 60 * ((b - r) / d + 2) } else { h = 60 * ((r - g) / d + 4) }
        if h < 0 { h += 360 }
    }
    return (h, mx > 0 ? d / mx : 0, mx)
}

/// Is this pixel something other than open water, compared with the typical water colour of its row?
@inline(__always) func obstacleScore(_ r: Float, _ g: Float, _ b: Float, _ wr: Float, _ wg: Float, _ wb: Float) -> Float {
    let lp = r + g + b, lw = wr + wg + wb
    let dR = r - wr, dG = g - wg, dB = b - wb
    // Foam lines, sun glare and clouds: brighter, red rises most, blue barely moves, and it stays bluish.
    if dR > 18 && dR >= dG - 6 && dB <= 0.6 * dR + 12 && lp > lw && b >= g - 4 && g >= r - 4 && b - r > 6 { return 0 }
    let vp = max(r, g, b), vw = max(wr, wg, wb)
    let sp = vp > 1 ? (vp - min(r, g, b)) / vp : 0
    let sw = vw > 1 ? (vw - min(wr, wg, wb)) / vw : 0
    if vp > 228 && sp < 0.13 { return 0 }                         // white: sun glare, wave crests, clouds
    // Night / level-6 fog: rocks and hulls are DARKER than the water. Brighter whitish-blue specks are our own spray/wake.
    if vw < 90 && lp > lw * 1.15 {
        let (hp, _, _) = hsv((r, g, b))
        if (hp >= 160 && hp <= 250) || sp < 0.35 { return 0 }
    }
    let ratio = (lp + 14) / (lw + 14)
    var s: Float = 0
    s += max(0, 1 - ratio) * 1.5                                  // darker: rocks, hulls, night silhouettes
    s += 4 * max(0, r / (lp + 1) - wr / (lw + 1))                 // greyer/redder than water: stone, sails, creatures
    if vp > 60 { s += 1.2 * max(0, sw - sp) }                     // washed-out colour
    if vp > 110 && ratio > 1.3 { s += (ratio - 1.3) * 1.5 }        // lit stone in haze (brighter, but blue rises too)
    return s
}

struct Geometry {
    var horizon: Double      // row of the horizon (small-image rows)
    var boatX0 = 0, boatX1 = 0, boatY0 = 0, boatY1 = 0
    var boatFound = false
    var originX: Double { Double(boatX0 + boatX1) / 2 }
    var originY: Double { Double(boatY0) + 0.35 * Double(boatY1 - boatY0) }
    var halfWidth: Double { 0.6 * Double(boatX1 - boatX0) + 2 }
}

struct PlanResult {
    var candidates: [Double] = []   // vanishing-point x for each candidate heading
    var costs: [Double] = []
    var best = 0                    // index into candidates
    var straight = 0                // index of "keep going straight"
    var nearThreat = 0.0            // how blocked the next stretch straight ahead is (0...1)
    var threat = 0.0                // obstacles only (no "can't see" penalty) along the straight path, near rows weigh most
    var obsCosts: [Double] = []     // obstacles-only cost per candidate heading (worst point along the path, 0...1)
    var nearCosts: [Double] = []    // same, but only the closer half of the path (rocks "immediately ahead")
    var threatDistance = 0.0        // where the nearest blocked bit of the straight path is (0 = horizon, 1 = at the bow)
    var bestCost: Double { costs.isEmpty ? 0 : costs[best] }
    /// -1 = hard left ... 0 = straight ... +1 = hard right
    var steer = 0.0
}

struct Analysis {
    var small: Small
    var valid: [Bool]
    var obstacle: [Bool]
    var geo: Geometry
    var plan: PlanResult
    var chat = false
    var chatDensity = 0.0
    var inBoat = false
    var hudHidden = false      // compass not on screen (menu hidden): in-boat comes from spotting our hull instead
    var shipOrange = 0.0
    var danger = -1
    var dangerVotes: [Int] = []
    var motion = 0.0               // how much the sea picture changed since the last frame
    var motionRel = 0.0            // same, relative to brightness (works day and night)
    var yawShift = 0.0             // small-image pixels the far sea slid sideways since the last frame (+ = right)
    var topRows = 0
}

final class Analyzer {
    let width: Int
    private var rowModel: [[Float]] = []        // smoothed water colour per row
    private var horizonEMA: Double?
    private var prevLuma: [Float] = []
    private var prevProfile: [Float] = []
    private var chatEMA: Double?
    var prevBestX: Double?
    var preferredX: Double?                      // set by the pilot to pull back toward the old heading

    init(width: Int = 320) { self.width = width }

    func reset() { rowModel = []; horizonEMA = nil; boatBox = nil; prevLuma = []; prevProfile = []; chatEMA = nil; prevBestX = nil; preferredX = nil }

    /// cropTop: screenshots of a fullscreen game include the black notch strip; window captures don't.
    func analyze(_ raw: RawFrame, history: Bool = true, cropTop: Bool = false) -> Analysis {
        let top = cropTop ? raw.blackTopRows() : 0
        let sm = raw.downsample(top: top, outW: width)
        let w = sm.w, h = sm.h
        let n = w * h

        // --- chat on/off (hysteresis via EMA)
        let cd = raw.chatEdgeDensity(top: top)
        let cdS = history ? (chatEMA.map { $0 * 0.8 + cd * 0.2 } ?? cd) : cd
        chatEMA = cdS
        let chat = cdS > 0.012

        // --- HUD mask
        var valid = [Bool](repeating: true, count: n)
        func maskRect(_ rc: NRect) {
            let x0 = Int(rc.x0 * Double(w)), x1 = min(w, Int((rc.x1 * Double(w)).rounded(.up)))
            let y0 = Int(rc.y0 * Double(h)), y1 = min(h, Int((rc.y1 * Double(h)).rounded(.up)))
            if x0 >= x1 || y0 >= y1 { return }
            for y in y0..<y1 { for x in x0..<x1 { valid[y * w + x] = false } }
        }
        Layout.hud.forEach(maskRect)
        if chat { maskRect(Layout.chat) }

        // --- per-row water colour (median of the row, smoothed over time)
        if rowModel.count != h || !history { rowModel = [] }
        var model = [[Float]](repeating: [0, 0, 0], count: h)
        var rs = [Float](), gs = [Float](), bs = [Float]()
        rs.reserveCapacity(w); gs.reserveCapacity(w); bs.reserveCapacity(w)
        for y in 0..<h {
            rs.removeAll(keepingCapacity: true); gs.removeAll(keepingCapacity: true); bs.removeAll(keepingCapacity: true)
            for x in 0..<w where valid[y * w + x] { let i = y * w + x; rs.append(sm.r[i]); gs.append(sm.g[i]); bs.append(sm.b[i]) }
            if rs.count < 8 { model[y] = y > 0 ? model[y - 1] : [0, 0, 0]; continue }
            rs.sort(); gs.sort(); bs.sort()
            let m = [rs[rs.count / 2], gs[gs.count / 2], bs[bs.count / 2]]
            if rowModel.isEmpty { model[y] = m } else {
                let old = rowModel[y]
                let jump = abs(m[0] - old[0]) + abs(m[1] - old[1]) + abs(m[2] - old[2])
                let a: Float = jump > 60 ? 0.05 : 0.3   // a row suddenly full of rock shouldn't become "water"
                model[y] = [old[0] + a * (m[0] - old[0]), old[1] + a * (m[1] - old[1]), old[2] + a * (m[2] - old[2])]
            }
        }
        rowModel = model

        // --- horizon: sharpest change of the row colour in the upper half
        var hz = 0.22 * Double(h)
        do {
            var bestD: Float = 0, bestY = -1
            let lo = Int(0.05 * Double(h)), hi = Int(0.55 * Double(h))
            for y in lo..<hi {
                let a = model[max(0, y - 3)], c = model[min(h - 1, y + 3)]
                let d = abs(a[0] - c[0]) + abs(a[1] - c[1]) + abs(a[2] - c[2])
                if d > bestD { bestD = d; bestY = y }
            }
            if bestY >= 0 && bestD > 25 { hz = Double(bestY) }
            if history, let e = horizonEMA { hz = e * 0.9 + hz * 0.1 }
            horizonEMA = hz
        }

        // --- classify pixels
        var obstacle = [Bool](repeating: false, count: n)
        for y in 0..<h {
            let m = model[y]
            for x in 0..<w {
                let i = y * w + x
                if !valid[i] { continue }
                if obstacleScore(sm.r[i], sm.g[i], sm.b[i], m[0], m[1], m[2]) > 0.45 { obstacle[i] = true }
            }
        }
        removeSpeckle(&obstacle, w: w, h: h, minArea: max(5, n / 6000))

        // --- our own boat: the blob at the centre that never moves
        var geo = Geometry(horizon: hz)
        findBoat(sm, obstacle: obstacle, geo: &geo, history: history)
        do {
            // the boat isn't an obstacle: hide its box (plus a margin for sail edges swinging out) and the mast above it
            let mx = max(3, Int(0.3 * Double(geo.boatX1 - geo.boatX0))), my = 2
            for y in max(0, geo.boatY0 - my)...min(h - 1, geo.boatY1 + my) {
                for x in max(0, geo.boatX0 - mx)...min(w - 1, geo.boatX1 + mx) { let i = y * w + x; valid[i] = false; obstacle[i] = false }
            }
            let cx = Int(geo.originX.rounded()), mastTop = max(0, geo.boatY0 - Int(0.14 * Double(h)))
            if mastTop < geo.boatY0 {
                for y in mastTop..<geo.boatY0 { for x in max(0, cx - 3)...min(w - 1, cx + 3) { let i = y * w + x; valid[i] = false; obstacle[i] = false } }
            }
        }

        // --- motion: did the sea picture change? (stuck detection)
        var luma = [Float](repeating: 0, count: n)
        for i in 0..<n { luma[i] = sm.r[i] + sm.g[i] + sm.b[i] }
        var motion = 0.0, meanLuma = 0.0
        if history && prevLuma.count == n {
            var s: Float = 0, c = 0, lsum: Float = 0
            let y0 = Int(hz) + 2
            if y0 < h {
                for y in y0..<h { for x in 0..<w where valid[y * w + x] { s += abs(luma[y * w + x] - prevLuma[y * w + x]); lsum += luma[y * w + x]; c += 1 } }
            }
            motion = c > 0 ? Double(s) / Double(c) : 0
            meanLuma = c > 0 ? Double(lsum) / Double(c) : 0
        }
        // --- sideways shift of the far sea between frames (how fast we're turning)
        var yaw = 0.0
        do {
            // far band just around the horizon (clouds + distant sea): turning slides it sideways,
            // driving forward barely moves it. Only columns that are never covered by the HUD, symmetric about the centre.
            let y0 = max(0, Int(hz - 0.06 * Double(h))), y1 = min(h - 1, max(y0 + 3, Int(hz + 0.12 * (geo.originY - hz)) + 2))
            let xLo = Int(0.22 * Double(w)), xHi = w - xLo
            var prof = [Float](repeating: -1, count: w)
            if y1 < h {
                for x in xLo..<xHi {
                    var s: Float = 0, c = 0
                    for y in y0..<y1 where valid[y * w + x] { s += luma[y * w + x]; c += 1 }
                    if c >= 2 { prof[x] = s / Float(c) }
                }
            }
            if history && prevProfile.count == w {
                var best = Float.infinity, bestS = 0
                var sads = [Float](repeating: .infinity, count: 41)
                for sh in -20...20 {
                    var s: Float = 0, c = 0
                    for x in 0..<w {
                        let px = x - sh
                        if px < 0 || px >= w { continue }
                        let a = prof[x], b = prevProfile[px]
                        if a < 0 || b < 0 { continue }
                        s += abs(a - b); c += 1
                    }
                    if c > w / 4 { let v = s / Float(c); sads[sh + 20] = v; if v < best { best = v; bestS = sh } }
                }
                yaw = Double(bestS)
                let k = bestS + 20
                if k > 0 && k < 40, sads[k - 1].isFinite, sads[k + 1].isFinite {
                    let a = sads[k - 1], b = sads[k], c = sads[k + 1]
                    let den = a - 2 * b + c
                    if den > 0 { yaw += Double(0.5 * (a - c) / den) }
                }
            }
            prevProfile = prof
        }
        prevLuma = luma

        var a = Analysis(small: sm, valid: valid, obstacle: obstacle, geo: geo, plan: PlanResult())
        a.chat = chat; a.chatDensity = cdS; a.motion = motion; a.topRows = top
        a.motionRel = motion / (meanLuma + 20)
        a.yawShift = yaw
        a.shipOrange = raw.shipBarOrange(top: top)
        let (lvl, votes) = raw.dangerLevel(top: top)
        a.danger = lvl; a.dangerVotes = votes
        // The orange "Ship" bar says we're aboard — but hiding the menu hides it (and the compass) too.
        // No compass on screen = menu hidden: then go by our red hull in the middle of the picture.
        a.hudHidden = lvl == -1
        a.inBoat = a.shipOrange > 0.04 || (a.hudHidden && geo.boatFound)
        a.plan = plan(a)
        prevBestX = a.plan.candidates.isEmpty ? nil : a.plan.candidates[a.plan.best]
        return a
    }

    private func removeSpeckle(_ m: inout [Bool], w: Int, h: Int, minArea: Int) {
        var seen = [Bool](repeating: false, count: w * h)
        var stack = [Int](), comp = [Int]()
        for start in 0..<(w * h) where m[start] && !seen[start] {
            stack.removeAll(keepingCapacity: true); comp.removeAll(keepingCapacity: true)
            stack.append(start); seen[start] = true
            var x0 = w, x1 = 0, y0 = h, y1 = 0
            while let i = stack.popLast() {
                comp.append(i)
                let x = i % w, y = i / w
                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
                if x > 0 && m[i - 1] && !seen[i - 1] { seen[i - 1] = true; stack.append(i - 1) }
                if x < w - 1 && m[i + 1] && !seen[i + 1] { seen[i + 1] = true; stack.append(i + 1) }
                if y > 0 && m[i - w] && !seen[i - w] { seen[i - w] = true; stack.append(i - w) }
                if y < h - 1 && m[i + w] && !seen[i + w] { seen[i + w] = true; stack.append(i + w) }
            }
            let bw = x1 - x0 + 1, bh = y1 - y0 + 1
            let fill = Double(comp.count) / Double(bw * bh)
            // drop tiny specks, and thin wispy shapes (left-over foam lines) that are mostly empty inside
            let wispy = fill < 0.18 && min(bw, bh) > 6
            let sliver = bh <= 1 && bw > 6
            if comp.count < minArea || wispy || sliver { for i in comp { m[i] = false } }
        }
    }

    private var boatBox: (Double, Double, Double, Double)?   // smoothed x0, x1, y0, y1 (small-image px)

    /// Finds our own boat from its red/brown hull, which sits at the centre of the screen (the camera follows it).
    /// The box is sized from the hull so that a rock touching the sail is NOT swallowed into "our boat".
    private func findBoat(_ sm: Small, obstacle: [Bool], geo: inout Geometry, history: Bool) {
        let w = sm.w, h = sm.h
        let xa = Int(0.40 * Double(w)), xb = Int(0.60 * Double(w))
        let ya = Int(0.26 * Double(h)), yb = Int(0.78 * Double(h))   // stop above the orange ship bar
        var xs = [Int](), ys = [Int]()
        for y in ya..<yb {
            for x in xa..<xb {
                let i = y * w + x
                let (hu, sa, va) = hsv((sm.r[i], sm.g[i], sm.b[i]))
                if (hu <= 20 || hu >= 335) && sa >= 0.35 && va >= 30 { xs.append(x); ys.append(y) }
            }
        }
        var found: (Double, Double, Double, Double)?
        if xs.count >= 6 {
            xs.sort(); ys.sort()
            let q = { (v: [Int], f: Double) -> Double in Double(v[min(v.count - 1, Int(Double(v.count) * f))]) }
            let hx0 = q(xs, 0.05), hx1 = q(xs, 0.95), hy0 = q(ys, 0.05), hy1 = q(ys, 0.95)
            let hcx = (hx0 + hx1) / 2
            let hullH = max(2, hy1 - hy0 + 1)
            let half = max((hx1 - hx0 + 1) * 1.15, 0.035 * Double(w))
            let top = max(0, hy0 - 2.6 * hullH)
            if hullH < 0.2 * Double(h) && half < 0.13 * Double(w) {
                var bx0 = hcx - half, bx1 = hcx + half, by0 = top
                // widen over our sail: grey/white "not water" pixels touching the box (rocks are bluish, so they don't join)
                let limX0 = max(0, Int(hcx - 0.12 * Double(w))), limX1 = min(w - 1, Int(hcx + 0.12 * Double(w)))
                let limY0 = max(0, Int(top - 0.06 * Double(h))), limY1 = min(h - 1, Int(hy1))
                func sailish(_ i: Int) -> Bool {
                    let (hu, sa, va) = hsv((sm.r[i], sm.g[i], sm.b[i]))
                    if sa < 0.3 && va > 35 && !(va > 228 && sa < 0.13 && !obstacle[i]) { return true }   // grey/white canvas
                    return hu <= 50 && sa > 0.15 && va < 110                                              // dark wooden spars
                }
                var seen = Set<Int>(), stack = [Int]()
                for y in max(limY0, Int(by0))...limY1 {
                    for x in [Int(bx0) - 1, Int(bx1) + 1] where x >= limX0 && x <= limX1 {
                        let i = y * w + x
                        if sailish(i) { stack.append(i); seen.insert(i) }
                    }
                }
                while let i = stack.popLast() {
                    let x = i % w, y = i / w
                    bx0 = min(bx0, Double(x)); bx1 = max(bx1, Double(x)); by0 = min(by0, Double(y))
                    for j in [i - 1, i + 1, i - w, i + w] {
                        let jx = j % w, jy = j / w
                        guard j >= 0, j < w * h, jx >= limX0, jx <= limX1, jy >= limY0, jy <= limY1, !seen.contains(j) else { continue }
                        if sailish(j) { seen.insert(j); stack.append(j) }
                    }
                }
                found = (bx0, bx1, max(0, by0 - 0.025 * Double(h)), hy1 + 1)
            }
        }
        if let f = found {
            if history, let old = boatBox {
                let k = 0.15
                boatBox = (old.0 + k * (f.0 - old.0), old.1 + k * (f.1 - old.1), old.2 + k * (f.2 - old.2), old.3 + k * (f.3 - old.3))
            } else { boatBox = f }
            geo.boatFound = true
        } else {
            geo.boatFound = false
            if boatBox == nil || !history {
                boatBox = (0.45 * Double(w), 0.55 * Double(w), 0.36 * Double(h), 0.62 * Double(h))
            }
        }
        let bb = boatBox!
        geo.boatX0 = max(0, Int(bb.0.rounded(.down))); geo.boatX1 = min(w - 1, Int(bb.1.rounded(.up)))
        geo.boatY0 = max(0, Int(bb.2.rounded(.down))); geo.boatY1 = min(h - 1, Int(bb.3.rounded(.up)))
    }

    private func defaultBoat(_ geo: inout Geometry, w: Int, h: Int) {
        geo.boatX0 = Int(0.45 * Double(w)); geo.boatX1 = Int(0.55 * Double(w))
        geo.boatY0 = Int(0.38 * Double(h)); geo.boatY1 = Int(0.62 * Double(h))
    }

    /// Scores straight-line headings. Each heading is a line on screen from the boat to a point on the horizon.
    private func plan(_ a: Analysis) -> PlanResult {
        let w = a.small.w, h = a.small.h
        let geo = a.geo
        var res = PlanResult()
        let hz = geo.horizon, oy = geo.originY, ox = geo.originX
        guard oy - hz > 6 else { return res }
        let fw = Double(w)
        var cands = [Double]()
        var v = -0.6
        while v <= 1.6001 { cands.append(v * fw); v += 0.04 }
        res.candidates = cands
        res.straight = cands.indices.min { abs(cands[$0] - ox) < abs(cands[$1] - ox) }!
        let yTop = Int(hz) + 2, yBot = Int(oy)
        var costs = [Double](repeating: 0, count: cands.count)
        for (k, vx) in cands.enumerated() {
            var cost = 0.0, wsum = 0.0
            for y in yTop...yBot {
                let t = (Double(y) - hz) / (oy - hz)
                let cx = vx + (ox - vx) * t
                let hw = geo.halfWidth * t + 1
                let wgt = 0.15 + 1.85 * t * t
                // near rows: look wider so we don't scrape past rocks
                let span = t > 0.7 ? hw * 1.7 : hw
                let xa = Int((cx - span).rounded(.down)), xb = Int((cx + span).rounded(.up))
                var obs = 0, val = 0, out = 0
                if xb < xa { continue }
                for x in xa...xb {
                    if x < 0 || x >= w { out += 1; continue }
                    let i = y * w + x
                    if a.valid[i] { val += 1; if a.obstacle[i] { obs += 1 } }
                }
                let total = xb - xa + 1
                let unknownShare = Double(total - val) / Double(total)
                var occ = val > 0 ? Double(obs) / Double(val) : 0
                // off-screen or hidden by HUD: mildly worse than open water (we can't see it)
                occ = occ * (1 - unknownShare) + 0.12 * unknownShare
                if out > 0 { occ = max(occ, 0.25 * Double(out) / Double(total)) }
                cost += wgt * occ
                wsum += wgt
            }
            costs[k] = wsum > 0 ? cost / wsum : 0
        }
        // smooth costs a little across neighbours (a gap one candidate wide isn't a real gap)
        var sm = costs
        for k in costs.indices {
            let a0 = costs[max(0, k - 1)], a1 = costs[k], a2 = costs[min(costs.count - 1, k + 1)]
            sm[k] = max(a1, (a0 + 2 * a1 + a2) / 4)
        }
        res.costs = sm
        // choose: low cost, close to straight, close to the preferred heading, close to last choice
        let pref = preferredX ?? ox
        let prev = prevBestX ?? ox
        var bestJ = Double.infinity
        for k in cands.indices {
            let j = sm[k] + 0.10 * abs(cands[k] - ox) / fw + 0.18 * abs(cands[k] - pref) / fw + 0.08 * abs(cands[k] - prev) / fw
            if j < bestJ { bestJ = j; res.best = k }
        }
        // near threat straight ahead
        var nt = 0.0, nw = 0.0
        for y in yTop...yBot {
            let t = (Double(y) - hz) / (oy - hz)
            if t < 0.55 { continue }
            let hw = geo.halfWidth * t * 1.4 + 1
            var obs = 0, val = 0
            for x in max(0, Int(ox - hw))...min(w - 1, Int(ox + hw)) { let i = y * w + x; if a.valid[i] { val += 1; if a.obstacle[i] { obs += 1 } } }
            if val > 0 { nt += Double(obs) / Double(val); nw += 1 }
        }
        res.nearThreat = nw > 0 ? nt / nw : 0
        // obstacles only, with LOOKAHEAD: for each heading, how full is the boat's path at its worst point
        // (3-row average), counting anything from a fair way out right up to the bow equally.
        var obsCosts = [Double](repeating: 0, count: cands.count)
        var nearCosts = [Double](repeating: 0, count: cands.count)
        var firstT = [Double](repeating: 0, count: cands.count)
        for (k, vx) in cands.enumerated() {
            var occs: [(Double, Double)] = []   // (t, occupancy)
            for y in yTop...yBot {
                let t = (Double(y) - hz) / (oy - hz)
                if t < 0.12 || t > 0.93 { continue }
                let cx = vx + (ox - vx) * t
                let hw = geo.halfWidth * t * 1.4 + 1.5
                var obs = 0, val = 0, out = 0
                for x in Int((cx - hw).rounded(.down))...Int((cx + hw).rounded(.up)) {
                    if x < 0 || x >= w { out += 1; continue }
                    let i = y * w + x
                    if a.valid[i] { val += 1; if a.obstacle[i] { obs += 1 } }
                }
                let total = val + out
                let offScreen = total > 0 && out * 2 >= total
                if !offScreen && val < 3 { continue }                   // row hidden by our boat/mast/HUD: no information
                var occ = val > 0 ? Double(obs) / Double(val) : 0
                if offScreen { occ = max(occ, 0.5) }                      // heading points off-screen: unknown
                occs.append((t, occ))
            }
            var worst = 0.0, wt = 0.0, worstNear = 0.0
            if occs.count >= 3 {
                for i in 1..<(occs.count - 1) {
                    let m = (occs[i - 1].1 + occs[i].1 + occs[i + 1].1) / 3
                    let ramp = min(1, (occs[i].0 - 0.12) / 0.2)          // fade in just below the horizon (noise)
                    let v = m * ramp
                    if v > worst { worst = v }
                    if occs[i].0 >= 0.45 && m > worstNear { worstNear = m }   // the closer half only
                    if m > 0.3 { wt = max(wt, occs[i].0) }               // nearest blocked row (1 = at the bow)
                }
            }
            obsCosts[k] = worst
            nearCosts[k] = worstNear
            firstT[k] = wt
        }
        res.obsCosts = obsCosts
        res.nearCosts = nearCosts
        res.threat = obsCosts[res.straight]
        res.threatDistance = firstT[res.straight]
        res.steer = max(-1, min(1, (cands[res.best] - ox) / (0.6 * fw)))
        _ = h
        return res
    }
}
