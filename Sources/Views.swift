import SwiftUI
import AppKit

// MARK: - look & feel helpers

extension PilotState {
    var color: Color {
        switch self {
        case .sailing: return .green
        case .keyTest: return .blue
        case .arrived: return .green
        case .holding: return .red
        case .stopped: return .secondary
        case .yielding, .notFront, .waitingBoat: return .orange
        }
    }
    var symbol: String {
        switch self {
        case .sailing: return "sailboat.fill"
        case .keyTest: return "keyboard"
        case .arrived: return "flag.checkered"
        case .holding: return "exclamationmark.triangle.fill"
        case .stopped: return "sailboat"
        case .yielding: return "hand.raised.fill"
        case .notFront: return "macwindow"
        case .waitingBoat: return "lifepreserver"
        }
    }
    var short: String {
        switch self {
        case .sailing: return "Sailing"
        case .keyTest: return "Key test"
        case .arrived: return "Target found"
        case .holding: return "Holding still"
        case .stopped: return "Stopped"
        case .yielding: return "Paused"
        case .notFront: return "Paused"
        case .waitingBoat: return "Waiting for a boat"
        }
    }
}

extension ActivityKind {
    var color: Color {
        switch self {
        case .start: return .blue
        case .stop: return .secondary
        case .pause: return .orange
        case .resume: return .green
        case .target: return .green
        case .hold: return .red
        case .died: return .red
        case .seaEvent: return .teal
        case .dodge: return .secondary
        case .turn: return .indigo
        case .warning: return .yellow
        case .info: return .blue
        }
    }
    var symbol: String {
        switch self {
        case .start: return "play.circle.fill"
        case .stop: return "stop.circle.fill"
        case .pause: return "pause.circle.fill"
        case .resume: return "play.circle"
        case .target: return "flag.checkered.circle.fill"
        case .hold: return "exclamationmark.triangle.fill"
        case .died: return "xmark.octagon.fill"
        case .seaEvent: return "water.waves"
        case .dodge: return "arrow.triangle.branch"
        case .turn: return "arrow.uturn.left.circle.fill"
        case .warning: return "exclamationmark.circle.fill"
        case .info: return "info.circle.fill"
        }
    }
}

extension EventAction: Identifiable {
    var id: String { rawValue }
    var color: Color {
        switch self {
        case .stop: return .green
        case .holdStill: return .red
        case .steerAway: return .orange
        case .drivePast: return .secondary
        }
    }
    var symbol: String {
        switch self {
        case .stop: return "flag.checkered"
        case .holdStill: return "hand.raised.fill"
        case .steerAway: return "arrow.uturn.left"
        case .drivePast: return "arrow.right"
        }
    }
}

func dangerColor(_ level: Int) -> Color {
    switch level {
    case 1: return .green
    case 2: return .yellow
    case 3: return .orange
    case 4: return .red
    case 5: return .pink
    case 6: return .purple
    default: return .secondary
    }
}

func duration(_ s: Double) -> String {
    let t = Int(s)
    if t < 60 { return "\(t) s" }
    if t < 3600 { return "\(t / 60) min" }
    return String(format: "%d h %02d min", t / 3600, (t % 3600) / 60)
}

/// White rounded panel with a hairline border.
struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
    }
}

struct PageHeader: View {
    let title: String
    var subtitle: String = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 26, weight: .bold))
            if !subtitle.isEmpty { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Pill: View {
    let text: String
    var color: Color = .secondary
    var symbol: String? = nil
    var body: some View {
        HStack(spacing: 4) {
            if let s = symbol { Image(systemName: s).font(.caption2.weight(.bold)) }
            Text(text).font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .foregroundStyle(color)
        .background(Capsule().fill(color.opacity(0.14)))
    }
}

// MARK: - root

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
                .frame(width: 214)
            Divider().ignoresSafeArea()
            Group {
                switch model.tab {
                case .status: StatusPage()
                case .activity: ActivityPage()
                case .events: EventsPage()
                case .settings: SettingsPage(settings: model.settings)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
        }
        .frame(minWidth: 780, minHeight: 560)
    }
}

/// The native frosted sidebar background.
struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .sidebar; v.blendingMode = .behindWindow; v.state = .followsWindowActiveState
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

struct Sidebar: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Helmsman").font(.headline)
                    Text("Blox Fruits autopilot").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 18)

            VStack(spacing: 2) {
                ForEach(Tab.allCases) { t in SidebarRow(tab: t) }
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 12)
            SidebarControl().padding(12)
        }
        .padding(.top, 34)   // room for the window buttons
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
            if model.preview { Color(nsColor: .underPageBackgroundColor).ignoresSafeArea() }   // snapshots can't draw the frosted glass
            else { SidebarMaterial().ignoresSafeArea() }
        }
        .ignoresSafeArea(.container, edges: .top)
    }
}

struct SidebarRow: View {
    @EnvironmentObject var model: AppModel
    let tab: Tab
    var body: some View {
        let selected = model.tab == tab
        Button {
            model.tab = tab
            if tab == .activity { model.unseenImportant = 0 }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: tab.icon).font(.system(size: 14, weight: .medium)).frame(width: 20)
                    .foregroundStyle(selected ? Color.white : Color.accentColor)
                Text(tab.rawValue).font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.white : Color.primary)
                Spacer(minLength: 0)
                if tab == .activity && model.unseenImportant > 0 {
                    Text("\(model.unseenImportant)").font(.caption2.weight(.bold)).monospacedDigit()
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .foregroundStyle(selected ? Color.accentColor : Color.white)
                        .background(Capsule().fill(selected ? Color.white : Color.red))
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? Color.accentColor : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Always-visible state + Start/Stop at the bottom of the sidebar.
struct SidebarControl: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let s = model.status
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(s.state.color).frame(width: 9, height: 9)
                    .shadow(color: s.state.color.opacity(0.6), radius: s.running ? 3 : 0)
                Text(s.state.short).font(.callout.weight(.medium)).lineLimit(1)
                Spacer(minLength: 0)
            }
            StartStopButton(compact: true)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.background.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
    }
}

struct StartStopButton: View {
    @EnvironmentObject var model: AppModel
    var compact = false
    var body: some View {
        let running = model.status.running
        Button { model.toggle() } label: {
            Label(running ? "Stop" : "Start", systemImage: running ? "stop.fill" : "play.fill")
                .font(compact ? .callout.weight(.semibold) : .body.weight(.semibold))
                .frame(maxWidth: compact ? .infinity : nil)
                .padding(.horizontal, compact ? 0 : 10)
        }
        .buttonStyle(.borderedProminent)
        .tint(running ? .red : .accentColor)
        .controlSize(compact ? .regular : .large)
        .disabled(!(model.screenOK && model.axOK))
        .help("Start or stop sailing (⌃⌥H works from anywhere, even inside Roblox)")
    }
}

// MARK: - status page

struct StatusPage: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HeroCard()
                if !(model.screenOK && model.axOK) { PermissionCard() }
                if let stop = model.lastStop, !model.status.running { LastStopCard(item: stop) }
                Tiles()
                SessionCard()
                TargetsCard()
                Text("Helmsman only looks at the Roblox window and presses the arrow keys — it never opens or changes Roblox's files.")
                    .font(.caption).foregroundStyle(.tertiary)
                    .padding(.top, 4)
            }
            .padding(24)
        }
    }
}

struct HeroCard: View {
    @EnvironmentObject var model: AppModel

    private var title: String {
        let s = model.status
        switch s.state {
        case .arrived: return s.found.isEmpty ? "Target found" : "\(s.found) found!"
        case .holding: return s.holdingFor.isEmpty ? "Holding still" : "Holding still — \(s.holdingFor)"
        case .stopped: return "Ready to sail"
        case .yielding: return "Paused — you're using the mouse"
        case .notFront: return "Paused — Roblox is in the background"
        default: return s.state.short
        }
    }

    private var subtitle: String {
        let s = model.status
        if !s.message.isEmpty { return s.message }
        if s.lastFrameAge > 3 { return "Can't see the Roblox window. Open Blox Fruits (fullscreen works best)." }
        switch s.state {
        case .stopped: return "Sit in your boat, point it away from land, and press Start."
        case .sailing: return s.steering.isEmpty ? "Holding a straight course." : s.steering.prefix(1).uppercased() + s.steering.dropFirst()
        case .yielding: return s.handsOffIn.map { String(format: "Let go and it drives again in %.0f s.", max(1, $0)) } ?? "Let go of the mouse and it carries on."
        case .notFront: return "Switch back to Roblox and it carries on — it never presses keys in other apps."
        case .waitingBoat: return "Sit in your boat and it starts by itself."
        case .holding: return "You can't outrun it, so every key is released. Sit in a boat afterwards and it carries on."
        case .arrived: return "The boat has stopped. Go and claim it!"
        case .keyTest: return s.steering
        }
    }

    var body: some View {
        let s = model.status
        Card(padding: 20) {
            HStack(alignment: .center, spacing: 16) {
                ZStack {
                    Circle().fill((s.state == .stopped ? Color.accentColor : s.state.color).gradient).frame(width: 56, height: 56)
                    Image(systemName: s.state.symbol).font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 6) {
                    StartStopButton()
                    Text("or ⌃⌥H anywhere").font(.caption).foregroundStyle(.tertiary)
                }
            }
            if let left = s.handsOffIn, s.running, s.state != .arrived {
                ProgressView(value: max(0, model.settings.handsOffSeconds - left), total: model.settings.handsOffSeconds)
                    .tint(.orange)
                    .padding(.top, 12)
            }
        }
    }
}

struct PermissionCard: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Label("Two permissions needed", systemImage: "lock.shield").font(.headline)
                Text("Each button opens the right page in System Settings. Turn Helmsman on there; the buttons disappear once it's allowed.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    if !model.screenOK {
                        Button { model.allowScreen() } label: { Label("Allow Screen Recording", systemImage: "rectangle.dashed.badge.record") }
                    }
                    if !model.axOK {
                        Button { model.allowAccessibility() } label: { Label("Allow Arrow Keys", systemImage: "keyboard") }
                    }
                    if !model.screenOK && model.screenAsked {
                        Button { model.reopen() } label: { Label("Reopen Helmsman", systemImage: "arrow.clockwise") }
                    }
                }
                .controlSize(.large)
                if !model.screenOK && model.screenAsked {
                    Text("macOS needs Helmsman restarted after allowing Screen Recording — click Reopen Helmsman.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.orange.opacity(0.6), lineWidth: 1))
    }
}

struct LastStopCard: View {
    let item: Activity
    var body: some View {
        Card(padding: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: item.kind.symbol).font(.title2).foregroundStyle(item.kind.color)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("Last stop").font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                        Spacer()
                        Text(item.date, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(item.title).font(.body.weight(.semibold))
                    if !item.detail.isEmpty { Text(item.detail).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
                }
            }
        }
    }
}

struct Tile: View {
    let caption: String
    let symbol: String
    let value: String
    var color: Color = .primary
    var note: String = ""
    var body: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Label(caption, systemImage: symbol).font(.caption.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                Text(value).font(.title3.weight(.semibold)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.7)
                Text(note.isEmpty ? " " : note).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
            }
        }
    }
}

struct Tiles: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let s = model.status
        let live = s.lastFrameAge < 3
        let cols = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        LazyVGrid(columns: cols, spacing: 12) {
            Tile(caption: "Danger level", symbol: "gauge.with.dots.needle.67percent",
                 value: s.hudHidden ? "Menu hidden" : (s.dangerLevel < 1 ? "—" : (s.dangerLevel == 6 ? "6  ·  ????" : "\(s.dangerLevel)")),
                 color: dangerColor(s.dangerLevel), note: s.dangerLevel == 6 ? "Best odds for Prehistoric Island" : (s.hudHidden ? "Can't read the compass" : "Read from the compass"))
            Tile(caption: "In a boat", symbol: "sailboat", value: !live ? "—" : (s.inBoat ? "Yes" : "No"),
                 color: s.inBoat ? .green : .secondary, note: s.hudHidden ? "Going by the hull (menu hidden)" : "From the Ship health bar")
            Tile(caption: "Roblox", symbol: "macwindow", value: s.robloxFront ? "In front" : "In background",
                 color: s.robloxFront ? .green : .orange, note: "Keys only go to Roblox")
            Tile(caption: "Course", symbol: "safari", value: courseText(s), color: abs(s.headingDeg) < 8 ? .green : .primary,
                 note: s.running ? "Turns back after each dodge" : "Straight = where you point it")
            Tile(caption: "Keys held", symbol: "arrow.up.and.down.and.arrow.left.and.right", value: s.keysHeld.isEmpty ? "None" : s.keysHeld,
                 note: "↑ throttle · ← → steer · ↓ brake")
            Tile(caption: "Banner", symbol: "text.bubble", value: s.banner, note: "Top of the screen")
        }
    }

    private func courseText(_ s: PilotStatus) -> String {
        guard s.running && s.state == .sailing else { return "—" }
        let d = s.headingDeg
        if abs(d) < 8 { return "On course" }
        return String(format: "%.0f° %@", abs(d), d > 0 ? "right" : "left")
    }
}

struct SessionCard: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let s = model.status
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(s.running ? "This run" : "Last run").font(.headline)
                    Spacer()
                    if !s.patrolText.isEmpty { Pill(text: s.patrolText, color: .indigo, symbol: "arrow.left.and.right") }
                }
                HStack(spacing: 0) {
                    stat(duration(s.sailingSecs), "sailing")
                    Divider().frame(height: 30)
                    stat(duration(s.level6Secs), "in level 6")
                    Divider().frame(height: 30)
                    stat("\(s.dodges)", s.dodges == 1 ? "dodge" : "dodges")
                    Divider().frame(height: 30)
                    stat("\(s.eventsSeen)", s.eventsSeen == 1 ? "sea event" : "sea events")
                }
            }
        }
    }
    private func stat(_ v: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(v).font(.title3.weight(.semibold).monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

struct TargetsCard: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let _ = model.eventsVersion
        let st = EventSettings.shared
        let stops = SeaEvents.all.filter { st.action(for: $0) == .stop }
        let holds = SeaEvents.all.filter { st.action(for: $0) == .holdStill }
        let aways = SeaEvents.all.filter { st.action(for: $0) == .steerAway }
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Sea events").font(.headline)
                    Spacer()
                    Button("Change…") { model.tab = .events }.buttonStyle(.link)
                }
                row("Stops at", stops, .stop, empty: "Nothing — runs until you stop it")
                if !holds.isEmpty { row("Holds still for", holds, .holdStill) }
                if !aways.isEmpty { row("Steers away from", aways, .steerAway) }
            }
        }
    }
    private func row(_ label: String, _ evs: [SeaEvent], _ a: EventAction, empty: String = "") -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.callout).foregroundStyle(.secondary).frame(width: 120, alignment: .leading)
            if evs.isEmpty { Text(empty).font(.callout).foregroundStyle(.tertiary) }
            FlowRow(items: evs.map(\.name)) { Pill(text: $0, color: a.color, symbol: a.symbol) }
        }
    }
}

/// Wraps pills onto new lines.
struct FlowRow<Content: View>: View {
    let items: [String]
    @ViewBuilder let content: (String) -> Content
    var body: some View {
        FlowLayout(spacing: 6) { ForEach(items, id: \.self) { content($0) } }
    }
}

struct FlowLayout: SwiftUI.Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 400
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let sz = v.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing; rowH = max(rowH, sz.height); widest = max(widest, x)
        }
        return CGSize(width: min(maxW, widest), height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let sz = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
    }
}

// MARK: - activity page

struct ActivityPage: View {
    @EnvironmentObject var model: AppModel
    private var everything: Bool { model.activityEverything }

    private var items: [Activity] {
        let all = model.activity.reversed()
        return everything ? Array(all) : all.filter(\.important)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom) {
                PageHeader(title: "Activity", subtitle: "Why it stopped, paused or turned — kept between launches.")
                Picker("", selection: $model.activityEverything) {
                    Text("Important").tag(false)
                    Text("Everything").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 200)
                Menu {
                    Button("Copy all") { copyAll() }
                    Button("Show run files in Finder") { model.openRuns() }
                    Divider()
                    Button("Clear history…", role: .destructive) { model.confirmClear = true }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 28)
            }
            .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 12)

            if items.isEmpty {
                ContentUnavailableView("Nothing yet", systemImage: "list.bullet.rectangle.portrait",
                                       description: Text(everything ? "Press Start and everything it does shows up here." : "Stops, holds, sea events and turns show up here. Choose Everything to see pauses and dodges too."))
                    .frame(maxHeight: .infinity)
            } else {
                List {
                    ForEach(groups(items), id: \.0) { day, rows in
                        Section(day) {
                            ForEach(rows) { ActivityRow(item: $0) }
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        .onAppear { model.unseenImportant = 0 }
        .confirmationDialog("Clear the whole activity history?", isPresented: $model.confirmClear) {
            Button("Clear history", role: .destructive) { model.clearActivity() }
        } message: { Text("Run logs and pictures in the runs folder are kept.") }
    }

    private func groups(_ items: [Activity]) -> [(String, [Activity])] {
        let cal = Calendar.current
        var out: [(String, [Activity])] = []
        for a in items {
            let key = cal.isDateInToday(a.date) ? "Today" : (cal.isDateInYesterday(a.date) ? "Yesterday" : a.date.formatted(date: .abbreviated, time: .omitted))
            if out.last?.0 == key { out[out.count - 1].1.append(a) } else { out.append((key, [a])) }
        }
        return out
    }

    private func copyAll() {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let text = model.activity.map { "\(f.string(from: $0.date))  \($0.title)\($0.detail.isEmpty ? "" : " — \($0.detail)")" }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

struct ActivityRow: View {
    let item: Activity
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(item.date, format: .dateTime.hour().minute().second())
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 78, alignment: .leading)
            Image(systemName: item.kind.symbol).foregroundStyle(item.kind.color).font(.body).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title).font(.body.weight(item.important ? .semibold : .regular))
                    if item.byUser { Pill(text: "you", color: .secondary) }
                }
                if !item.detail.isEmpty { Text(item.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .textSelection(.enabled)
    }
}

// MARK: - sea events page

struct EventsPage: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let _ = model.eventsVersion
        Form {
            Section {
                Text("Choose what happens when each sea event shows up. Pick **Stop here** for as many targets as you like.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 14) {
                    ForEach(EventAction.allCases) { a in
                        Label(a.rawValue, systemImage: a.symbol).font(.caption).foregroundStyle(a.color)
                            .help(a.help)
                    }
                }
            }
            Section("Islands and zones · read from the banner at the top") {
                ForEach(SeaEvents.all.filter(\.bannerOnly), id: \.id) { EventRow(ev: $0) }
            }
            Section("Creatures and ships · read from their name tags") {
                ForEach(SeaEvents.all.filter { !$0.bannerOnly }, id: \.id) { EventRow(ev: $0) }
            }
            Section {
                HStack {
                    Text("“Confirmed in game” means that name has been read from real Blox Fruits screens. The others come from the Blox Fruits Wiki.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset to defaults") { EventSettings.shared.resetToDefaults(); model.eventsVersion += 1 }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .top) {
            PageHeader(title: "Sea Events", subtitle: "Targets to stop at, and what to do about everything else.")
                .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 4)
        }
    }
}

struct EventRow: View {
    @EnvironmentObject var model: AppModel
    let ev: SeaEvent
    var body: some View {
        let binding = Binding<EventAction>(
            get: { EventSettings.shared.action(for: ev) },
            set: { EventSettings.shared.set($0, for: ev); model.eventsVersion += 1 })
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(ev.name).font(.body.weight(.medium))
                    if ev.verified { Pill(text: "Confirmed in game", color: .green, symbol: "checkmark") }
                }
                Text(ev.note).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Picker("", selection: binding) {
                ForEach(EventAction.allCases) { a in Label(a.rawValue, systemImage: a.symbol).tag(a) }
            }
            .labelsHidden()
            .frame(width: 150)
            .tint(binding.wrappedValue.color)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - settings page

struct SettingsPage: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            // snapshots only: HELMSMAN_SNAPSHOT_LOWER=1 skips the top sections so the rest fits in one picture
            if !(model.preview && ProcessInfo.processInfo.environment["HELMSMAN_SNAPSHOT_LOWER"] != nil) {
                voice
                alarm
            }
            course
            driving
            recording
            app
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .top) {
            PageHeader(title: "Settings", subtitle: "Changes apply straight away, even while sailing.")
                .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 4)
        }
        .confirmationDialog("Reset all settings to their defaults?", isPresented: $model.confirmReset) {
            Button("Reset settings", role: .destructive) { settings.resetToDefaults() }
        } message: { Text("Sea-event choices and the activity history aren't touched.") }
    }

    private var voice: some View {
        Section {
            Toggle(isOn: $settings.speakStops) {
                Text("Say why it stopped")
                Text("Target found, holding still for a Terrorshark, died, time limit reached, lost the Roblox window.")
            }
            Toggle(isOn: $settings.speakPauses) {
                Text("Also say when it pauses")
                Text("You touched the mouse, Roblox went to the background, you left the boat.")
            }
            Toggle(isOn: $settings.speakEvents) {
                Text("Say sea events it drives past")
                Text("Rough Sea, Sea Beast, Rumbling Waters…")
            }
            HStack {
                Slider(value: $settings.voiceVolume, in: 0.1...1) { Text("Voice volume") }
                Button("Test") { model.testVoice() }
            }
        } header: { Label("Voice", systemImage: "speaker.wave.2") }
    }

    private var alarm: some View {
        Section {
            HStack {
                Picker("Alarm sound", selection: $settings.alarmSound) {
                    ForEach(AppSettings.sounds, id: \.self) { Text($0).tag($0) }
                }
                Button { model.testAlarm() } label: { Image(systemName: "play.circle.fill") }
                    .buttonStyle(.borderless).help("Play it")
            }
            Slider(value: $settings.alarmVolume, in: 0.1...1) { Text("Alarm volume") }
            Toggle(isOn: $settings.alarmUntilMouse) {
                Text("Keep ringing until I move the mouse")
                Text("Stops by itself after 2½ minutes.")
            }
            if !settings.alarmUntilMouse {
                Stepper("Ring \(settings.alarmCount) times", value: $settings.alarmCount, in: 1...30)
            }
            Toggle(isOn: $settings.notify) {
                Text("Show a notification")
                Text("Also for holding still, dying and stopping. The Dock icon bounces either way.")
            }
        } header: { Label("When a target is found (e.g. Prehistoric Island)", systemImage: "bell.badge") }
    }

    private var course: some View {
        Section {
            Picker("In danger level 6", selection: $settings.patrolEnabled) {
                Text("Keep sailing out").tag(false)
                Text("Patrol near the edge").tag(true)
            }
            .pickerStyle(.segmented)
            if settings.patrolEnabled {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("How far past the edge")
                        Spacer()
                        Text(settings.patrolMinutes < 1 ? "30 s of sailing" : String(format: settings.patrolMinutes == settings.patrolMinutes.rounded() ? "%.0f min of sailing" : "%.1f min of sailing", settings.patrolMinutes))
                            .foregroundStyle(.secondary).monospacedDigit()
                    }
                    Slider(value: $settings.patrolMinutes, in: 0.5...15, step: 0.5)
                }
                Text("Sails out until the danger level reaches 6, keeps going this long, turns back toward land, and turns out again as soon as the danger level drops. Start from land on the level-6 side (e.g. Tiki Outpost) and it stays in level 6 within reach of it. Distance is counted in sailing time, so it's approximate.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Holds a straight course out to sea. With the setting below on, it turns round whenever the danger level drops (it's heading back toward land).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Toggle(isOn: Binding(get: { settings.stayInLevel6 || settings.patrolEnabled }, set: { settings.stayInLevel6 = $0 })) {
                Text("Turn round if the danger level drops")
                Text(settings.patrolEnabled ? "Always on while patrolling." : "Keeps you out in the most dangerous water.")
            }
            .disabled(settings.patrolEnabled)
        } header: { Label("Course", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
    }

    private var driving: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Drive again after I let go of the mouse")
                    Spacer()
                    Text("\(Int(settings.handsOffSeconds)) s").foregroundStyle(.secondary).monospacedDigit()
                }
                Slider(value: $settings.handsOffSeconds, in: 2...20, step: 1)
            }
            Picker("Stop by itself after", selection: $settings.stopAfterMinutes) {
                Text("Never").tag(0)
                Text("15 minutes").tag(15)
                Text("30 minutes").tag(30)
                Text("1 hour").tag(60)
                Text("2 hours").tag(120)
                Text("4 hours").tag(240)
            }
            LabeledContent("Start / stop from anywhere") { Text("⌃⌥H").font(.body.monospaced()).foregroundStyle(.secondary) }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Key test")
                    Text("Presses each arrow key in turn to check the boat responds.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Run key test") { model.start(keyTest: true) }
                    .disabled(model.status.running || !(model.screenOK && model.axOK))
            }
        } header: { Label("Driving", systemImage: "steeringwheel") }
    }

    private var recording: some View {
        Section {
            Toggle(isOn: $settings.saveDebug) {
                Text("Save what it sees")
                Text("A log plus one picture a second for each run — useful when something goes wrong.")
            }
            Stepper(value: $settings.keepRuns, in: 5...200, step: 5) {
                HStack {
                    Text("Keep the last")
                    Spacer()
                    Text("\(settings.keepRuns) runs").foregroundStyle(.secondary).monospacedDigit()
                }
            }
            HStack {
                Text("Older runs are deleted when a new one starts.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Open runs folder") { model.openRuns() }
            }
        } header: { Label("Recording", systemImage: "record.circle") }
    }

    private var app: some View {
        Section {
            Toggle("Show Helmsman in the menu bar", isOn: $settings.menuBarIcon)
            HStack {
                Text("Helmsman \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") · looks at the Roblox window and presses ↑ ← → ↓ — nothing else.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Reset all settings…") { model.confirmReset = true }
            }
        } header: { Label("App", systemImage: "app.badge") }
    }
}
