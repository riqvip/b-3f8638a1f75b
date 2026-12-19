import Foundation

// The `/ws` Devices 2.0 protocol's shapes (docs/api.md §3).

nonisolated struct DeviceGroup: Codable, Hashable, Sendable {
    var id: String
    var leader: String
    var role: String
}

nonisolated struct Device: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var kind: String
    var platform: String?
    var downloadCodec: String?
    var online: Bool
    var canPlay: Bool
    var playing: Bool
    var playingSince: String?
    var group: DeviceGroup?
    var lastSeenAt: String?

    var symbol: String {
        switch kind {
        case "phone": "iphone"
        case "tablet": "ipad"
        case "desktop": "laptopcomputer"
        default: "hifispeaker"
        }
    }
}

nonisolated struct RemoteArtist: Codable, Hashable, Sendable { var id: String; var name: String }
nonisolated struct RemoteAlbum: Codable, Hashable, Sendable { var id: String; var title: String }

nonisolated struct RemoteTrack: Codable, Hashable, Sendable {
    var id: String
    var title: String
    var artists: [RemoteArtist]
    var album: RemoteAlbum?
    var artworkUrl: String?
    var durationMs: Int?

    var artistLine: String { artists.map(\.name).joined(separator: ", ") }

    var asTrack: Track {
        Track(id: id, title: title, artists: artists.map { ArtistRef(id: $0.id, name: $0.name) },
              album: album.map { AlbumRef(id: $0.id, title: $0.title) }, artworkUrl: artworkUrl, durationMs: durationMs)
    }
}

nonisolated struct QueueRef: Codable, Hashable, Sendable {
    var uid: String
    var trackId: String
    var queued: Bool?
}

nonisolated struct RemoteContext: Codable, Hashable, Sendable {
    var type: String
    var id: String?
    var name: String?
}

nonisolated struct SleepState: Codable, Hashable, Sendable {
    var leftMs: Int?
    var endOfSong: Bool
}

nonisolated struct RemoteState: Codable, Hashable, Sendable {
    var version: Int
    var trackId: String?
    var track: RemoteTrack?
    var positionMs: Int
    var paused: Bool
    var volume: Double
    var muted: Bool
    var shuffle: Bool
    var `repeat`: String
    var queue: [QueueRef]
    var queueTotal: Int
    var currentUid: String?
    var context: RemoteContext?
    var anchorMs: Double?
    var following: String?
    var sleep: SleepState?
}

/// The queue as saved for this device (`/api/player/state`).
nonisolated struct PlayerStateBody: Codable, Hashable, Sendable {
    var queue: [QueueRef]
    var currentUid: String?
    var positionMs: Int
    var shuffle: Bool
    var `repeat`: String
    var originalOrder: [String]?
    var context: PlayContext?
}

nonisolated struct SavedPlayerState: Codable, Hashable, Sendable {
    var state: PlayerStateBody?
    var version: Int
}
