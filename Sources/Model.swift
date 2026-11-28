import Foundation
import AppKit
import ApplicationServices
import UserNotifications

enum Tab: String, CaseIterable, Identifiable {
    case status = "Status", activity = "Activity", events = "Sea Events", settings = "Settings"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .status: return "sailboat"
        case .activity: return "list.bullet.rectangle.portrait"
        case .events: return "water.waves"
        case .settings: return "gearshape"
        }
    }
}

/// What the window shows. Lives on the main thread; the pilot reports into it.
final class AppModel: ObservableObject {
    let pilot: Pilot
    let settings: AppSettings
    @Published var status = PilotStatus()
    @Published var activity: [Activity] = []
    @Published var tab: Tab = .status
    @Published var screenOK = true
    @Published var axOK = true
    @Published var screenAsked = false
    @Published var eventsVersion = 0          // bumps when sea-event choices change
    @Published var unseenImportant = 0        // badge on Activity
    // view state (the SwiftUI @State macro isn't available without Xcode)
    @Published var activityEverything = false
    @Published var confirmClear = false
    @Published var confirmReset = false

    private let store = ActivityStore()
    private let voice = Voice()
    let alarm = Alarm()
    private var framesSeen = false
    private var energy: NSObjectProtocol?
    /// previews/snapshots: nothing is saved, nothing is spoken
    let preview: Bool

    init(pilot: Pilot, settings: AppSettings, preview: Bool = false) {
        self.pilot = pilot
        self.settings = settings
        self.preview = preview
        if !preview { activity = store.load() }
        settings.onChange = { [weak self] in self?.applySettings() }
        applySettings()
    }

    // MARK: settings → pilot

    func applySettings() {
        let s = settings
        // read on the main thread, hand plain values to the pilot's queue
        let patrol = s.patrolEnabled ? s.patrolMinutes : 0
        let stopAfter: Double? = s.stopAfterMinutes > 0 ? Double(s.stopAfterMinutes) * 60 : nil
        let idle = s.handsOffSeconds, debug = s.saveDebug, stay = s.stayInLevel6
        pilot.queue.async { [pilot] in
            pilot.cfg.userIdleSeconds = idle
            pilot.cfg.saveDebug = debug
            pilot.cfg.stayInLevel6 = stay
            pilot.cfg.patrolMinutes = patrol
            pilot.stopAfter = stopAfter
        }
        if s.notify && !preview { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
    }

    // MARK: control

    var running: Bool { status.running }

    func toggle() { status.running ? stop() : start(keyTest: false) }

    func start(keyTest: Bool) {
        guard screenOK && axOK else { tab = .status; return }
        alarm.stop()
        if !pilot.capture.running { pilot.startCapture() }
        if !keyTest && settings.keepRuns > 0 { RunsFolder.prune(keep: max(1, settings.keepRuns - 1)) }
        energy = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled, .latencyCritical], reason: "Driving the boat")
        pilot.start(keyTest: keyTest)
    }

    func stop() {
        alarm.stop()
        pilot.stop(reason: "user pressed stop", title: "Stopped — you pressed Stop", byUser: true)
        endEnergy()
    }

    private func endEnergy() { if let e = energy { ProcessInfo.processInfo.endActivity(e); energy = nil } }

    // MARK: status

    func show(_ s: PilotStatus) {
        if s.lastFrameAge < 3 { framesSeen = true }
        if status.running && !s.running { endEnergy() }
        status = s
        writeStatusFile(s)
    }

    /// Latest reason the boat stopped or let go of the keys for a sea event.
    var lastStop: Activity? {
        activity.last { [.stop, .target, .hold, .died].contains($0.kind) }
    }

    // MARK: activity

    func record(_ a: Activity) {
        activity.append(a)
        if activity.count > ActivityStore.maxItems { activity.removeFirst(activity.count - ActivityStore.maxItems) }
        if a.important && tab != .activity { unseenImportant += 1 }
        guard !preview else { return }
        store.save(activity)
        announce(a)
    }

    func clearActivity() {
        activity.removeAll()
        unseenImportant = 0
        if !preview { store.save([]) }
    }

    /// Voice, alarm and notification for one activity line, as chosen in Settings.
    private func announce(_ a: Activity) {
        let s = settings
        switch a.kind {
        case .target:
            NSApp.requestUserAttention(.criticalRequest)
            if s.speakStops { voice.say(a.title.replacingOccurrences(of: " — ", with: ". ") + ".", volume: s.voiceVolume) }
            alarm.ring(sound: s.alarmSound, untilMouse: s.alarmUntilMouse, count: s.alarmCount, volume: s.alarmVolume, delay: s.speakStops ? 2.6 : 0.2)
            notify(a)
        case .hold, .died:
            if s.speakStops { voice.say(spoken(a), volume: s.voiceVolume) }
            notify(a)
        case .stop:
            if !a.byUser {
                if s.speakStops { voice.say(spoken(a), volume: s.voiceVolume) }
                notify(a)
            }
        case .pause, .resume:
            if s.speakPauses && a.kind == .pause { voice.say(spoken(a), volume: s.voiceVolume) }
        case .seaEvent:
            if s.speakEvents { voice.say(spoken(a), volume: s.voiceVolume) }
        case .warning:
            if s.speakStops && a.title.hasPrefix("Lost sight") { voice.say(spoken(a), volume: s.voiceVolume) }
        default: break
        }
    }

    /// "Holding still — Terrorshark appeared" → "Holding still. Terrorshark appeared."
    private func spoken(_ a: Activity) -> String {
        a.title.replacingOccurrences(of: " — ", with: ". ").replacingOccurrences(of: "Roblox isn't", with: "Roblox is not") + "."
    }

    private func notify(_ a: Activity) {
        guard settings.notify else { return }
        let c = UNMutableNotificationContent()
        c.title = a.title
        c.body = a.detail
        c.sound = nil   // the alarm/voice already makes the noise
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: a.id.uuidString, content: c, trigger: nil))
    }

    func testAlarm() {
        Alarm.play(settings.alarmSound, volume: settings.alarmVolume)
    }

    func testVoice() {
        voice.say("Prehistoric Island found. Boat stopped.", volume: settings.voiceVolume)
    }

    // MARK: permissions

    func refreshPermissions() {
        let env = ProcessInfo.processInfo.environment
        let fake = env["HELMSMAN_FAKE_NO_PERMS"] != nil, fakeOK = env["HELMSMAN_FAKE_PERMS_OK"] != nil
        let screen = fakeOK || (!fake && (CGPreflightScreenCaptureAccess() || framesSeen))
        let ax = fakeOK || (!fake && AXIsProcessTrusted())
        if screen != screenOK { screenOK = screen }
        if ax != axOK { axOK = ax }
    }

    func allowScreen() {
        screenAsked = true
        CGRequestScreenCaptureAccess()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        refreshPermissions()
    }

    func allowAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    func reopen() {
        let path = Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open -n \"\(path)\""]
        try? p.run()
        NSApp.terminate(nil)
    }

    func openRuns() {
        try? FileManager.default.createDirectory(at: RunsFolder.url, withIntermediateDirectories: true)
        if !status.runDir.isEmpty, FileManager.default.fileExists(atPath: status.runDir) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: status.runDir)])
        } else {
            NSWorkspace.shared.open(RunsFolder.url)
        }
    }

    // MARK: status file (for checking from Terminal)

    private var lastStatusWrite = Date.distantPast
    private func writeStatusFile(_ s: PilotStatus) {
        guard !preview, Date().timeIntervalSince(lastStatusWrite) > 1 else { return }
        lastStatusWrite = Date()
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Helmsman")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let perms = "Screen Recording: \(screenOK ? "allowed" : "NOT allowed")  ·  Accessibility (to press keys): \(axOK ? "allowed" : "NOT allowed")"
        let last = lastStop.map { "last stop: \($0.title) (\($0.date))" } ?? "last stop: —"
        let text = "\(Date())\nstate: \(s.state.rawValue)\n\(s.line2)\n\(s.line3)\n\(s.patrolText)\nframeAge: \(String(format: "%.1f", s.lastFrameAge))s\n\(perms)\n\(last)\nrun: \(s.runDir)\n"
        try? text.write(to: dir.appendingPathComponent("status.txt"), atomically: true, encoding: .utf8)
    }
}
