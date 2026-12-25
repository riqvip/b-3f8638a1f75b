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
    /// Added by autoplay after the list ran out (batch 25).
    var autoplay: Bool?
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
    /// When it last played, stamped by the server and kept while paused (batch 25).
    var playedAt: String?
    /// When this was reported, stamped by the server.
    var reportedAt: String? = nil
    /// The song is on its way: "fetching" (from YouTube) or "loading" (buffering), batch 25.
    var busy: String? = nil
    /// Why the song couldn't play, as that device shows it (batch 25).
    var error: RemoteError? = nil
}

nonisolated struct RemoteError: Codable, Hashable, Sendable {
    var message: String
    var retryable: Bool
}

/// Which device to show while nothing plays: the one that played last (`played_at`), never
/// one that only sent a paused update (batch 25: a paused PC app showed and controlled Edge's
/// idle player). The same rule as the web app's device-state.ts.
nonisolated enum DevicePresence {
    /// A server RFC 3339 time, any number of fraction digits, in seconds since 1970.
    static func time(_ s: String?) -> Double? {
        guard var base = s else { return nil }
        var fraction = 0.0
        if let dot = base.firstIndex(of: ".") {
            let rest = base[base.index(after: dot)...]
            let digits = rest.prefix { $0.isNumber }
            fraction = Double("0." + digits) ?? 0
            base = String(base[..<dot]) + String(rest.dropFirst(digits.count))
        }
        guard let date = ISO8601DateFormatter().date(from: base) else { return nil }
        return date.timeIntervalSince1970 + fraction
    }

    /// Did `a` play more recently than `b`? Never played is oldest; a shown device without a
    /// song gives way to any device with one.
    static func playedLater(_ a: RemoteState, than b: RemoteState?) -> Bool {
        guard a.trackId != nil else { return false }
        guard let b, b.trackId != nil else { return true }
        guard let at = time(a.playedAt) else { return false }
        guard let bt = time(b.playedAt) else { return true }
        return at > bt
    }

    /// For a fresh connection: the device that played last, this iPhone included.
    static func lastPlayed(_ states: [String: RemoteState]) -> String? {
        states
            .compactMap { id, s in s.trackId == nil ? nil : time(s.playedAt).map { (id, $0) } }
            .max { $0.1 < $1.1 }?
            .0
    }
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
