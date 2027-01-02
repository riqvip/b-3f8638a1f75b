import Foundation
import Security
import UIKit

/// The session token lives in the Keychain, readable only on this device while it's unlocked
/// once after a restart (so background playback can still reach the server).
enum Keychain {
    private static let service = "com.riqvip.resonance.session"

    static func save(_ value: String, account: String) {
        delete(account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: Data(value.utf8),
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func load(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// Time-ordered UUIDs, the same kind the web player makes for playback events.
nonisolated enum UUIDv7 {
    static func make(date: Date = Date()) -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        let ms = UInt64(date.timeIntervalSince1970 * 1000)
        for i in 0..<6 { bytes[i] = UInt8((ms >> (8 * (5 - UInt64(i)))) & 0xff) }
        for i in 6..<16 { bytes[i] = UInt8.random(in: 0...255) }
        bytes[6] = (bytes[6] & 0x0f) | 0x70
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        // By hand: starting a long list makes one for every song, and `String(format:)` is slow.
        var text: [UInt8] = []
        text.reserveCapacity(36)
        for (i, b) in bytes.enumerated() {
            if i == 4 || i == 6 || i == 8 || i == 10 { text.append(UInt8(ascii: "-")) }
            text.append(Hex.digits[Int(b >> 4)])
            text.append(Hex.digits[Int(b & 0x0f)])
        }
        return String(decoding: text, as: UTF8.self)
    }
}

nonisolated extension Duration {
    var seconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}

nonisolated enum Hex {
    static let digits = Array("0123456789abcdef".utf8)

    static func text(_ bytes: some Sequence<UInt8>) -> String {
        var out: [UInt8] = []
        for b in bytes {
            out.append(digits[Int(b >> 4)])
            out.append(digits[Int(b & 0x0f)])
        }
        return String(decoding: out, as: UTF8.self)
    }
}

nonisolated enum Format {
    /// Seconds since 1970 of a time as the server writes it, `2027-01-02T07:22:00.541865Z` with any
    /// number of digits or an offset. Read by hand: lists ask for hundreds of these while they are
    /// drawn, and a date formatter takes a hundred times as long.
    static func seconds(_ iso: String?) -> Double? {
        guard let iso else { return nil }
        var text = iso
        return text.withUTF8 { t -> Double? in
            guard t.count >= 20 else { return nil }
            func number(_ from: Int, _ count: Int) -> Int? {
                guard from + count <= t.count else { return nil }
                var n = 0
                for i in from..<(from + count) {
                    guard t[i] >= 48, t[i] <= 57 else { return nil }
                    n = n * 10 + Int(t[i] - 48)
                }
                return n
            }
            guard t[4] == 45, t[7] == 45, t[10] == 84 || t[10] == 116 || t[10] == 32, t[13] == 58, t[16] == 58,
                  let year = number(0, 4), let month = number(5, 2), let day = number(8, 2),
                  let hour = number(11, 2), let minute = number(14, 2), let second = number(17, 2),
                  (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60, second <= 60 else { return nil }
            var at = 19
            var fraction = 0.0
            if t[at] == 46 {
                at += 1
                var unit = 0.1
                while at < t.count, t[at] >= 48, t[at] <= 57 {
                    fraction += Double(t[at] - 48) * unit
                    unit /= 10
                    at += 1
                }
            }
            var offset = 0
            guard at < t.count else { return nil }
            if t[at] == 43 || t[at] == 45 {
                guard at + 6 == t.count, t[at + 3] == 58, let h = number(at + 1, 2), let m = number(at + 4, 2) else { return nil }
                offset = (h * 3600 + m * 60) * (t[at] == 43 ? 1 : -1)
            } else {
                guard t[at] == 90 || t[at] == 122, at + 1 == t.count else { return nil }
            }
            // Days since 1970 in the Gregorian calendar, counting years from March.
            let y = month <= 2 ? year - 1 : year
            let era = y / 400
            let yearOfEra = y - era * 400
            let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
            let days = era * 146_097 + yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear - 719_468
            return Double(days * 86_400 + hour * 3600 + minute * 60 + second - offset) + fraction
        }
    }

    static func date(_ iso: String?) -> Date? { seconds(iso).map(Date.init(timeIntervalSince1970:)) }

    static func time(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let s = Int(seconds.rounded(.down))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "1 hr 12 min" / "48 min", like the web's list headers.
    static func length(ms: Int) -> String {
        let minutes = ms / 60000
        if minutes >= 60 { return "\(minutes / 60) hr \(minutes % 60) min" }
        return "\(max(minutes, ms > 0 ? 1 : 0)) min"
    }

    static func songs(_ n: Int) -> String { n == 1 ? "1 song" : "\(n.formatted()) songs" }

    /// "just now", "5 minutes ago", "yesterday", "3 days ago", then "Dec 2, 2026" (web `formatRelative`).
    static func relative(_ iso: String?) -> String {
        guard let then = Format.date(iso) else { return "" }
        let sec = Int(Date().timeIntervalSince(then).rounded())
        if sec < 45 { return "just now" }
        let min = Int((Double(sec) / 60).rounded())
        if min < 60 { return min == 1 ? "1 minute ago" : "\(min) minutes ago" }
        let hours = Int((Double(min) / 60).rounded())
        if hours < 24 { return hours == 1 ? "1 hour ago" : "\(hours) hours ago" }
        let days = Int((Double(hours) / 24).rounded())
        if days == 1 { return "yesterday" }
        if days < 7 { return "\(days) days ago" }
        return then.formatted(.dateTime.month(.abbreviated).day().year())
    }

    /// Listening time, short: "38 min", "2 h 05 min", "14 h" (web `shortTime`).
    static func shortTime(ms: Int) -> String {
        let minutes = Int((Double(ms) / 60_000).rounded())
        if minutes < 60 { return "\(minutes) min" }
        let h = minutes / 60
        if h >= 10 { return "\(Int((Double(minutes) / 60).rounded()).formatted()) h" }
        return "\(h) h \(String(format: "%02d", minutes % 60)) min"
    }

    /// "Mar 2024" (web `monthYear`).
    static func monthYear(_ iso: String) -> String {
        guard let d = Format.date(iso) else { return "" }
        return d.formatted(.dateTime.month(.abbreviated).year())
    }

    /// "34 songs, 1 hr 11 min" (Spotify's header line); the length is left out when unknown.
    static func songsAndLength(_ count: Int, ms: Int?) -> String {
        let s = songs(count)
        guard let ms, ms > 0 else { return s }
        return "\(s), \(longLength(ms: ms))"
    }

    /// The web's `formatLength`: "1 hr 11 min", "3 min 20 sec", "45 sec".
    static func longLength(ms: Int) -> String {
        let total = Int((Double(ms) / 1000).rounded())
        let h = total / 3600, m = (total / 60) % 60, s = total % 60
        if h > 0 { return m > 0 ? "\(h) hr \(m) min" : "\(h) hr" }
        if m > 0 { return s > 0 ? "\(m) min \(s) sec" : "\(m) min" }
        return "\(s) sec"
    }

    /// "March 14, 2020", "March 2020" or "2020" from YYYY[-MM[-DD]].
    static func releaseDate(_ date: String?) -> String? {
        guard let date, let m = date.wholeMatch(of: /(\d{4})(?:-(\d{2})(?:-(\d{2}))?)?/) else { return nil }
        guard let mo = m.2.flatMap({ Int($0) }) else { return String(m.1) }
        var c = DateComponents()
        c.year = Int(m.1); c.month = mo; c.day = m.3.flatMap { Int($0) } ?? 1
        c.timeZone = TimeZone(identifier: "UTC")
        guard let d = Calendar(identifier: .gregorian).date(from: c) else { return String(m.1) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = m.3 != nil ? "MMMM d, yyyy" : "MMMM yyyy"
        return f.string(from: d)
    }

    nonisolated(unsafe) static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func now() -> String { iso.string(from: Date()) }
}

/// Kept and warmed up for the next one: a new generator for every tap has to start the motor first,
/// and the tap then comes late.
enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let notice = UINotificationFeedbackGenerator()
    private static let tick = UISelectionFeedbackGenerator()

    static func tap() { light.impactOccurred(); light.prepare() }
    static func firm() { medium.impactOccurred() }
    static func success() { notice.notificationOccurred(.success) }
    static func selection() { tick.selectionChanged(); tick.prepare() }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// The system share sheet, shown over whatever is on screen.
enum ShareSheet {
    static func present(_ items: [Any]) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              var top = scene.keyWindow?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        top.present(UIActivityViewController(activityItems: items, applicationActivities: nil), animated: true)
    }
}
