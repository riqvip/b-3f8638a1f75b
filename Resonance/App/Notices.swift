import Foundation
import SwiftUI
import UserNotifications

/// The bell's colours: needs you now, when you have time, music (ADR 0168). Fixed: the accent can follow
/// the song, and a red cover must not look like an alarm.
nonisolated enum NoticeLevel: String, Codable, Comparable, Sendable {
    case info, notice, urgent

    /// The sections under "System", the most serious first.
    static let system: [NoticeLevel] = [.urgent, .notice]

    private var rank: Int { switch self { case .info: 0; case .notice: 1; case .urgent: 2 } }
    static func < (a: NoticeLevel, b: NoticeLevel) -> Bool { a.rank < b.rank }

    var color: Color {
        switch self {
        case .urgent: Color(hex: "#ff4d5e")
        case .notice: Color(hex: "#4b9bff")
        case .info: Color(hex: "#3ddc97")
        }
    }
}

/// A switch in Settings → Notifications, the same on every device.
nonisolated enum NoticeTopic: String, CaseIterable, Sendable {
    case newReleases = "new_releases", month, milestones
    case serverStorage = "server_storage", youtube, signIns = "sign_ins"
    case appUpdates = "app_updates", iphoneStorage = "iphone_storage", library, services
}

/// What a notice is about; `kind` says which of the others are there.
nonisolated struct NoticeWhat: Codable, Hashable, Sendable {
    var kind: String
    var freeBytes: Double?
    var lastSuccessAt: String?
    var error: String?
    var cookies: Bool?
    var device: String?
    var count: Int?
    var title: String?
    var service: String?
    var name: String?
    var since: String?
    var month: String?
    var hours: Int?
    var plays: Int?
    var on: String?
}

nonisolated struct Notice: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var level: NoticeLevel
    var at: String
    var new: Bool
    /// Opened or marked as read on any device. A server before 1.6.1 doesn't say it.
    var read: Bool?
    var artist: ArtistSummary?
    var what: NoticeWhat

    /// Never a red one: it needs somebody until it is solved.
    var unread: Bool { level != .urgent && !(read ?? !new) }

    /// Read, or nothing to look at now. The others stay until they are solved.
    var canClear: Bool { level == .info || what.kind == "artists_to_check" || what.kind == "stopped_songs" }
}

/// How a notice reads, and where it leads.
nonisolated struct NoticeLine: Equatable, Sendable {
    var title: String
    var text: String
    var symbol: String
    var route: Route

    private static func day(_ date: String?) -> Date? {
        let parts = (date ?? "").split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    private static func many(_ n: Int, _ one: String, _ more: String) -> String { n == 1 ? one : "\(n.formatted()) \(more)" }

    /// Nil for a kind only a newer app knows.
    init?(_ n: Notice) {
        let w = n.what
        switch w.kind {
        case "storage":
            let gb = Int(((w.freeBytes ?? 0) / 1_073_741_824).rounded())
            self.init(title: gb < 1 ? "The server is full" : "\(gb) GB left on server",
                      text: n.level == .urgent ? "New songs may not fit anymore" : "Auto downloads are paused",
                      symbol: "server.rack", route: .manage("storage"))
        case "backup":
            self.init(title: w.error == nil ? "No new backup" : "The backup failed",
                      text: w.lastSuccessAt.map { "Last good one \(Format.relative($0))" } ?? "There is no good one yet",
                      symbol: "server.rack", route: .manage("system"))
        case "youtube":
            self.init(title: "YouTube wants a sign-in",
                      text: w.cookies == true ? "Your cookies stopped working" : "New songs can’t download",
                      symbol: "key", route: .manage("sources"))
        case "sign_in":
            self.init(title: "New sign-in", text: "\(w.device ?? "A device"). Not you? Sign it out.",
                      symbol: "person", route: .settingsPage("account"))
        case "stopped_songs":
            let count = w.count ?? 1, title = w.title ?? ""
            self.init(title: Self.many(count, "A song stopped playing", "songs stopped playing"),
                      text: count == 1 ? title : "\(title) and others", symbol: "music.note", route: .manage("matching"))
        case "artists_to_check":
            self.init(title: n.artist.map { "Is \($0.name) one artist or two?" }
                        ?? Self.many(w.count ?? 1, "An artist to check", "artists to check"),
                      text: "Answer it on the web: Settings, Library", symbol: "music.microphone", route: .settingsPage("library"))
        case "service":
            let since = Format.date(w.since)
            self.init(title: "\(w.name ?? "A service") isn’t working",
                      text: since.map { "Since \($0.formatted(.dateTime.month(.wide).day()))" } ?? "For 2 days or more",
                      symbol: "exclamationmark.circle", route: .manage("sources"))
        case "month":
            let first = Self.day(w.month)
            self.init(title: "\(first?.formatted(.dateTime.month(.wide)) ?? "Last month") in music",
                      text: Self.many(w.hours ?? 0, "1 hour", "hours") + (n.artist.map { ", most of all \($0.name)" } ?? ""),
                      symbol: "chart.bar", route: .statsMonth(w.month ?? ""))
        case "milestone":
            guard let artist = n.artist else { return nil }
            self.init(title: "\((w.plays ?? 0).formatted()) plays of \(artist.name)",
                      text: Self.day(w.on).map { "You got there on \($0.formatted(.dateTime.month(.wide).day()))" } ?? "",
                      symbol: "music.microphone", route: .artist(artist.id))
        default: return nil
        }
    }

    init(title: String, text: String, symbol: String, route: Route) {
        (self.title, self.text, self.symbol, self.route) = (title, text, symbol, route)
    }

    /// What to hand to somebody who can look into it.
    static func report(_ w: NoticeWhat) -> String {
        let since = Format.date(w.since)?
            .formatted(date: .long, time: .shortened) ?? w.since ?? "a while"
        return "Resonance: \(w.name ?? "?") (\(w.service ?? "?")) has only failed since \(since). Last error: \(w.error ?? "none recorded")"
    }
}

/// What only this iPhone knows: a newer build, its signature running out, no room for downloads.
nonisolated struct OwnNotice: Identifiable, Equatable, Sendable {
    /// Another build or another date is news again.
    var id: String
    var level: NoticeLevel
    var line: NoticeLine

    static let renewDays = 2.0

    static func update(installed: String, newest: String?, security: String?) -> OwnNotice? {
        guard let mine = Int(installed), let newest, let out = Int(newest), mine < out else { return nil }
        let urgent = security.flatMap { Int($0) }.map { mine < $0 } ?? false
        return OwnNotice(id: "update-\(newest)", level: urgent ? .urgent : .notice,
                         line: NoticeLine(title: urgent ? "Security update" : "Update ready",
                                          text: "Build \(newest), get it in siboot", symbol: "iphone", route: .settingsPage("apps")))
    }

    static func renewal(expires: Date?, now: Date = Date()) -> OwnNotice? {
        guard let expires, expires.timeIntervalSince(now) < renewDays * 86_400 else { return nil }
        let today = Calendar.current.isDate(expires, inSameDayAs: now)
        let day = today ? "today" : "on \(expires.formatted(.dateTime.weekday(.wide)))"
        return OwnNotice(id: "renew-\(Int(expires.timeIntervalSince1970))", level: .notice,
                         line: NoticeLine(title: "Renew the iPhone app", text: "It runs out \(day), use siboot",
                                          symbol: "iphone", route: .settingsPage("apps")))
    }

    /// When iOS says it, also with the app closed: a day ahead. Nil once that is over.
    static func renewalMoment(expires: Date?, now: Date = Date()) -> Date? {
        expires.map { $0.addingTimeInterval(-86_400) }.flatMap { $0 > now ? $0 : nil }
    }

    static func storage(songs: Int) -> OwnNotice? {
        guard songs > 0 else { return nil }
        return OwnNotice(id: "iphone-storage", level: .notice,
                         line: NoticeLine(title: "iPhone storage is full", text: "\(Format.songs(songs)) couldn’t be downloaded",
                                          symbol: "iphone", route: .downloads))
    }

    /// When the signature runs out: the profile inside the app is XML in a signed wrapper.
    static func expiry(profile: Data) -> Date? {
        guard let from = profile.range(of: Data("<?xml".utf8)),
              let to = profile.range(of: Data("</plist>".utf8), in: from.lowerBound..<profile.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: profile[from.lowerBound..<to.upperBound], format: nil) as? [String: Any]
        else { return nil }
        return plist["ExpirationDate"] as? Date
    }

    static func installedExpiry() -> Date? {
        Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
            .flatMap { try? Data(contentsOf: $0) }.flatMap(expiry)
    }

    static var installedBuild: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0" }
}

/// What the bell tells besides reminders and new releases. The server's are the same on every device.
@Observable
final class Notices {
    private(set) var items: [Notice] = []
    private(set) var off: Set<String> = []
    private var build: (newest: String?, security: String?)
    private var expires: Date?
    private var seenOwn: Set<String>
    @ObservationIgnored private var until: String?
    /// Cleared here: a list that was on its way doesn't bring them back.
    @ObservationIgnored private var cleared: Set<String> = []
    /// The same for those read here.
    @ObservationIgnored private var readHere: Set<String> = []

    init() {
        build = (nil, nil)
        seenOwn = Set(UserDefaults.standard.stringArray(forKey: "ownNoticesSeen") ?? [])
    }

    nonisolated struct Answer: Codable, Sendable {
        var items: [Notice]
        var until: String

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            // One of a shape this build doesn't know must not hide the others.
            items = try c.decode([Maybe].self, forKey: .items).compactMap(\.notice)
            until = try c.decode(String.self, forKey: .until)
        }
        private struct Maybe: Codable {
            var notice: Notice?
            init(from decoder: Decoder) throws { notice = try? Notice(from: decoder) }
            func encode(to encoder: Encoder) throws { try notice?.encode(to: encoder) }
        }
    }

    func isOn(_ topic: NoticeTopic) -> Bool { !off.contains(topic.rawValue) }
    func apply(off: Set<String>) { self.off = off }

    func own(noSpace songs: Int) -> [OwnNotice] {
        var out: [OwnNotice] = []
        if isOn(.appUpdates) {
            if let update = OwnNotice.update(installed: OwnNotice.installedBuild, newest: build.newest, security: build.security) { out.append(update) }
            if let renewal = OwnNotice.renewal(expires: expires) { out.append(renewal) }
        }
        if isOn(.iphoneStorage), let storage = OwnNotice.storage(songs: songs) { out.append(storage) }
        return out.sorted { $0.level > $1.level }
    }

    func isNew(_ own: OwnNotice) -> Bool { !seenOwn.contains(own.id) }

    /// The most serious new one.
    func level(noSpace songs: Int) -> NoticeLevel? {
        (items.filter(\.new).map(\.level) + own(noSpace: songs).filter(isNew).map(\.level)).max()
    }

    func load(_ api: API) async {
        expires = OwnNotice.installedExpiry()
        if api.demo == nil { await scheduleRenewal() }
        // Before 1.5.0 the server has none.
        if let list = try? await api.sendOffMain("GET", "/api/notices", as: Answer.self) {
            items = list.items.filter { NoticeLine($0) != nil && !cleared.contains($0.id) }.map { n in
                var n = n
                if readHere.contains(n.id) { n.read = true }
                return n
            }
            until = list.until
        }
        if let apps = try? await api.sendOffMain("GET", "/api/apps", as: AppsSettingsPage.Apps.self) {
            build = (apps.ios?.build, apps.ios?.security)
        }
    }

    static let renewalID = "renewal"

    /// A notification for the day before the signature runs out. Renewing moves it with the next start
    /// of the app; iOS can't look again by itself.
    private func scheduleRenewal() async {
        let center = UNUserNotificationCenter.current()
        guard isOn(.appUpdates), let moment = OwnNotice.renewalMoment(expires: expires), let expires else {
            center.removePendingNotificationRequests(withIdentifiers: [Self.renewalID])
            return
        }
        guard await center.notificationSettings().authorizationStatus == .authorized else { return }
        let content = UNMutableNotificationContent()
        content.title = "Renew the iPhone app"
        content.body = "Resonance stops opening tomorrow at \(expires.formatted(date: .omitted, time: .shortened)). Renew it with siboot in a-Shell; your downloads stay."
        content.sound = .default
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: moment)
        do {
            try await center.add(UNNotificationRequest(identifier: Self.renewalID, content: content,
                                                       trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        } catch {
            prefsLog.error("renewal notification not scheduled: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// They keep their place and lose their dot, on every device.
    func read(_ ids: [String], _ api: API) async {
        let fresh = items.filter { $0.unread && ids.contains($0.id) }.map(\.id)
        guard !fresh.isEmpty else { return }
        readHere.formUnion(fresh)
        for i in items.indices where fresh.contains(items[i].id) { items[i].read = true }
        do {
            try await api.call("POST", "/api/notices/read", body: ["ids": fresh])
        } catch {
            readHere.subtract(fresh)
            await load(api)
        }
    }

    /// The list is on screen.
    func see(_ api: API, noSpace songs: Int) async {
        let own = Set(own(noSpace: songs).map(\.id))
        if seenOwn != own {
            // Only what there is now: when a full iPhone fills up again, that is news.
            seenOwn = own
            UserDefaults.standard.set(Array(own), forKey: "ownNoticesSeen")
        }
        guard let until, items.contains(where: \.new) else { return }
        items = items.map { var n = $0; n.new = false; return n }
        // Not sent: the dot is back with the next load.
        try? await api.call("POST", "/api/notices/seen", body: ["until": until])
    }

    /// Only fun ones: a problem goes away when it is solved. False when the server couldn't be told.
    func clear(_ id: String, _ api: API) async -> Bool {
        cleared.insert(id)
        items.removeAll { $0.id == id }
        do {
            try await api.call("DELETE", "/api/notices/\(id)")
            return true
        } catch {
            cleared.remove(id)
            await load(api)
            return false
        }
    }

    func clear() { (items, until) = ([], nil) }
}
