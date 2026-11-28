import Foundation
import AppKit
import CoreGraphics
import QuartzCore

struct PilotConfig {
    var turnRate = 30.0          // degrees/second the boat turns while ← or → is held (rough, from the key test frames)
    var userIdleSeconds = 6.0    // hands off the mouse this long before the autopilot drives
    var brakeSeconds = 0.7       // tap ↓ this long when the island is found
    var steerGain = 2.6
    var deadband = 0.05
    var emergencyThreat = 0.25   // share of the path just ahead that's blocked: hold the turn continuously
    var threatOn = 0.32          // something fills this much of the path (anywhere ahead) → start dodging
    var threatOff = 0.15         // path counts as clear below this
    var pulse = 0.45             // dodge: turn this long...
    var settle = 0.45            // ...then go straight this long so the camera catches up, then look again
    var clearBeforeReturn = 0.3  // after a dodge, start turning back this soon (if the way back is clear)
    var returnBlock = 0.22       // the way back to the original heading counts as blocked above this (anywhere ahead)
    var returnWaitMax = 10.0     // ...but after this long, turn back anyway if nothing is close (the dodge logic handles the rest)
    var focal = 0.45             // game camera focal length as a share of the picture width (Roblox ≈ 70° vertical FOV)
    var stayInLevel6 = true      // danger level drops and stays lower → turn round (heading toward land)
    var patrolMinutes = 0.0      // > 0: patrol the edge of level 6 — this many minutes out past the edge, then back
    var stuckMotion = 0.02       // below this picture change for 3 s with ↑ held = stuck (idle ≈ 0.005, moving ≈ 0.07–0.17)
    var saveDebug = true
}

enum PilotState: String {
    case stopped = "Stopped"
    case sailing = "Sailing"
    case yielding = "Paused — you're using the mouse"
    case notFront = "Paused — Roblox isn't the front app"
    case waitingBoat = "Waiting — sit in your boat"
    case holding = "Holding still for a sea event"
    case arrived = "TARGET FOUND — boat stopped"
    case keyTest = "Key test"
}

struct PilotStatus {
    var state: PilotState = .stopped
    var running = false
    var danger = "?"
    var inBoat = false
    var robloxFront = false
    var banner = "—"
    var keysHeld = ""
    var steering = ""
    var handsOffIn: Double?        // seconds until it drives (while you're touching the mouse)
    var message = ""               // capture problems etc.
    var found = ""                 // the target event that stopped the boat
    var holdingFor = ""
    var line2 = ""
    var line3 = ""
    var runDir = ""
    var lastFrameAge = 99.0
    var dangerLevel = -1
    var hudHidden = false
    var headingDeg = 0.0           // + = right of the course it holds
    var sailingSecs = 0.0          // this run
    var level6Secs = 0.0
    var dodges = 0
    var eventsSeen = 0
    var patrolText = ""
}

/// A short scripted move (unsticking, turning round, key test).
private struct Maneuver {
    let name: String
    let phases: [(Set<Key>, Double)]
    let start: Double
    var abortOnThreat = false
    func keys(at t: Double) -> Set<Key>? {
        var acc = start
        for (k, d) in phases { acc += d; if t < acc { return k } }
        return nil
    }
}

final class Pilot {
    let queue = DispatchQueue(label: "helmsman.pilot", qos: .userInteractive)
    private let ocrQueue = DispatchQueue(label: "helmsman.ocr", qos: .userInitiated)
    lazy var capture = Capture(queue: queue)
    let keys = KeyController()
    let analyzer = Analyzer()
    var cfg = PilotConfig()
    var onStatus: ((PilotStatus) -> Void)?
    var onArrived: ((String) -> Void)?
    var onHold: ((String) -> Void)?
    var onEvent: ((String, EventAction) -> Void)?
    var onActivity: ((Activity) -> Void)?

    /// Tells the window what happened and why (Activity list, voice, alarm).
    private func emit(_ kind: ActivityKind, _ title: String, _ detail: String = "", byUser: Bool = false) {
        let a = Activity(kind: kind, title: title, detail: detail, byUser: byUser)
        DispatchQueue.main.async { self.onActivity?(a) }
    }
    var stopAfter: Double?              // seconds (testing)

    // ---- everything below is touched on `queue` only
    private(set) var state: PilotState = .stopped
    private var running = false
    private var runStart = 0.0
    private var lastFrameT = 0.0
    private var lastStatusT = 0.0
    private var frameCount = 0
    private var fpsWindow: [Double] = []

    private var inBoatSince: Double?
    private var outBoatSince: Double?
    private var inBoatStable = false

    private var ocrBusy = false
    private var lastOCRT = 0.0
    private var lastBanner = ""
    private var lastBannerT = 0.0
    private var lastTerrorT = -1e9      // last time the event we're holding for was seen
    private var holdingFor = ""
    private var foundName = ""
    private var worldBusy = false
    private var lastWorldText = ""
    private var lastWorldT = 0.0
    private var lastEventT: [String: Double] = [:]
    private var steerAwayCooldown: [String: Double] = [:]

    private var dangerHist: [(Double, Int)] = []
    private var lowDangerSince: Double?
    private var turnCooldownUntil = 0.0
    private var lastDanger = -1

    // session numbers (this run)
    private var sailingSecs = 0.0, level6Secs = 0.0, dodges = 0, eventsSeen = 0
    // patrol (stay near the edge of level 6)
    private var absTurn = 0.0              // all net turning since start, seconds (+ right)
    private var heldHeading: Double { absTurn - headingDebt }
    private var patrolActive = false       // reached level 6 this run
    private var patrolAxis = 0.0           // outward direction (absolute, turn-seconds)
    private var patrolOut = 0.0            // seconds sailed outward past the edge (goes down on the way back)
    private var patrolInward = false
    private var patrolCooldownUntil = 0.0
    private var lastCaptureWarnT = -1e9

    private var maneuver: Maneuver?
    private var avoidDir = 0            // -1 dodging left, +1 dodging right, 0 not dodging
    private var lastAvoidSide = 0
    private var lastDodgeEndT = -1e9
    private var dodgeStartT = 0.0
    private var dodgeStartDebt = 0.0
    private var outrunUntil = 0.0
    private var pulseUntil = 0.0
    private var clearSince: Double?
    private var lastBlockedT = -1e9
    private var sigma = 0.0
    private var lastTurnDir = 0
    // How far we are off the heading we hold, as seconds of net right turn (+) / left turn (−).
    // Kept in two parts so the turn back mirrors how we turned: taps are undone with equal taps,
    // long presses with a long press (the boat may not turn exactly the same amount for each).
    private var debtCont = 0.0
    private var debtTap = 0.0
    private var headingDebt: Double { debtCont + debtTap }
    private var returnTapUntil = 0.0
    private var returnHeldSince: Double?   // waiting for the rock we dodged to leave the way back
    private var returnForced = false
    private var returning = false
    private var hardTurnTime = 0.0         // seconds of hard turning (something right at the bow) in this dodge
    private var lastHoldLogT = -1e9
    private var tieFlip = -1               // alternates the side when nothing else decides it
    private var lastSideText = ""
    private enum TurnKind { case tap, held }
    private var sailingSince: Double?
    private var stillSince: Double?
    private var motionEMA = 0.0
    private var motionHist: [Double] = []
    private var lastSteerText = ""
    private var lastAnalysis: Analysis?

    private var recorder: RunRecorder?
    private var lastOverlayT = 0.0
    private var lastLogT = 0.0

    init() {
        keys.allowed = { FrontTracker.shared.robloxInFront }
        capture.onFrame = { [weak self] pb in self?.handle(pb) }
        capture.onError = { [weak self] msg in
            guard let self else { return }
            self.queue.async {
                self.recorder?.log("capture: \(msg)"); self.keys.releaseAll()
                let now = CACurrentMediaTime()
                if self.running && now - self.lastCaptureWarnT > 60 { self.lastCaptureWarnT = now; self.emit(.warning, "Lost sight of the Roblox window", msg) }
            }
            DispatchQueue.main.async { var s = PilotStatus(); s.state = self.state; s.message = msg; s.line2 = msg; self.onStatus?(s) }
        }
        // watchdog: never leave keys held if frames stop arriving
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 0.25)
        t.setEventHandler { [weak self] in self?.watchdog() }
        t.resume()
        watchdogTimer = t
    }
    private var watchdogTimer: DispatchSourceTimer?

    // MARK: control (call from any thread)

    func startCapture() { capture.start() }

    func start(keyTest: Bool = false) {
        queue.async {
            self.running = true
            self.runStart = CACurrentMediaTime()
            self.analyzer.reset()
            self.debtCont = 0; self.debtTap = 0; self.maneuver = nil; self.avoidDir = 0; self.clearSince = nil; self.lastBlockedT = -1e9; self.dangerHist = []; self.lowDangerSince = nil
            self.sailingSince = nil; self.stillSince = nil; self.lastTerrorT = -1e9; self.holdingFor = ""; self.foundName = ""; self.lastEventT = [:]; self.steerAwayCooldown = [:]
            self.recorder = self.cfg.saveDebug ? RunRecorder() : nil
            self.recorder?.log("start keyTest=\(keyTest) cfg=\(self.cfg)")
            self.sailingSecs = 0; self.level6Secs = 0; self.dodges = 0; self.eventsSeen = 0
            self.absTurn = 0; self.patrolActive = false; self.patrolOut = 0; self.patrolInward = false; self.patrolCooldownUntil = 0
            self.returnHeldSince = nil; self.returnForced = false; self.returning = false
            if keyTest { self.emit(.start, "Key test started", "Sit in your boat and let go of the mouse — it presses each arrow key in turn.") }
            else {
                let mins = self.stopAfter.map { String(format: " Stops by itself after %.0f min.", $0 / 60) } ?? ""
                self.emit(.start, "Started", "Drives once you're in a boat with Roblox in front and your hands off the mouse." + mins)
            }
            self.state = keyTest ? .keyTest : .waitingBoat
            if keyTest { self.beginKeyTest() }
        }
        DispatchQueue.main.async { FrontTracker.activateRoblox() }
    }

    /// `title` is what the Activity list shows (and the voice says); `byUser` = you pressed Stop.
    func stop(reason: String = "stopped", title: String? = nil, byUser: Bool = false) {
        queue.async {
            let wasRunning = self.running
            self.keys.releaseAll()
            self.running = false
            self.maneuver = nil
            if self.state != .arrived { self.state = .stopped }
            self.recorder?.log("stop: \(reason)")
            if wasRunning { self.emit(.stop, title ?? "Stopped — \(reason)", self.sessionSummary(), byUser: byUser) }
            self.recorder?.flush()
            self.pushStatus(force: true)
        }
    }

    var isRunning: Bool { queue.sync { running } }

    // MARK: frames

    private func handle(_ pb: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
        let raw = RawFrame(ptr: base.assumingMemoryBound(to: UInt8.self), width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb),
                           bytesPerRow: CVPixelBufferGetBytesPerRow(pb), bgra: true)
        let now = CACurrentMediaTime()
        let dt = lastFrameT > 0 ? min(0.5, now - lastFrameT) : 0.1
        lastFrameT = now
        frameCount += 1
        fpsWindow.append(now); fpsWindow.removeAll { now - $0 > 2 }

        let a = analyzer.analyze(raw)
        lastAnalysis = a

        // banner text a few times a second, off the steering thread
        if now - lastOCRT > 0.3 && !ocrBusy, let crop = BannerReader.crop(raw, top: 0) {
            ocrBusy = true; lastOCRT = now
            ocrQueue.async { [weak self] in
                let lines = BannerReader.read(crop)
                self?.queue.async { self?.ocrBusy = false; self?.onBanner(lines, crop: crop) }
            }
        }
        // name tags anywhere on screen (sharks, Brigades, Sea Beasts...) every 1.5 s while running
        if running && now - lastWorldT > 1.5 && !worldBusy {
            worldBusy = true; lastWorldT = now
            let lines = BannerReader.readWorld(raw)   // runs here: the frame buffer is only valid during this call
            worldBusy = false
            if !lines.isEmpty {
                let joined = lines.joined(separator: " | ")
                if joined != lastWorldText { lastWorldText = joined; recorder?.log("screen text: \(lines.prefix(12))") }
                // name tags only count while actually sailing (or holding), and never from an open menu:
                // the boat shop lists "Brigade"/"Grand Brigade", the inventory "Leviathan Shield"…
                let lower = lines.map { $0.lowercased() }
                let menuOpen = lower.contains { l in ["shop", "purchase", "select a boat", "accessory", "inventory"].contains { l.contains($0) } }
                let tags = lines.filter { !$0.contains("$") && !$0.lowercased().contains("[free") }
                if (state == .sailing || state == .holding) && !menuOpen {
                    handleEvents(SeaEvents.match(tags, fromBanner: false), lines: tags, crop: nil, source: "screen")
                }
            }
        }

        // in-boat with a little hysteresis so one odd frame doesn't flip it
        if a.inBoat { outBoatSince = nil; if inBoatSince == nil { inBoatSince = now } }
        else { inBoatSince = nil; if outBoatSince == nil { outBoatSince = now } }
        if let s = inBoatSince, now - s > 0.8 { inBoatStable = true }
        if let s = outBoatSince, now - s > 1.5 { inBoatStable = false }

        if a.danger >= 0 { trackDanger(a.danger, now: now) }

        if running { step(a, now: now, dt: dt, raw: raw) } else { keys.releaseAll() }

        if let r = recorder, running {
            if now - lastOverlayT > 1.0, let img = DebugDraw.overlay(a, scale: 2) {
                lastOverlayT = now
                r.saveImage(img, name: String(format: "f%06.1f", now - runStart))
            }
            if now - lastLogT > 0.2 {
                lastLogT = now
                r.log(String(format: "t=%.1f %@ keys=%@ danger=%d boat=%@ steer=%+.2f threat=%.3f straight=%.3f near=%.3f motion=%.4f yaw=%+.2f debt=%+.2f fps=%.1f %@",
                             now - runStart, state.rawValue, keys.held.map(\.symbol).sorted().joined(), a.danger, inBoatStable ? "y" : "n",
                             a.plan.steer, a.plan.threat, a.plan.costs.isEmpty ? 0 : a.plan.costs[a.plan.straight], a.plan.nearThreat,
                             a.motionRel, a.yawShift, headingDebt, Double(fpsWindow.count) / 2, lastSteerText))
            }
        }
        if let lim = stopAfter, running, now - runStart > lim { stop(reason: "time limit \(lim)s", title: String(format: "Stopped — %.0f min time limit reached", lim / 60)) }
        pushStatus()
    }

    private func onBanner(_ lines: [String], crop: CGImage) {
        let now = CACurrentMediaTime()
        if !lines.isEmpty { lastBanner = lines.joined(separator: " "); lastBannerT = now; recorder?.log("banner: \(lines)") }
        handleEvents(SeaEvents.match(lines, fromBanner: true), lines: lines, crop: crop, source: "banner")
    }

    /// Applies the user's choice (stop / steer away / drive past / hold still) for each event seen.
    private func handleEvents(_ evs: [SeaEvent], lines: [String], crop: CGImage?, source: String) {
        guard running, !evs.isEmpty else { return }
        let now = CACurrentMediaTime()
        // the most important choice wins: stop > hold > steer away > drive past
        let order: [EventAction] = [.stop, .holdStill, .steerAway, .drivePast]
        let sorted = evs.sorted { order.firstIndex(of: EventSettings.shared.action(for: $0))! < order.firstIndex(of: EventSettings.shared.action(for: $1))! }
        for ev in sorted {
            let act = EventSettings.shared.action(for: ev)
            let first = (lastEventT[ev.id].map { now - $0 > 30 }) ?? true
            lastEventT[ev.id] = now
            if ev.name == holdingFor { lastTerrorT = now }
            if first {
                recorder?.log("sea event: \(ev.name) (\(source): \(lines)) → \(act.rawValue)")
                DispatchQueue.main.async { self.onEvent?(ev.name, act) }
                eventsSeen += 1
                if act == .drivePast { emit(.seaEvent, "\(ev.name) — driving past", "Seen in the \(source == "banner" ? "banner at the top" : "name tags"): \(lines.prefix(3).joined(separator: " · "))") }
                if act == .steerAway { emit(.seaEvent, "\(ev.name) — steering away", "Turning round to leave it behind, then carrying on.") }
            }
            switch act {
            case .stop:
                if state != .arrived && state != .keyTest { arrive(crop: crop, name: ev.name) }
                return
            case .holdStill:
                // already out of the boat (died): stay "waiting for a boat" instead of flicking back to holding
                if state == .waitingBoat { return }
                if state != .holding && state != .arrived && state != .keyTest {
                    state = .holding
                    holdingFor = ev.name
                    lastTerrorT = now
                    keys.releaseAll()
                    maneuver = nil; avoidDir = 0
                    recorder?.log("\(ev.name) — holding still")
                    emit(.hold, "Holding still — \(ev.name) appeared", "You can't outrun it, so every key is released. Sit in a boat afterwards and it carries on.")
                    if let c = crop { recorder?.saveImage(c, name: "hold-\(ev.id)") }
                    DispatchQueue.main.async { self.onHold?(ev.name) }
                }
                return
            case .steerAway:
                if state == .sailing, now > (steerAwayCooldown[ev.id] ?? 0) {
                    steerAwayCooldown[ev.id] = now + 60
                    shiftHeading(byDegrees: 150, reason: "steering away from \(ev.name)")
                }
            case .drivePast:
                break
            }
        }
    }

    /// Moves the heading we hold by `deg` (toward the clearer side). The normal course-keeping then makes the turn,
    /// still dodging anything in the way.
    @discardableResult
    private func shiftHeading(byDegrees deg: Double, reason: String) -> String {
        let secs = min(8, deg / max(5, cfg.turnRate))
        let side: Double = lastAnalysis.map { sideWithLessCost($0.plan) } ?? 1
        // turning right means we're currently "left of course" → negative offset
        debtCont += side > 0 ? -secs : secs
        lastBlockedT = min(lastBlockedT, CACurrentMediaTime() - cfg.clearBeforeReturn)   // start turning straight away if clear
        recorder?.log(String(format: "%@ — new heading %.0f° %@ (offset now %+.2fs)", reason, deg, side > 0 ? "right" : "left", headingDebt))
        return side > 0 ? "right" : "left"
    }

    private func fmtMinutes(_ m: Double) -> String { m < 1 ? String(format: "%.0f s", m * 60) : (m == m.rounded() ? String(format: "%.0f min", m) : String(format: "%.1f min", m)) }

    /// "12 min sailing · 9 min in level 6 · 23 dodges"
    private func sessionSummary() -> String {
        func t(_ s: Double) -> String { s < 60 ? String(format: "%.0f s", s) : String(format: "%.0f min", s / 60) }
        var parts = ["\(t(sailingSecs)) sailing"]
        if level6Secs > 0 { parts.append("\(t(level6Secs)) in level 6") }
        parts.append("\(dodges) dodge\(dodges == 1 ? "" : "s")")
        if eventsSeen > 0 { parts.append("\(eventsSeen) sea event\(eventsSeen == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }

    private func arrive(crop: CGImage?, name: String) {
        state = .arrived
        foundName = name
        maneuver = nil
        recorder?.log("TARGET \(name) — stopping the boat")
        emit(.target, "\(name) found — boat stopped", "Seen in the banner: \(lastBanner)  ·  " + sessionSummary())
        if let c = crop { recorder?.saveImage(c, name: "target-banner") }
        if let a = lastAnalysis, let img = DebugDraw.overlay(a, scale: 2) { recorder?.saveImage(img, name: "target-view") }
        // let go of ↑ and brake with a short ↓
        keys.set([.down])
        queue.asyncAfter(deadline: .now() + cfg.brakeSeconds) { [weak self] in
            guard let self else { return }
            self.keys.releaseAll()
            self.running = false
            self.recorder?.flush()
            self.pushStatus(force: true)
        }
        DispatchQueue.main.async { self.onArrived?(name) }
    }

    private func trackDanger(_ d: Int, now: Double) {
        lastDanger = d
        dangerHist.append((now, d))
        dangerHist.removeAll { now - $0.0 > 60 }
        let recentMax = dangerHist.map(\.1).max() ?? d
        if d < recentMax { if lowDangerSince == nil { lowDangerSince = now } } else { lowDangerSince = nil }
    }

    // MARK: the decision each frame

    private func step(_ a: Analysis, now: Double, dt: Double, raw: RawFrame) {
        let front = FrontTracker.shared.robloxInFront
        let idle = UserActivity.secondsSinceMouse()

        switch state {
        case .arrived, .stopped:
            keys.releaseAll(); return
        case .keyTest:
            runKeyTest(a, now: now, raw: raw); return
        case .holding:
            keys.releaseAll()
            if !inBoatStable, let s = outBoatSince, now - s > 2 {
                state = .waitingBoat; recorder?.log("left the boat (died?) — waiting for a boat")
                emit(.died, "Left the boat — probably killed by the \(holdingFor)", "Sit in a boat again and it carries on by itself.")
                holdingFor = ""
            }
            else if inBoatStable && now - lastTerrorT > 120 {
                state = .sailing; sailingSince = now; recorder?.log("no \(holdingFor) for 2 min — sailing again")
                emit(.resume, "Sailing again — no \(holdingFor) for 2 minutes"); holdingFor = ""
            }
            return
        default: break
        }

        // conditions that pause driving
        if !front { setState(.notFront); keys.releaseAll(); return }
        if idle < cfg.userIdleSeconds { setState(.yielding); keys.releaseAll(); return }
        if !inBoatStable { setState(.waitingBoat); keys.releaseAll(); return }
        if state != .sailing {
            // waiting/paused → sailing only once in the boat for a few seconds
            if let s = inBoatSince, now - s < 2.5 { keys.releaseAll(); return }
            setState(.sailing); sailingSince = now; stillSince = nil
            // whatever way the boat points now is "straight" from here on
            debtCont = 0; debtTap = 0; avoidDir = 0; lastAvoidSide = 0; lastBlockedT = -1e9; clearSince = nil; outrunUntil = 0
            returnHeldSince = nil; returnForced = false
            recorder?.log("straight = the direction the boat is facing now")
        }

        sailingSecs += dt
        if lastDanger == 6 { level6Secs += dt }
        keys.set(drive(a, now: now, dt: dt))
    }

    private func setState(_ s: PilotState) {
        if s != state {
            recorder?.log("state: \(state.rawValue) -> \(s.rawValue)"); state = s
            switch s {
            case .yielding: emit(.pause, "Paused — you touched the mouse", "Drives again \(Int(cfg.userIdleSeconds)) s after you let go.", byUser: true)
            case .notFront: emit(.pause, "Paused — Roblox isn't the front app", "Switch back to Roblox and it carries on.", byUser: true)
            case .waitingBoat: emit(.pause, "Waiting — you're not in a boat", "Sit in a boat and it starts again.")
            case .sailing: emit(.resume, "Sailing", "Straight ahead = the way the boat points now.")
            default: break
            }
        }
        if s != .sailing { sailingSince = nil; maneuver = nil }
    }

    private func drive(_ a: Analysis, now: Double, dt: Double) -> Set<Key> {
        let p = a.plan
        let w = Double(a.small.w)

        // 1. scripted manoeuvre in progress?
        if let m = maneuver {
            if m.abortOnThreat && p.nearThreat > cfg.emergencyThreat {
                recorder?.log("abort \(m.name): obstacle ahead"); maneuver = nil
            } else if let k = m.keys(at: now) {
                track(k, dt: dt); lastSteerText = m.name; return k
            } else {
                recorder?.log("\(m.name) done"); maneuver = nil
            }
        }

        // 2. stuck against something?  (picture barely changes while ↑ is held)
        motionEMA = motionEMA * 0.7 + a.motionRel * 0.3
        // what "moving" looks like in this water (smooth level-6 sea changes far less than foamy sea)
        if a.motionRel > 0 { motionHist.append(a.motionRel); if motionHist.count > 300 { motionHist.removeFirst(motionHist.count - 300) } }
        let movingLevel = motionHist.count >= 50 ? motionHist.sorted()[motionHist.count / 2] : 0.05
        let stuckBelow = min(cfg.stuckMotion, max(0.004, 0.25 * movingLevel))
        if let ss = sailingSince, now - ss > 5 {
            if motionEMA < stuckBelow { if stillSince == nil { stillSince = now } } else { stillSince = nil }
            if let st = stillSince, now - st > 3 {
                stillSince = nil
                let dir: Key = sideWithLessCost(p) < 0 ? .left : .right
                // back off straight (no uncounted turning), then a normal counted turn away
                maneuver = Maneuver(name: "unstick", phases: [([.down], 1.3), ([.up, dir], 1.0)], start: now)
                recorder?.log(String(format: "stuck (picture change %.4f, moving normally ≈ %.4f) — backing off, then turning %@", motionEMA, movingLevel, dir.symbol))
                emit(.warning, "Stuck — backing off and turning", "The picture stopped changing with ↑ held (probably against a rock).")
                return maneuver!.keys(at: now) ?? [.up]
            }
        }

        // 3. danger level dropped and stayed lower → we're heading toward land: turn round (as a new heading to hold)
        let patrolling = cfg.patrolMinutes > 0
        if let ls = lowDangerSince, now - ls > 8, now > turnCooldownUntil, cfg.stayInLevel6 || patrolling {
            lowDangerSince = nil
            dangerHist.removeAll()
            turnCooldownUntil = now + 45
            if patrolling && patrolActive {
                // back at the edge of level 6: turn out again (not quite 180°, so each leg sweeps new water)
                let side = shiftHeading(byDegrees: 160, reason: "patrol: back at the edge of level 6 (danger \(lastDanger))")
                patrolInward = false; patrolOut = 0; patrolAxis = heldHeading; patrolCooldownUntil = now + 30
                emit(.turn, "Patrol — back at the edge of level 6, turning out again", "Turning \(side) to sail \(fmtMinutes(cfg.patrolMinutes)) out past the edge.")
            } else {
                let side = shiftHeading(byDegrees: 150, reason: "danger fell to \(lastDanger)")
                emit(.turn, "Turned round — danger level fell to \(lastDanger)", "Heading land was getting closer, so it turned \(side) to get back to deeper water.")
            }
        }

        // patrol: stay within a band past the edge of level 6 (e.g. near Tiki Outpost) instead of sailing off forever
        if patrolling {
            if !patrolActive && lastDanger == 6 {
                patrolActive = true; patrolAxis = heldHeading; patrolOut = 0; patrolInward = false
                emit(.info, "Reached danger level 6 — patrolling", "Sails \(fmtMinutes(cfg.patrolMinutes)) out past the edge, then back to the edge, and again.")
                recorder?.log("patrol: reached level 6, axis \(String(format: "%.2f", patrolAxis))")
            }
            if patrolActive, keys.held.contains(.up), motionEMA > 0.01 {
                patrolOut += cos((absTurn - patrolAxis) * cfg.turnRate * .pi / 180) * dt
            }
            let depth = cfg.patrolMinutes * 60
            if patrolActive && !patrolInward && patrolOut >= depth && now > patrolCooldownUntil {
                let side = shiftHeading(byDegrees: 180, reason: "patrol: \(fmtMinutes(cfg.patrolMinutes)) past the edge")
                patrolInward = true; patrolCooldownUntil = now + 30
                turnCooldownUntil = 0   // the danger drop at the edge may turn us straight away
                emit(.turn, "Patrol — \(fmtMinutes(cfg.patrolMinutes)) past the edge, heading back", "Turning \(side), back toward land until the danger level drops.")
            } else if patrolActive && patrolInward && patrolOut < -max(30, 0.3 * depth) && now > patrolCooldownUntil {
                // sailed back further than we came out and still level 6: the edge isn't where we left it — go out again
                let side = shiftHeading(byDegrees: 160, reason: "patrol: edge not found on the way back")
                patrolInward = false; patrolOut = 0; patrolAxis = heldHeading; patrolCooldownUntil = now + 30
                emit(.turn, "Patrol — didn't meet the edge on the way back, turning out again", "Turning \(side). Distances are estimates from time sailed.")
            }
        }

        // 4. steering: straight unless something is in the way, then dodge, then turn back to the original heading
        let blocked = p.threat > cfg.threatOn || p.nearThreat > cfg.emergencyThreat * 0.6
        let clearNow = p.threat < cfg.threatOff && p.nearThreat < 0.05
        if clearNow { if clearSince == nil { clearSince = now } } else { clearSince = nil }
        if blocked { lastBlockedT = now }

        // outrunning something that follows us (Sea Beast etc.): straight ahead, only swerve for rocks at the bow
        if now < outrunUntil {
            var k: Set<Key> = [.up]
            if p.nearThreat > cfg.emergencyThreat {
                let dk: Key = sideWithLessCost(p) < 0 ? .left : .right
                k.insert(dk)
                track(k, dt: dt, kind: .held)
                lastSteerText = "outrunning — swerving \(dk.symbol) for something at the bow"
            } else {
                lastSteerText = String(format: "outrunning it — full speed straight (%.0fs)", outrunUntil - now)
            }
            return k
        }

        if avoidDir == 0 && blocked {
            avoidDir = chooseSide(p, now: now)
            returning = false; returnHeldSince = nil; hardTurnTime = 0
            dodges += 1
            dodgeStartT = now
            dodgeStartDebt = headingDebt
            pulseUntil = now + cfg.pulse
            recorder?.log(String(format: "obstacle ahead (fills %.0f%% of path, nearest at %.0f%% of the way to the bow, near %.3f) — dodging %@ (%@), heading offset %+.2fs",
                                 p.threat * 100, p.threatDistance * 100, p.nearThreat, avoidDir < 0 ? "left" : "right", lastSideText, headingDebt))
            emit(.dodge, "Dodged \(avoidDir < 0 ? "left" : "right")", p.nearThreat > cfg.emergencyThreat ? "Something right at the bow." : String(format: "Rock ahead, %.0f%% of the way to the bow — %@ was clearer.", p.threatDistance * 100, avoidDir < 0 ? "left" : "right"))
        }
        if avoidDir != 0 {
            let dk: Key = avoidDir < 0 ? .left : .right
            if let cs = clearSince, now - cs > 0.8 {
                recorder?.log(String(format: "path clear — dodge finished, heading offset %+.2fs", headingDebt))
                lastAvoidSide = avoidDir
                lastDodgeEndT = now
                avoidDir = 0
            } else if now - dodgeStartT > 5 || abs(headingDebt - dodgeStartDebt) * cfg.turnRate > 100
                        || hardTurnTime > 2.0 {
                // (2 s of hard turning without shaking it off the bow = a creature on top of us, not a rock)
                // dodging for ages / turned a lot: it's moving with us. Stop circling and outrun it.
                recorder?.log(String(format: "dodge not working after %.1fs (turned %.0f°, %.1fs of it hard) — it's following us: outrunning straight for 6 s",
                                     now - dodgeStartT, abs(headingDebt - dodgeStartDebt) * cfg.turnRate, hardTurnTime))
                lastAvoidSide = avoidDir; lastDodgeEndT = now
                avoidDir = 0
                outrunUntil = now + 6
                emit(.dodge, "Something kept following — outrunning it", "Straight ahead at full speed for 6 s instead of circling.")
                return [.up]
            } else {
                var k: Set<Key> = [.up]
                var kind = TurnKind.tap
                let hard = p.nearThreat > cfg.emergencyThreat
                if hard { hardTurnTime += dt }
                if hard { k.insert(dk); kind = .held; lastSteerText = String(format: "ROCK CLOSE %.0f%% — hard %@", p.nearThreat * 100, avoidDir < 0 ? "left" : "right") }
                else if now < pulseUntil { k.insert(dk); lastSteerText = "dodging \(avoidDir < 0 ? "left" : "right")" }
                else if now < pulseUntil + cfg.settle { lastSteerText = "dodging — letting the camera catch up" }
                else if !clearNow { pulseUntil = now + cfg.pulse; k.insert(dk); lastSteerText = "dodging \(avoidDir < 0 ? "left" : "right")" }
                // never turn more than ~200° in one dodge (no circling round an island)
                if abs(headingDebt) * cfg.turnRate > 200 { k = [.up] }
                track(k, dt: dt, kind: kind)
                return k
            }
        }

        // back on the original heading once the rock is behind us: wait until nothing has blocked us for a couple of
        // seconds, then keep turning back for as long as nothing blocks the way (faint readings don't interrupt it)
        // The way back has to be clear far ahead too, otherwise we'd turn straight back toward the rock we just dodged,
        // see it again, dodge again… (that loop is what kept adding right turns and ended in circles).
        var mayReturn = false
        if abs(headingDebt) > 0.12, now - lastBlockedT > cfg.clearBeforeReturn {
            let wb = wayBack(p)
            // once turning back, only a clearly blocked way stops it (no stop-start on borderline readings)
            let farClear = wb.farCost <= (returning ? cfg.threatOn : cfg.returnBlock)
            if !wb.near {
                returnHeldSince = nil
            } else if farClear {
                if let hs = returnHeldSince { recorder?.log(String(format: "way back clear after %.1fs — turning back onto course", now - hs)) }
                returnHeldSince = nil; mayReturn = true
            } else {
                if returnHeldSince == nil {
                    returnHeldSince = now
                    if now - lastHoldLogT > 3 {
                        lastHoldLogT = now
                        recorder?.log(String(format: "holding this heading (offset %+.2fs) — rock still in the way back (cost %.2f), turning back once it's passed", headingDebt, wb.farCost))
                    }
                }
                if let hs = returnHeldSince, now - hs > cfg.returnWaitMax { mayReturn = true; if !returnForced { returnForced = true; recorder?.log("way back still not clear after \(Int(cfg.returnWaitMax))s — turning back anyway") } }
            }
        } else if abs(headingDebt) <= 0.12 {
            returnHeldSince = nil; returnForced = false
        }
        returning = mayReturn
        if mayReturn {
            if abs(debtCont) > 0.08 {
                // undo long presses with one long press
                let dk: Key = debtCont > 0 ? .left : .right
                let k: Set<Key> = [.up, dk]
                track(k, dt: dt, kind: .held)
                lastSteerText = String(format: "back on course %@ (%.1fs to go)", dk == .left ? "←" : "→", abs(headingDebt))
                return k
            }
            if abs(debtTap) > 0.12 {
                // undo taps with the same tap-and-pause rhythm
                let dk: Key = debtTap > 0 ? .left : .right
                if now >= returnTapUntil + cfg.settle { returnTapUntil = now + min(cfg.pulse, abs(debtTap)) }
                var k: Set<Key> = [.up]
                if now < returnTapUntil { k.insert(dk) }
                track(k, dt: dt, kind: .tap)
                lastSteerText = String(format: "back on course %@ in taps (%.1fs to go)", dk == .left ? "←" : "→", abs(headingDebt))
                return k
            }
        }

        lastSteerText = abs(headingDebt) > 0.12 ? String(format: "straight — rock still in the way back (%@), turning back %.1fs when it's passed", headingDebt > 0 ? "left" : "right", abs(headingDebt)) : "straight"
        analyzer.preferredX = nil
        _ = w
        return [.up]
    }

    /// Where the original heading is on screen: share of the picture width left (−) / right (+) of straight ahead, capped.
    private func originalHeadingD() -> Double {
        let deg = max(-60, min(60, headingDebt * cfg.turnRate))      // + = we're pointing right of course
        return max(-0.4, min(0.4, -tan(deg * .pi / 180) * cfg.focal))
    }

    /// Is the way back to the original heading clear?
    /// near: nothing close in the arc we'd swing through; far: the heading we'd end up on is clear all the way out.
    private func wayBack(_ p: PlanResult) -> (near: Bool, farCost: Double) {
        guard !p.candidates.isEmpty, !p.obsCosts.isEmpty, !p.nearCosts.isEmpty else { return (true, 0) }
        let ox = p.candidates[p.straight]
        let span = p.candidates.count > 1 ? (p.candidates[1] - p.candidates[0]) / 0.04 : 320
        let target = originalHeadingD()
        let turningLeft = target < 0
        var near = true, farCost = 0.0
        for (k, vx) in p.candidates.enumerated() {
            let d = (vx - ox) / span
            let toward = turningLeft ? (d <= 0 && d >= -0.18) : (d >= 0 && d <= 0.18)
            if toward && p.nearCosts[k] > cfg.threatOn { near = false }
            if abs(d - target) <= 0.045 { farCost = max(farCost, p.obsCosts[k]) }
        }
        return (near, farCost)
    }

    /// Best (cheapest) heading on each side. A heading costs: how blocked its path is, how sharp the turn is,
    /// and how far it would take us from the original heading — so after dodging right, a left way round is preferred.
    private func sideScores(_ p: PlanResult) -> (left: Double, right: Double, openL: Double, openR: Double) {
        let ox = p.candidates[p.straight]
        let span = p.candidates.count > 1 ? (p.candidates[1] - p.candidates[0]) / 0.04 : 320  // image width in px
        let theta = headingDebt * cfg.turnRate
        var bestL = Double.infinity, bestR = Double.infinity, sumL = 0.0, nL = 0.0, sumR = 0.0, nR = 0.0
        for (k, vx) in p.candidates.enumerated() {
            let d = (vx - ox) / span
            let ang = atan(d / cfg.focal) * 180 / .pi        // this heading relative to where we point now
            let offCourse = abs(theta + ang)                  // …and relative to the original heading
            let score = p.obsCosts[k] + 0.10 * abs(d) + 0.25 * offCourse / 90
            if d <= -0.08 && d >= -0.7 { bestL = min(bestL, score); sumL += p.obsCosts[k]; nL += 1 }
            if d >= 0.08 && d <= 0.7 { bestR = min(bestR, score); sumR += p.obsCosts[k]; nR += 1 }
        }
        return (bestL, bestR, nL > 0 ? sumL / nL : 1, nR > 0 ? sumR / nR : 1)
    }

    /// Which way to dodge: the side with the cheapest clear heading (see sideScores).
    /// On a near-tie: back toward the original heading, else the side with more open water, else alternate.
    private func chooseSide(_ p: PlanResult, now: Double = CACurrentMediaTime()) -> Int {
        guard !p.obsCosts.isEmpty, !p.candidates.isEmpty else { return headingDebt > 0 ? -1 : 1 }
        let s = sideScores(p)
        lastSideText = String(format: "left %.2f vs right %.2f", s.left, s.right)
        // just finished a dodge? keep that side only on a near-tie (stops right-left-right flicker, never forces a hard way round)
        if lastAvoidSide != 0 && now - lastDodgeEndT < 2.5 {
            let same = lastAvoidSide < 0 ? s.left : s.right, other = lastAvoidSide < 0 ? s.right : s.left
            if same <= other + 0.05 { return lastAvoidSide }
        }
        let side: Int
        if abs(s.left - s.right) >= 0.03 { side = s.left < s.right ? -1 : 1 }
        else if abs(headingDebt) > 0.1 { side = headingDebt > 0 ? -1 : 1 }
        else if abs(s.openL - s.openR) > 0.02 { side = s.openL < s.openR ? -1 : 1 }
        else { tieFlip = -tieFlip; side = tieFlip }
        lastAvoidSide = side
        return side
    }

    private func track(_ k: Set<Key>, dt: Double, kind: TurnKind = .held) {
        guard k.contains(.up) else { return }   // reversing turns don't count
        var d = 0.0
        if k.contains(.right) { d = dt } else if k.contains(.left) { d = -dt }
        if d == 0 { return }
        absTurn += d
        if kind == .tap { debtTap += d } else { debtCont += d }
        let cap = 180 / max(5, cfg.turnRate)
        debtCont = max(-cap, min(cap, debtCont)); debtTap = max(-cap, min(cap, debtTap))
    }

    /// -1 if the left half of the possible headings is clearer, +1 if the right half is.
    /// When they're the same (often: nothing seen at all) it turns back toward the original heading, else alternates —
    /// it used to say "right" on every tie.
    private func sideWithLessCost(_ p: PlanResult) -> Double {
        var lm = 0.0, rm = 0.0
        if !p.obsCosts.isEmpty {
            let s = p.straight
            let l = p.obsCosts[..<s].suffix(10), r = p.obsCosts[(s + 1)...].prefix(10)
            lm = l.isEmpty ? 1 : l.reduce(0, +) / Double(l.count)
            rm = r.isEmpty ? 1 : r.reduce(0, +) / Double(r.count)
        }
        if abs(lm - rm) > 0.02 { return lm < rm ? -1 : 1 }
        if abs(headingDebt) > 0.1 { return headingDebt > 0 ? -1 : 1 }
        tieFlip = -tieFlip
        return Double(tieFlip)
    }

    // MARK: key test (proves the keys reach the boat and measures the turn rate)

    private var keyTestYaw: [String: [Double]] = [:]
    private var keyTestMotion: [String: [Double]] = [:]
    private var keyTestStarted = false

    private func beginKeyTest() {
        keyTestYaw = [:]; keyTestMotion = [:]; keyTestStarted = false
    }

    private var lastRawSave = 0.0
    private func runKeyTest(_ a: Analysis, now: Double, raw: RawFrame) {
        let front = FrontTracker.shared.robloxInFront
        let idle = UserActivity.secondsSinceMouse()
        if !keyTestStarted && (!front || !inBoatStable || idle < 3) {
            keys.releaseAll()
            lastSteerText = !front ? "waiting for Roblox to be in front" : (!inBoatStable ? "waiting for you to sit in the boat" : "starts 3 s after you let go of the mouse")
            if now - runStart > 300 { recorder?.log("key test gave up: front=\(front) inBoat=\(inBoatStable)"); stop(reason: "key test timeout", title: "Key test gave up — you weren't in a boat with Roblox in front") }
            return
        }
        if !front { keys.releaseAll(); recorder?.log("key test aborted: Roblox left the front"); maneuver = nil; stop(reason: "key test aborted", title: "Key test stopped — Roblox left the front"); return }
        if !keyTestStarted {
            keyTestStarted = true
            maneuver = Maneuver(name: "keytest", phases: [([], 2), ([.up], 3), ([.up, .left], 3), ([.up], 3), ([.up, .right], 3), ([.up], 2), ([], 2)], start: now)
        }
        guard let m = maneuver, let k = m.keys(at: now) else {
            keys.releaseAll()
            var report = "KEY TEST RESULT\n"
            for name in ["idle", "↑", "↑←", "↑→", "end"] {  // ↑ = both straight phases
                let y = keyTestYaw[name] ?? [], mo = keyTestMotion[name] ?? []
                let ym = y.isEmpty ? 0 : y.reduce(0, +) / Double(y.count)
                let mm = mo.isEmpty ? 0 : mo.reduce(0, +) / Double(mo.count)
                report += String(format: "  %-5@ frames=%3d motion=%.4f yaw=%+.2f px/frame\n", name as NSString, y.count, mm, ym)
            }
            recorder?.log(report)
            maneuver = nil
            stop(reason: "key test finished", title: "Key test finished")
            return
        }
        let name: String
        switch k { case []: name = now - m.start < 5 ? "idle" : "end"; case [.up]: name = "↑"; case [.up, .left]: name = "↑←"; default: name = "↑→" }
        if now - lastRawSave > 0.25, let r = recorder, let img = DebugDraw.cgImage(raw: raw, width: 640) {
            lastRawSave = now
            r.saveImage(img, name: String(format: "raw%05.2f-%@", now - m.start, name == "↑←" ? "L" : name == "↑→" ? "R" : name == "↑" ? "U" : "0"))
        }
        // skip the first second of each phase (boat speeding up / camera catching up)
        var acc = m.start, phaseStart = m.start
        for (_, d) in m.phases { if now < acc + d { phaseStart = acc; break }; acc += d }
        if now - phaseStart > 1.0 {
            keyTestYaw[name, default: []].append(a.yawShift)
            keyTestMotion[name, default: []].append(a.motionRel)
        }
        keys.set(k)
        lastSteerText = "key test: \(name)"
    }

    // MARK: status + safety

    private func watchdog() {
        let now = CACurrentMediaTime()
        if !keys.held.isEmpty && (now - lastFrameT > 1.0 || !FrontTracker.shared.robloxInFront) {
            keys.releaseAll()
            recorder?.log("watchdog: released keys (no frames or Roblox not in front)")
        }
        if running && now - lastFrameT > 3 && !capture.running { capture.start() }
        if now - lastStatusT > 0.5 { pushStatus(force: true) }
    }

    private func pushStatus(force: Bool = false) {
        let now = CACurrentMediaTime()
        if !force && now - lastStatusT < 0.25 { return }
        lastStatusT = now
        var s = PilotStatus()
        s.state = state
        let a = lastAnalysis
        let dl = (a?.hudHidden ?? false) ? "? (menu hidden)" : ((a?.danger ?? -1) < 0 ? "?" : (a!.danger == 6 ? "6 (????)" : "\(a!.danger)"))
        let banner = now - lastBannerT < 4 ? lastBanner : "—"
        let idle = UserActivity.secondsSinceMouse()
        s.line2 = "Danger \(dl)  ·  In boat \(inBoatStable ? "yes" : "no")  ·  Roblox in front \(FrontTracker.shared.robloxInFront ? "yes" : "no")  ·  Banner: \(banner)"
        let held = keys.held.map(\.symbol).sorted().joined()
        var l3 = "Keys: \(held.isEmpty ? "none" : held)  ·  \(lastSteerText)"
        if running && idle < cfg.userIdleSeconds { l3 += String(format: "  ·  drives %.0fs after you let go of the mouse", cfg.userIdleSeconds - idle) }
        s.line3 = l3
        s.running = running
        s.found = foundName
        s.holdingFor = holdingFor
        s.danger = dl
        s.inBoat = inBoatStable
        s.robloxFront = FrontTracker.shared.robloxInFront
        s.banner = banner
        s.keysHeld = held
        s.steering = lastSteerText
        if running && idle < cfg.userIdleSeconds && state != .arrived { s.handsOffIn = cfg.userIdleSeconds - idle }
        s.runDir = recorder?.dir.path ?? ""
        s.lastFrameAge = lastFrameT > 0 ? now - lastFrameT : 99
        s.dangerLevel = a?.danger ?? -1
        s.hudHidden = a?.hudHidden ?? false
        s.headingDeg = headingDebt * cfg.turnRate
        s.sailingSecs = sailingSecs; s.level6Secs = level6Secs; s.dodges = dodges; s.eventsSeen = eventsSeen
        if cfg.patrolMinutes > 0 {
            if !patrolActive { s.patrolText = "Patrol: waiting to reach level 6" }
            else { s.patrolText = String(format: "Patrol: %@ — %.1f of %@ out", patrolInward ? "heading back to the edge" : "heading out", max(0, patrolOut) / 60, fmtMinutes(cfg.patrolMinutes)) }
        }
        DispatchQueue.main.async { self.onStatus?(s) }
    }
}

/// Writes a log and a picture of what the pilot saw about once a second, so runs can be checked afterwards.
final class RunRecorder {
    let dir: URL
    private var buffer = ""
    private var lastFlush = CACurrentMediaTime()
    init() {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Helmsman/runs")
        dir = base.appendingPathComponent(f.string(from: Date()))
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    func log(_ s: String) {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"
        buffer += "\(f.string(from: Date())) \(s)\n"
        if CACurrentMediaTime() - lastFlush > 2 { flush() }
    }
    func flush() {
        guard !buffer.isEmpty else { return }
        let url = dir.appendingPathComponent("log.txt")
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(buffer.data(using: .utf8)!); try? h.close() }
        else { try? buffer.write(to: url, atomically: true, encoding: .utf8) }
        buffer = ""; lastFlush = CACurrentMediaTime()
    }
    func saveImage(_ img: CGImage, name: String) {
        DebugDraw.write(img, to: dir.appendingPathComponent("\(name).jpg").path, jpeg: true)
    }
}
