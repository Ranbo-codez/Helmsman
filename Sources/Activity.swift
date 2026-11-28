import Foundation

/// One line in the Activity list: what happened and why (stops, pauses, sea events, dodges…).
enum ActivityKind: String, Codable {
    case start, stop, pause, resume, target, hold, died, seaEvent, dodge, turn, warning, info
}

struct Activity: Identifiable, Codable, Equatable {
    var id = UUID()
    var date = Date()
    var kind: ActivityKind
    var title: String
    var detail = ""
    /// true when you caused it (pressed Stop, touched the mouse) — not spoken aloud
    var byUser = false

    /// Shown with the "Important" filter: anything that changes what the boat is doing for a reason other than you.
    var important: Bool {
        switch kind {
        case .start, .stop, .target, .hold, .died, .warning, .turn, .seaEvent: return true
        case .pause, .resume, .dodge, .info: return false
        }
    }
}

/// Keeps the activity history between launches (newest last, capped).
final class ActivityStore {
    static let maxItems = 1500
    private let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Helmsman")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("activity.json")
    }()
    private let io = DispatchQueue(label: "helmsman.activity", qos: .utility)

    func load() -> [Activity] {
        guard let d = try? Data(contentsOf: url), let items = try? JSONDecoder().decode([Activity].self, from: d) else { return [] }
        return Array(items.suffix(Self.maxItems))
    }

    func save(_ items: [Activity]) {
        let snapshot = Array(items.suffix(Self.maxItems))
        io.async { [url] in
            if let d = try? JSONEncoder().encode(snapshot) { try? d.write(to: url, options: .atomic) }
        }
    }
}
