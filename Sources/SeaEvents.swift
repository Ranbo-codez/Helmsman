import Foundation

/// What to do when a sea event shows up.
enum EventAction: String, CaseIterable, Codable {
    case stop = "Stop here"
    case steerAway = "Steer away"
    case drivePast = "Drive past"
    case holdStill = "Hold still"

    var help: String {
        switch self {
        case .stop: return "Stop the boat and sound the alarm (a target)."
        case .steerAway: return "Turn round and leave it behind, then carry on."
        case .drivePast: return "Keep sailing; rocks/ships in the way are still dodged."
        case .holdStill: return "Let go of every key and wait (e.g. Terrorshark: you can't outrun it)."
        }
    }
}

/// One Blox Fruits sea event (list from the Blox Fruits Wiki "Sea Events" page, Third + Second Sea).
struct SeaEvent {
    let id: String
    let name: String
    /// Lowercase letters-only words to look for in on-screen text (banner, boss bar or name tag).
    let keywords: [String]
    /// Words that must NOT be present (so "Shark" doesn't fire on "Terrorshark").
    let exclude: [String]
    let defaultAction: EventAction
    /// true = Helmsman has actually read this name in your screenshots; false = expected, not yet seen.
    let verified: Bool
    let note: String
    /// Islands and zones only count from the area banner at the top (a player called "Prehistoric..." mustn't stop the boat).
    var bannerOnly: Bool { ["prehistoric", "kitsune", "mirage", "frozen", "treasure", "shipwreck", "rumbling", "roughsea"].contains(id) }
}

enum SeaEvents {
    static let all: [SeaEvent] = [
        SeaEvent(id: "prehistoric", name: "Prehistoric Island", keywords: ["prehistoric", "historicisland"], exclude: [], defaultAction: .stop, verified: true,
                 note: "Banner \"<Prehistoric Island>\"."),
        SeaEvent(id: "kitsune", name: "Kitsune Island", keywords: ["kitsuneisland", "kitsune"], exclude: [], defaultAction: .drivePast, verified: false,
                 note: "Island; full-moon / Blue Moon only."),
        SeaEvent(id: "mirage", name: "Mirage Island", keywords: ["mirageisland", "mirage"], exclude: [], defaultAction: .drivePast, verified: false,
                 note: "Island used for Race Awakening."),
        SeaEvent(id: "frozen", name: "Frozen Dimension", keywords: ["frozendimension", "frozen"], exclude: [], defaultAction: .drivePast, verified: false,
                 note: "Where the Leviathan is fought."),
        SeaEvent(id: "leviathan", name: "Leviathan", keywords: ["leviathan"], exclude: [], defaultAction: .drivePast, verified: false,
                 note: "Boss of the Frozen Dimension."),
        SeaEvent(id: "treasure", name: "Treasure Island", keywords: ["treasureisland"], exclude: [], defaultAction: .drivePast, verified: false,
                 note: "Small island event."),
        SeaEvent(id: "shipwreck", name: "Haunted Shipwreck", keywords: ["shipwreck"], exclude: [], defaultAction: .drivePast, verified: false,
                 note: "Wreck event."),
        SeaEvent(id: "terrorshark", name: "Terrorshark", keywords: ["terrorshark"], exclude: [], defaultAction: .holdStill, verified: true,
                 note: "Boss bar \"Terrorshark [Lv. 2000] [Raid Boss]\". Teleports back to you."),
        SeaEvent(id: "seabeast", name: "Sea Beast", keywords: ["seabeast"], exclude: [], defaultAction: .drivePast, verified: true,
                 note: "Banner \"<Sea Beast>\". Giant creature; it can follow and hit the boat."),
        SeaEvent(id: "rumbling", name: "Rumbling Waters", keywords: ["rumblingwaters", "rumbling"], exclude: [], defaultAction: .drivePast, verified: true,
                 note: "Banner \"<Rumbling Waters>\"."),
        SeaEvent(id: "roughsea", name: "Rough Sea", keywords: ["roughsea"], exclude: [], defaultAction: .drivePast, verified: true,
                 note: "Banner \"<Rough Sea>\"."),
        SeaEvent(id: "shipraid", name: "Ship Raid", keywords: ["grandbrigade", "brigade", "shipraid"], exclude: ["haunted", "ghost"], defaultAction: .drivePast, verified: false,
                 note: "Two Brigades + maybe a Grand Brigade firing cannons. Driving straight away makes them despawn."),
        SeaEvent(id: "hauntedraid", name: "Haunted Ship Raid", keywords: ["ghostship", "hauntedship"], exclude: ["shipwreck"], defaultAction: .drivePast, verified: false,
                 note: "Ghost ships."),
        SeaEvent(id: "shark", name: "Shark", keywords: ["shark"], exclude: ["terrorshark", "sharkman", "sharkrace"], defaultAction: .drivePast, verified: false,
                 note: "Small sharks around the boat."),
        SeaEvent(id: "piranha", name: "Piranha", keywords: ["piranha"], exclude: [], defaultAction: .drivePast, verified: false,
                 note: "Small piranhas around the boat."),
    ]

    /// Events whose name appears in these text lines.
    static func match(_ lines: [String], fromBanner: Bool = true) -> [SeaEvent] {
        var found: [SeaEvent] = []
        for line in lines {
            let letters = line.lowercased().filter { $0.isLetter }
            guard letters.count >= 4 else { continue }
            for ev in all where !found.contains(where: { $0.id == ev.id }) && (fromBanner || !ev.bannerOnly) {
                if ev.exclude.contains(where: { letters.contains($0) }) { continue }
                let hit = ev.keywords.contains { kw in
                    kw.count >= 8 ? BannerReader.fuzzyContains(letters, kw) : letters.contains(kw)
                }
                if hit { found.append(ev) }
            }
        }
        return found
    }
}

/// The user's choices, saved between launches.
final class EventSettings {
    static let shared = EventSettings()
    private let key = "eventActions"
    private let lock = NSLock()
    private var actions: [String: EventAction] = [:]

    private init() {
        if let d = UserDefaults.standard.dictionary(forKey: key) as? [String: String] {
            for (k, v) in d { if let a = EventAction(rawValue: v) { actions[k] = a } }
        }
    }

    func action(for ev: SeaEvent) -> EventAction {
        lock.lock(); defer { lock.unlock() }
        return actions[ev.id] ?? ev.defaultAction
    }

    func set(_ a: EventAction, for ev: SeaEvent) {
        lock.lock()
        actions[ev.id] = a
        let d = actions.mapValues(\.rawValue)
        lock.unlock()
        UserDefaults.standard.set(d, forKey: key)
    }

    func resetToDefaults() {
        lock.lock(); actions = [:]; lock.unlock()
        UserDefaults.standard.removeObject(forKey: key)
    }

    var targetNames: [String] { SeaEvents.all.filter { action(for: $0) == .stop }.map(\.name) }
}
