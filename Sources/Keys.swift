import Foundation
import CoreGraphics
import AppKit

/// The only four keys Helmsman ever presses.
enum Key: CGKeyCode, CaseIterable {
    case left = 123, right = 124, down = 125, up = 126
    var symbol: String { switch self { case .left: return "←"; case .right: return "→"; case .down: return "↓"; case .up: return "↑" } }
}

/// Presses and releases arrow keys exactly like a keyboard would (system-level key events).
/// Nothing else: no mouse, no typing, no access to the game.
final class KeyController {
    private let src = CGEventSource(stateID: .hidSystemState)
    private let lock = NSLock()
    private(set) var held: Set<Key> = []
    /// Checked before every key press; when false all keys are let go instead (e.g. Roblox isn't in front).
    var allowed: () -> Bool = { false }

    func set(_ want: Set<Key>) {
        lock.lock(); defer { lock.unlock() }
        let target = allowed() ? want : []
        for k in held.subtracting(target) { post(k, down: false) }
        for k in target.subtracting(held) { post(k, down: true) }
        held = target
    }

    func releaseAll() {
        lock.lock(); defer { lock.unlock() }
        for k in held { post(k, down: false) }
        held = []
    }

    /// Sends key-up for all four arrows even if we think they're already up (used when quitting).
    func releaseAllHard() {
        lock.lock(); defer { lock.unlock() }
        for k in Key.allCases { post(k, down: false) }
        held = []
    }

    private func post(_ k: Key, down: Bool) {
        guard let e = CGEvent(keyboardEventSource: src, virtualKey: k.rawValue, keyDown: down) else { return }
        e.flags = [.maskNumericPad, .maskSecondaryFn]   // what a real keyboard sets for arrow keys
        e.post(tap: .cghidEventTap)
    }
}

/// Watches which app is in front (updated on the main thread, readable from any thread).
final class FrontTracker {
    static let shared = FrontTracker()
    static let robloxID = "com.roblox.RobloxPlayer"
    private let lock = NSLock()
    private var front = false
    private init() {
        update(NSWorkspace.shared.frontmostApplication)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            self?.update(n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        }
    }
    private func update(_ app: NSRunningApplication?) {
        lock.lock(); front = app?.bundleIdentifier == FrontTracker.robloxID; lock.unlock()
    }
    var robloxInFront: Bool { lock.lock(); defer { lock.unlock() }; return front }

    static func activateRoblox() {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: robloxID).first else { return }
        // macOS 14+ only lets the front app hand focus to another app
        if #available(macOS 14.0, *) { NSApp.yieldActivation(to: app) }
        app.activate()
    }
}

enum UserActivity {
    /// Seconds since the user last touched the mouse/trackpad. Helmsman never moves the mouse, so this is always the user.
    static func secondsSinceMouse() -> Double {
        let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .leftMouseDragged, .rightMouseDragged]
        return types.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? 1e9
    }
}
