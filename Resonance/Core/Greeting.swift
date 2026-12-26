import Foundation

/// Home's line from the server (`GET /api/greeting`): one per part of the day, the same on
/// every device, until the next part starts.
nonisolated struct GreetingMessage: Codable, Hashable, Sendable {
    var text: String
    var until: String

    var ends: Date? { DevicePresence.time(until).map(Date.init(timeIntervalSince1970:)) }
}

nonisolated enum GreetingText {
    /// The web's `greeting()`: what shows while the server's line isn't there.
    static func plain(hour: Int) -> String {
        switch hour {
        case 0..<5: "Good night"
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
    }

    /// The server's line while it's current, else the plain one for this hour.
    static func shown(_ message: GreetingMessage?, now: Date, calendar: Calendar = .current) -> String {
        if let message, let ends = message.ends, now < ends { return message.text }
        return plain(hour: calendar.component(.hour, from: now))
    }

    /// How long to wait before asking again: until this line ends, or a few minutes after one
    /// that already ended or never came.
    static func wait(_ message: GreetingMessage?, now: Date) -> TimeInterval {
        guard let ends = message?.ends, ends > now else { return 300 }
        // A second later, so the server is in the next part too.
        return ends.timeIntervalSince(now) + 1
    }
}
