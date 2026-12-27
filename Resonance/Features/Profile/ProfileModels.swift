import Foundation

nonisolated struct HistoryAccount: Codable, Hashable, Sendable { var id: String; var label: String }

nonisolated struct HistoryItem: Codable, Hashable, Sendable, Identifiable {
    var playId: String
    var startedAt: String
    var msPlayed: Int
    var origin: String
    var device: String?
    var account: HistoryAccount?
    var track: Track
    var id: String { playId }
}

nonisolated struct HistoryPage: Codable, Hashable, Sendable {
    var items: [HistoryItem]
    var nextBefore: String?
    var total: Int?
}

nonisolated struct DeletedItem: Codable, Hashable, Sendable, Identifiable {
    var kind: String
    var id: String
    var title: String
    var subtitle: String?
    var artworkUrl: String?
    var artworkUrls: [String]?
    var deletedAt: String
    var purgeAt: String
    var trackKind: String?
    var key: String { "\(kind):\(id)" }
}

nonisolated struct DeletedItems: Codable, Hashable, Sendable { var items: [DeletedItem] }

nonisolated struct StatsPrevious: Codable, Hashable, Sendable {
    var plays: Int
    var msPlayed: Int
    var tracks: Int
    var artists: Int
}

nonisolated struct StatsOverview: Codable, Hashable, Sendable {
    var plays: Int
    var msPlayed: Int
    var tracks: Int
    var artists: Int
    var albums: Int
    var activeDays: Int
    var days: Int
    var newArtists: Int
    var newTracks: Int
    var skipRate: Double?
    var completionRate: Double?
    var previous: StatsPrevious?
}

nonisolated struct TopItem: Codable, Hashable, Sendable {
    var rank: Int
    var previousRank: Int?
    var plays: Double
    var msPlayed: Double
    var track: Track?
    var artist: ArtistSummary?
    var album: AlbumSummary?
    var genre: String?
}

nonisolated struct TopList: Codable, Hashable, Sendable { var items: [TopItem] }

nonisolated struct TimelinePoint: Codable, Hashable, Sendable {
    var start: String
    var plays: Int
    var msPlayed: Int
}

nonisolated struct Timeline: Codable, Hashable, Sendable {
    var bucket: String
    var items: [TimelinePoint]
}

nonisolated struct ClockCell: Codable, Hashable, Sendable {
    var weekday: Int
    var hour: Int
    var plays: Int
    var msPlayed: Int
}

nonisolated struct ListeningClock: Codable, Hashable, Sendable { var cells: [ClockCell] }

nonisolated struct Streak: Codable, Hashable, Sendable { var days: Int; var from: String; var to: String }

nonisolated struct Streaks: Codable, Hashable, Sendable {
    var current: Streak?
    var longest: Streak?
    var longestInRange: Streak?
}

nonisolated struct DeviceStat: Codable, Hashable, Sendable {
    var name: String
    var kind: String
    var plays: Int
    var msPlayed: Int
}

nonisolated struct DeviceStats: Codable, Hashable, Sendable { var items: [DeviceStat] }

/// Where one of your clips or files sits in a song: what it plays (`main`), or a backup.
nonisolated struct OwnSource: Codable, Hashable, Sendable {
    var trackId: String
    var main: Bool

    /// The songs with one as a backup, also when they play another of yours.
    static func linked(_ sources: [OwnSource]) -> Set<String> {
        Set(sources.filter { !$0.main }.map(\.trackId))
    }
}

/// The Clips or Local files list, with the songs that have one linked.
nonisolated struct OwnTracks: Sendable {
    var tracks: [Track] = []
    var linked: Set<String> = []
}

nonisolated struct LocalTracks: Codable, Hashable, Sendable {
    var tracks: [Track]
    var sources: [OwnSource]?
    var nextCursor: String?
}
