import Foundation

// What a reminder is and how its times work (batch 33, web `reminders.ts`). They live on this iPhone
// only; `Reminders` keeps them and hands their notifications to iOS.

nonisolated struct ReminderTarget: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case track, album, artist, playlist, youtube, mix, liked }
    var kind: Kind
    var id: String
    var title: String
    var subtitle: String
    var artwork: String?
    /// The song as it was in the list it was picked from, with its album and release.
    var track: Track?

    init(kind: Kind, id: String, title: String, subtitle: String, artwork: String? = nil, track: Track? = nil) {
        self.kind = kind
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.artwork = artwork
        self.track = track
    }

    init(_ song: Track) {
        self.init(kind: .track, id: song.id, title: song.title, subtitle: song.artistLine, artwork: song.artworkUrl, track: song)
    }
}

nonisolated struct Reminder: Codable, Hashable, Identifiable, Sendable {
    var id = UUID().uuidString
    var target: ReminderTarget
    var note = ""
    /// When, or nil for the next time Resonance is opened.
    var at: Date?
    var created = Date()
    /// Its time has come: it waits to be played, opened or closed.
    var due = false
    /// Seen under the bell.
    var seen = false
    /// Closed together with others on the card; it stays under the bell.
    var hidden = false
}

/// A quick time under "Remind me": minutes from now, or a time today (0) or tomorrow (1).
nonisolated enum ReminderTime: Hashable, Sendable {
    case after(minutes: Int)
    case at(days: Int, hour: Int, minute: Int)

    static let standard: [ReminderTime] = [.after(minutes: 30), .after(minutes: 60), .at(days: 0, hour: 20, minute: 0), .at(days: 1, hour: 9, minute: 0)]
    static let most = 6

    init?(_ json: JSONValue) {
        switch json["kind"]?.stringValue {
        case "in":
            guard let minutes = json["minutes"]?.intValue, minutes > 0 else { return nil }
            self = .after(minutes: minutes)
        case "at":
            guard let days = json["days"]?.intValue, let parts = json["time"]?.stringValue?.split(separator: ":").compactMap({ Int($0) }),
                  parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
            self = .at(days: days, hour: parts[0], minute: parts[1])
        default: return nil
        }
    }

    var json: JSONValue {
        switch self {
        case .after(let minutes): .object(["kind": .string("in"), "minutes": .number(Double(minutes))])
        case .at(let days, let hour, let minute):
            .object(["kind": .string("at"), "days": .number(Double(days)), "time": .string(String(format: "%02d:%02d", hour, minute))])
        }
    }

    /// The moment it stands for, or nil when that is past.
    func moment(_ now: Date = Date(), calendar: Calendar = .current) -> Date? {
        switch self {
        case .after(let minutes): return now.addingTimeInterval(Double(minutes) * 60)
        case .at(let days, let hour, let minute):
            guard let day = calendar.date(byAdding: .day, value: days, to: now),
                  let at = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day), at > now else { return nil }
            return at
        }
    }

    var label: String {
        switch self {
        case .after(let minutes): "In \(Self.length(minutes))"
        case .at(let days, let hour, _): days > 0 ? "Tomorrow" : hour >= 17 ? "Tonight" : "Today"
        }
    }

    var hint: String? {
        guard case .at(_, let hour, let minute) = self,
              let time = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: hour, minute: minute)) else { return nil }
        return ReminderText.clock(time)
    }

    static func length(_ minutes: Int) -> String {
        func n(_ count: Int, _ unit: String) -> String { "\(count) \(unit)\(count == 1 ? "" : "s")" }
        if minutes % 1440 == 0 { return n(minutes / 1440, "day") }
        if minutes % 60 == 0 { return n(minutes / 60, "hour") }
        return minutes < 60 ? n(minutes, "minute") : "\(minutes / 60) hr \(minutes % 60) min"
    }
}

nonisolated enum ReminderText {
    static func clock(_ at: Date) -> String { at.formatted(date: .omitted, time: .shortened) }

    /// "Today, 9:30 PM", "Tomorrow, 9:00 AM", "Sat, Jan 9, 9:00 AM".
    static func moment(_ at: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: at)).day ?? 0
        let name = switch days {
        case 0: "Today"
        case 1: "Tomorrow"
        case -1: "Yesterday"
        default: at.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        return "\(name), \(clock(at))"
    }

    /// The line under a reminder's title.
    static func when(_ r: Reminder, now: Date = Date()) -> String {
        guard let at = r.at else { return r.due ? r.target.subtitle : "Next time you open Resonance" }
        if !r.due { return moment(at, now: now) }
        // Up to a minute is on time.
        if now.timeIntervalSince(at) <= 60 { return r.target.subtitle }
        let text = moment(at, now: now)
        return "Was for \(text.hasPrefix("Today, ") ? String(text.dropFirst(7)) : text)"
    }
}

nonisolated enum ReminderRules {
    /// Marks what has come up. `opened`: Resonance was just opened, for the ones waiting for that.
    static func bringUp(_ list: [Reminder], now: Date, opened: Bool) -> [Reminder] {
        list.map { r in
            guard !r.due, r.at.map({ $0 <= now }) ?? opened else { return r }
            var up = r
            up.due = true
            return up
        }
    }

    /// Newest first.
    static func due(_ list: [Reminder]) -> [Reminder] {
        list.filter(\.due).sorted { ($0.at ?? $0.created) > ($1.at ?? $1.created) }
    }

    /// Soonest first, the next open last.
    static func waiting(_ list: [Reminder]) -> [Reminder] {
        list.filter { !$0.due }.sorted { a, b in
            let (x, y) = (a.at ?? .distantFuture, b.at ?? .distantFuture)
            return x == y ? a.created < b.created : x < y
        }
    }
}
