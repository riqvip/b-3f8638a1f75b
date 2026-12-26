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
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        let parts = [hex.prefix(8), hex.dropFirst(8).prefix(4), hex.dropFirst(12).prefix(4), hex.dropFirst(16).prefix(4), hex.dropFirst(20)]
        return parts.map(String.init).joined(separator: "-")
    }
}

nonisolated enum Format {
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
        guard let iso, let then = Format.iso.date(from: iso) ?? ISO8601DateFormatter().date(from: iso) else { return "" }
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
        guard let d = Format.iso.date(from: iso) ?? ISO8601DateFormatter().date(from: iso) else { return "" }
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

enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func firm() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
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
