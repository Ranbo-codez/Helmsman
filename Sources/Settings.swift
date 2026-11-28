import Foundation
import AppKit
import AVFoundation

/// Everything you can change in Settings, saved between launches.
final class AppSettings: ObservableObject {
    private let d = UserDefaults.standard
    /// Called after any change (the app pushes the new values to the pilot).
    var onChange: (() -> Void)?

    // Voice
    @Published var speakStops: Bool { didSet { save(speakStops, "speakStops") } }
    @Published var speakPauses: Bool { didSet { save(speakPauses, "speakPauses") } }
    @Published var speakEvents: Bool { didSet { save(speakEvents, "speakEvents") } }
    @Published var voiceVolume: Double { didSet { save(voiceVolume, "voiceVolume") } }
    // Target alarm
    @Published var alarmSound: String { didSet { save(alarmSound, "alarmSound") } }
    @Published var alarmUntilMouse: Bool { didSet { save(alarmUntilMouse, "alarmUntilMouse") } }
    @Published var alarmCount: Int { didSet { save(alarmCount, "alarmCount") } }
    @Published var alarmVolume: Double { didSet { save(alarmVolume, "alarmVolume") } }
    @Published var notify: Bool { didSet { save(notify, "notify") } }
    // Course
    @Published var patrolEnabled: Bool { didSet { save(patrolEnabled, "patrolEnabled") } }
    @Published var patrolMinutes: Double { didSet { save(patrolMinutes, "patrolMinutes") } }
    @Published var stayInLevel6: Bool { didSet { save(stayInLevel6, "stayInLevel6") } }
    // Driving
    @Published var handsOffSeconds: Double { didSet { save(handsOffSeconds, "handsOffSeconds") } }
    @Published var stopAfterMinutes: Int { didSet { save(stopAfterMinutes, "stopAfterMinutes") } }
    // Recording
    @Published var saveDebug: Bool { didSet { save(saveDebug, "saveDebug") } }
    @Published var keepRuns: Int { didSet { save(keepRuns, "keepRuns") } }
    // App
    @Published var menuBarIcon: Bool { didSet { save(menuBarIcon, "menuBarIcon") } }

    init() {
        let ud = UserDefaults.standard
        func b(_ k: String, _ v: Bool) -> Bool { ud.object(forKey: "set." + k) as? Bool ?? v }
        func n(_ k: String, _ v: Double) -> Double { ud.object(forKey: "set." + k) as? Double ?? v }
        func i(_ k: String, _ v: Int) -> Int { ud.object(forKey: "set." + k) as? Int ?? v }
        func s(_ k: String, _ v: String) -> String { ud.string(forKey: "set." + k) ?? v }
        speakStops = b("speakStops", true)
        speakPauses = b("speakPauses", false)
        speakEvents = b("speakEvents", false)
        voiceVolume = n("voiceVolume", 0.9)
        alarmSound = s("alarmSound", "Glass")
        alarmUntilMouse = b("alarmUntilMouse", true)
        alarmCount = i("alarmCount", 8)
        alarmVolume = n("alarmVolume", 1.0)
        notify = b("notify", false)
        patrolEnabled = b("patrolEnabled", false)
        patrolMinutes = n("patrolMinutes", 3)
        stayInLevel6 = b("stayInLevel6", true)
        handsOffSeconds = n("handsOffSeconds", 6)
        stopAfterMinutes = i("stopAfterMinutes", 0)
        saveDebug = b("saveDebug", true)
        keepRuns = i("keepRuns", 30)
        menuBarIcon = b("menuBarIcon", true)
    }

    /// Read-only copy for previews/snapshots: nothing it does is saved.
    var readOnly = false

    private func save(_ v: Any, _ k: String) {
        if !readOnly { d.set(v, forKey: "set." + k) }
        onChange?()
    }

    func resetToDefaults() {
        for k in d.dictionaryRepresentation().keys where k.hasPrefix("set.") { d.removeObject(forKey: k) }
        let fresh = AppSettings()
        speakStops = fresh.speakStops; speakPauses = fresh.speakPauses; speakEvents = fresh.speakEvents; voiceVolume = fresh.voiceVolume
        alarmSound = fresh.alarmSound; alarmUntilMouse = fresh.alarmUntilMouse; alarmCount = fresh.alarmCount; alarmVolume = fresh.alarmVolume
        notify = fresh.notify; patrolEnabled = fresh.patrolEnabled; patrolMinutes = fresh.patrolMinutes; stayInLevel6 = fresh.stayInLevel6
        handsOffSeconds = fresh.handsOffSeconds; stopAfterMinutes = fresh.stopAfterMinutes; saveDebug = fresh.saveDebug
        keepRuns = fresh.keepRuns; menuBarIcon = fresh.menuBarIcon
    }

    /// The macOS alert sounds (Glass, Hero, Submarine…).
    static let sounds: [String] = {
        let dir = "/System/Library/Sounds"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        let list = names.filter { $0.hasSuffix(".aiff") }.map { String($0.dropLast(5)) }.sorted()
        return list.isEmpty ? ["Glass"] : list
    }()
}

/// Spoken announcements.
final class Voice {
    private let synth = AVSpeechSynthesizer()
    func say(_ text: String, volume: Double) {
        let u = AVSpeechUtterance(string: text)
        u.volume = Float(max(0, min(1, volume)))
        synth.speak(u)
    }
}

/// The "target found" alarm: a sound repeated until you move the mouse (or a set number of times).
final class Alarm {
    private var timer: Timer?
    private var started = Date()
    private(set) var ringing = false

    func ring(sound: String, untilMouse: Bool, count: Int, volume: Double, delay: Double = 2.4) {
        stop()
        ringing = true
        started = Date()
        var rung = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.ringing else { return }
            self.timer = Timer.scheduledTimer(withTimeInterval: 1.1, repeats: true) { [weak self] _ in
                guard let self else { return }
                let elapsed = Date().timeIntervalSince(self.started)
                // you moved the mouse after it started ringing → you've heard it
                if untilMouse && elapsed > delay + 1.5 && UserActivity.secondsSinceMouse() < 1.0 { self.stop(); return }
                if (!untilMouse && rung >= count) || elapsed > 150 { self.stop(); return }
                Alarm.play(sound, volume: volume)
                rung += 1
            }
            self.timer?.fire()
        }
    }

    func stop() { timer?.invalidate(); timer = nil; ringing = false }

    static func play(_ name: String, volume: Double) {
        guard let s = NSSound(named: NSSound.Name(name)) ?? NSSound(named: "Glass") else { return }
        s.volume = Float(max(0, min(1, volume)))
        s.play()
    }
}

/// Old run folders are deleted beyond the number you keep (only Helmsman's own logs/pictures).
enum RunsFolder {
    static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Helmsman/runs")
    }

    static func prune(keep: Int) {
        let fm = FileManager.default
        guard keep > 0, let names = try? fm.contentsOfDirectory(atPath: url.path) else { return }
        // run folders are named yyyy-MM-dd_HH-mm-ss, so name order = time order
        let runs = names.filter { $0.range(of: #"^\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2}$"#, options: .regularExpression) != nil }.sorted()
        guard runs.count > keep else { return }
        for n in runs.prefix(runs.count - keep) { try? fm.removeItem(at: url.appendingPathComponent(n)) }
    }

    static var count: Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).filter { $0.first?.isNumber == true }.count
    }
}
