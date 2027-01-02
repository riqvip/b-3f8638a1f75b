import Foundation

nonisolated struct NewRelease: Codable, Hashable, Identifiable, Sendable {
    var album: AlbumSummary
    /// "2026-12-28": the day it came out, or the day it was found when nobody knows.
    var date: String
    var new: Bool
    /// Opened or marked as read on any device. A server before 1.6.1 doesn't say it.
    var read: Bool?
    var unread: Bool { !(read ?? !new) }
    var id: String { album.id }

    /// "2 days ago", then the date.
    func dateText(_ now: Date = Date(), calendar: Calendar = .current) -> String {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let day = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return date }
        let days = calendar.dateComponents([.day], from: day, to: calendar.startOfDay(for: now)).day ?? 0
        return switch days {
        case ..<0: "Out soon"
        case 0: "Today"
        case 1: "Yesterday"
        case 2..<7: "\(days) days ago"
        default: day.formatted(.dateTime.month(.abbreviated).day())
        }
    }
}

/// New releases of the artists you follow, for the bell. Seen on one device is seen on all.
@Observable
final class NewReleases {
    private(set) var items: [NewRelease] = []
    private(set) var unseen = 0
    private(set) var failed = false
    @ObservationIgnored private var until: String?
    /// Cleared here: a list that was on its way doesn't bring them back.
    @ObservationIgnored private var cleared: Set<String> = []
    /// The same for those read here.
    @ObservationIgnored private var readHere: Set<String> = []

    nonisolated struct Answer: Codable, Sendable {
        var items: [NewRelease]
        var unseen: Int
        var until: String
    }

    func load(_ api: API) async {
        do {
            let list = try await api.sendOffMain("GET", "/api/new-releases", as: Answer.self)
            items = list.items.filter { !cleared.contains($0.id) }.map { r in
                var r = r
                if readHere.contains(r.id) { r.read = true }
                return r
            }
            (unseen, until, failed) = (list.unseen, list.until, false)
        } catch {
            // Before 1.3.0 the server has none.
            failed = items.isEmpty && (error as? APIError)?.status != 404
        }
    }

    /// The list is on screen.
    func see(_ api: API) async {
        guard unseen > 0, let until else { return }
        unseen = 0
        // Not sent: the dot is back with the next load.
        try? await api.call("POST", "/api/new-releases/seen", body: ["until": until])
    }

    /// They keep their place and lose their dot, on every device.
    func read(_ ids: [String], _ api: API) async {
        let fresh = items.filter { $0.unread && ids.contains($0.id) }.map(\.id)
        guard !fresh.isEmpty else { return }
        readHere.formUnion(fresh)
        for i in items.indices where fresh.contains(items[i].id) { items[i].read = true }
        do {
            try await api.call("POST", "/api/new-releases/read", body: ["ids": fresh])
        } catch {
            readHere.subtract(fresh)
            await load(api)
        }
    }

    /// Takes one out of the list, on every device. False when the server couldn't be told: it is back then.
    func clear(_ id: String, _ api: API) async -> Bool {
        cleared.insert(id)
        items.removeAll { $0.id == id }
        do {
            try await api.call("DELETE", "/api/new-releases/\(id)")
            return true
        } catch {
            cleared.remove(id)
            await load(api)
            return false
        }
    }

    func clear() { (items, unseen, until) = ([], 0, nil) }
}
