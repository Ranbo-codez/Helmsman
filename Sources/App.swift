import AppKit
import SwiftUI
import Carbon

/// ⌃⌥H anywhere (even with Roblox in front) starts/stops the autopilot. Needs no permission.
final class HotKey {
    static var action: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { HotKey.action?() }
            return noErr
        }, 1, &spec, nil, &handler)
        let id = EventHotKeyID(signature: OSType(0x484C_4D4E), id: 1)
        RegisterEventHotKey(UInt32(kVK_ANSI_H), UInt32(controlKey | optionKey), id, GetApplicationEventTarget(), 0, &ref)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let pilot = Pilot()
    let settings = AppSettings()
    var model: AppModel!
    var window: NSWindow!
    var hotKey: HotKey?
    var statusItem: NSStatusItem?
    var signalSources: [DispatchSourceSignal] = []
    let args = CommandLine.arguments
    private var lastIconState: PilotState?

    func applicationDidFinishLaunching(_ n: Notification) {
        let snapshot = args.firstIndex(of: "--snapshot").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        if snapshot != nil { settings.readOnly = true }
        model = AppModel(pilot: pilot, settings: settings, preview: snapshot != nil)

        // command-line overrides (testing)
        if args.contains("--nodebug") { pilot.cfg.saveDebug = false }
        if let i = args.firstIndex(of: "--duration"), i + 1 < args.count, let d = Double(args[i + 1]) { pilot.queue.async { self.pilot.stopAfter = d } }
        if let i = args.firstIndex(of: "--turnrate"), i + 1 < args.count, let d = Double(args[i + 1]) { pilot.cfg.turnRate = d }
        if args.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
        if args.contains("--light") { NSApp.appearance = NSAppearance(named: .aqua) }

        buildMenus()
        buildWindow()
        model.refreshPermissions()

        if let path = snapshot { renderSnapshot(to: path); return }

        installSafety()
        _ = FrontTracker.shared
        hotKey = HotKey()
        HotKey.action = { [weak self] in self?.model.toggle() }

        pilot.onStatus = { [weak self] s in self?.model.show(s); self?.updateStatusItem() }
        pilot.onActivity = { [weak self] a in self?.model.record(a) }
        updateStatusItemVisibility()
        let prevChange = settings.onChange
        settings.onChange = { [weak self] in prevChange?(); self?.updateStatusItemVisibility() }

        // load the text reader now so the first banner check is instant
        DispatchQueue.global(qos: .userInitiated).async { BannerReader.warmUp() }
        pilot.startCapture()

        if args.contains("--autostart") || args.contains("--keytest") {
            let test = args.contains("--keytest")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.model.start(keyTest: test) }
        }
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.model.refreshPermissions() }
    }

    func applicationWillTerminate(_ n: Notification) { pilot.keys.releaseAllHard() }
    /// With the menu bar icon on, closing the window keeps Helmsman sailing in the background.
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { !settings.menuBarIcon }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showWindow(); return true }

    // MARK: window

    private func buildWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 680),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "Helmsman"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 780, height: 580)
        window.delegate = self
        let host = NSHostingView(rootView: RootView().environmentObject(model))
        window.contentView = host
        if model.preview {
            // snapshot: off-screen, never takes focus (it must not pull Roblox out of the front during a sail)
            NSApp.setActivationPolicy(.accessory)
            window.setFrameOrigin(NSPoint(x: -8000, y: -8000))
            window.orderFrontRegardless()
            return
        }
        window.setFrameAutosaveName("HelmsmanMain")
        if !window.setFrameUsingName("HelmsmanMain") { window.center() }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func showWindow() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: menus

    private func buildMenus() {
        let main = NSMenu()

        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Helmsman", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(item("Settings…", #selector(showSettings), ","))
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Helmsman", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Helmsman", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let sailItem = NSMenuItem(); main.addItem(sailItem)
        let sail = NSMenu(title: "Sailing")
        sail.delegate = self
        sail.addItem(item("Start", #selector(toggleSailing), "r"))
        sail.addItem(item("Run Key Test", #selector(keyTest), ""))
        sail.addItem(.separator())
        sail.addItem(item("Open Runs Folder", #selector(openRuns), ""))
        sailItem.submenu = sail

        let viewItem = NSMenuItem(); main.addItem(viewItem)
        let view = NSMenu(title: "View")
        for (i, t) in Tab.allCases.enumerated() {
            let it = item(t.rawValue, #selector(selectTab(_:)), "\(i + 1)")
            it.tag = i
            view.addItem(it)
        }
        viewItem.submenu = view

        let winItem = NSMenuItem(); main.addItem(winItem)
        let win = NSMenu(title: "Window")
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        win.addItem(.separator())
        win.addItem(item("Helmsman", #selector(showWindow), "0"))
        winItem.submenu = win
        NSApp.windowsMenu = win

        NSApp.mainMenu = main
    }

    private func item(_ title: String, _ sel: Selector, _ key: String) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        it.target = self
        return it
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        // Sailing menu / status-item menu: keep Start/Stop and the state line current
        for it in menu.items where it.action == #selector(toggleSailing) { it.title = model.status.running ? "Stop" : "Start" }
        if menu === statusItem?.menu {
            menu.items.first?.title = statusLine()
        }
    }

    @objc func showSettings() { model.tab = .settings; showWindow() }
    @objc func toggleSailing() { model.toggle() }
    @objc func keyTest() { if !model.status.running { model.start(keyTest: true) } }
    @objc func openRuns() { model.openRuns() }
    @objc func selectTab(_ sender: NSMenuItem) { model.tab = Tab.allCases[sender.tag]; if model.tab == .activity { model.unseenImportant = 0 }; showWindow() }

    // MARK: menu bar icon

    private func updateStatusItemVisibility() {
        if settings.menuBarIcon && statusItem == nil {
            let si = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            let menu = NSMenu()
            menu.delegate = self
            let header = NSMenuItem(title: "Helmsman", action: nil, keyEquivalent: ""); header.isEnabled = false
            menu.addItem(header)
            menu.addItem(.separator())
            let toggle = item("Start", #selector(toggleSailing), "h"); toggle.keyEquivalentModifierMask = [.control, .option]
            menu.addItem(toggle)
            menu.addItem(item("Open Helmsman", #selector(showWindow), ""))
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit Helmsman", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
            si.menu = menu
            statusItem = si
            lastIconState = nil
            updateStatusItem()
        } else if !settings.menuBarIcon, let si = statusItem {
            NSStatusBar.system.removeStatusItem(si)
            statusItem = nil
        }
    }

    private func updateStatusItem() {
        guard let si = statusItem, lastIconState != model.status.state else { return }
        lastIconState = model.status.state
        let name: String
        switch model.status.state {
        case .sailing, .keyTest: name = "sailboat.fill"
        case .arrived: name = "flag.checkered"
        case .holding: name = "exclamationmark.triangle.fill"
        case .yielding, .notFront, .waitingBoat: name = "pause.circle"
        case .stopped: name = "sailboat"
        }
        let img = NSImage(systemSymbolName: name, accessibilityDescription: "Helmsman: \(model.status.state.short)")
        img?.isTemplate = true
        si.button?.image = img
        si.button?.toolTip = statusLine()
    }

    private func statusLine() -> String {
        let s = model.status
        var t = "Helmsman — \(s.state.short)"
        if s.dangerLevel > 0 { t += " · danger \(s.dangerLevel)" }
        if s.state == .arrived && !s.found.isEmpty { t = "Helmsman — \(s.found) found" }
        return t
    }

    // MARK: snapshot (renders the window to a PNG for checking the layout, then quits)

    private func renderSnapshot(to path: String) {
        let tabName = args.firstIndex(of: "--tab").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "status"
        model.tab = Tab.allCases.first { $0.rawValue.lowercased().hasPrefix(tabName.lowercased()) } ?? .status
        var st = PilotStatus()
        let sailing = args.contains("--fake-sailing")
        st.state = sailing ? .sailing : .stopped
        st.running = sailing
        st.lastFrameAge = 0.1; st.danger = "6 (????)"; st.dangerLevel = 6; st.inBoat = true; st.robloxFront = true; st.banner = "<Rough Sea>"
        st.keysHeld = sailing ? "↑←" : ""; st.steering = "dodging left"; st.headingDeg = -14
        st.sailingSecs = 1265; st.level6Secs = 840; st.dodges = 23; st.eventsSeen = 3
        if args.contains("--patrol") { settings.patrolEnabled = true }   // readOnly: not saved
        if sailing && settings.patrolEnabled { st.patrolText = "Patrol: heading out — 1.4 of 3 min out" }
        model.status = st
        let now = Date()
        let samples: [(Double, ActivityKind, String, String, Bool)] = [
            (-1500, .start, "Started", "Drives once you're in a boat with Roblox in front and your hands off the mouse.", false),
            (-1490, .resume, "Sailing", "Straight ahead = the way the boat points now.", false),
            (-1300, .dodge, "Dodged left", "Rock ahead, 32% of the way to the bow — left was clearer.", false),
            (-1100, .seaEvent, "Rough Sea — driving past", "Seen in the banner at the top: <Rough Sea>", false),
            (-900, .pause, "Paused — you touched the mouse", "Drives again 6 s after you let go.", true),
            (-880, .resume, "Sailing", "Straight ahead = the way the boat points now.", false),
            (-700, .turn, "Turned round — danger level fell to 5", "Heading land was getting closer, so it turned right to get back to deeper water.", false),
            (-400, .hold, "Holding still — Terrorshark appeared", "You can't outrun it, so every key is released. Sit in a boat afterwards and it carries on.", false),
            (-390, .died, "Left the boat — probably killed by the Terrorshark", "Sit in a boat again and it carries on by itself.", false),
            (-200, .resume, "Sailing", "Straight ahead = the way the boat points now.", false),
            (-60, .target, "Prehistoric Island found — boat stopped", "Seen in the banner: <Prehistoric Island>  ·  21 min sailing · 14 min in level 6 · 23 dodges", false),
        ]
        for (dt, k, t, d, u) in samples { model.record(Activity(date: now.addingTimeInterval(dt), kind: k, title: t, detail: d, byUser: u)) }
        if model.tab == .activity { model.unseenImportant = 0 }
        if let sz = args.firstIndex(of: "--size").flatMap({ $0 + 1 < args.count ? args[$0 + 1] : nil }) {
            let p = sz.split(separator: "x").compactMap { Double($0) }
            if p.count == 2 { window.setContentSize(NSSize(width: p[0], height: p[1])) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            let v = self.window.contentView!.superview ?? self.window.contentView!
            v.layoutSubtreeIfNeeded()
            if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            exit(0)
        }
    }

    // MARK: safety

    private func installSafety() {
        for sig in [SIGINT, SIGTERM, SIGHUP, SIGQUIT] {
            signal(sig, SIG_IGN)
            let s = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            s.setEventHandler { [weak self] in self?.pilot.keys.releaseAllHard(); exit(0) }
            s.resume()
            signalSources.append(s)
        }
        atexit { appKeysForExit?.releaseAllHard() }
        appKeysForExit = pilot.keys
    }
}

var appKeysForExit: KeyController?

func runApp() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
