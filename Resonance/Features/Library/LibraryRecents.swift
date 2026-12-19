import Foundation

/// One item opened from Your Library's search, kept locally as a recent search.
nonisolated struct LibraryRecent: Codable, Hashable, Identifiable, Sendable {
    /// "liked", "local", "clips", "playlist", "folder", "album", "artist" or "mix".
    var kind: String
    var refId: String?
    var title: String
    var subtitle: String
    var artwork: String?
    var round: Bool = false
    var symbol: String?
    /// Whether the row shows a download marker, as in Your Library.
    var downloaded: Bool = false

    var id: String { kind + ":" + (refId ?? "") }
}

/// The local recent-search list: last 20, newest first, stored in UserDefaults.
nonisolated enum LibraryRecentStore {
    static let storageKey = "libraryRecentSearches"
    static let limit = 20

    static func load(_ defaults: UserDefaults = .standard) -> [LibraryRecent] {
        guard let data = defaults.data(forKey: storageKey),
              let items = try? JSONDecoder().decode([LibraryRecent].self, from: data) else { return [] }
        return Array(items.prefix(limit))
    }

    static func save(_ items: [LibraryRecent], defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(Array(items.prefix(limit))) else { return }
        defaults.set(data, forKey: storageKey)
    }

    static func adding(_ item: LibraryRecent, to items: [LibraryRecent]) -> [LibraryRecent] {
        var next = items.filter { $0.id != item.id }
        next.insert(item, at: 0)
        return Array(next.prefix(limit))
    }

    static func removing(_ item: LibraryRecent, from items: [LibraryRecent]) -> [LibraryRecent] {
        items.filter { $0.id != item.id }
    }
}
