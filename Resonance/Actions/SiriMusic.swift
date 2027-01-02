import AppIntents
import Foundation
import MediaIntents

// "Play …" without naming Resonance (iOS 27, Apple Intelligence): Siri asks `SiriMusicQuery` for what
// was said and plays the answer with `SiriPlayAction`. Apple fixes the shape of all types here
// (`.audio` schemas). Which app Siri asks is iOS's own choice.

/// Apple's checker wants a name of its own for every query, and a search by name for every type.
/// The IDs are `MusicChoice`'s, and "song:<id>" or "video:<YouTube ID>" for a song.
@AppEntity(schema: .audio.artist)
struct SiriArtist {
    static let defaultQuery = SiriArtistQuery()
    let id: String
    var name: String

    init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "Artist") }

    struct SiriArtistQuery: EntityStringQuery {
        @MainActor
        func entities(for identifiers: [String]) async throws -> [SiriArtist] {
            await AppModel.shared.siriMusic(identifiers).compactMap { if case .artist(let a) = $0 { a } else { nil } }
        }

        @MainActor
        func entities(matching string: String) async throws -> [SiriArtist] {
            try await AppModel.shared.siriMusic(said: string, only: .artist).compactMap { if case .artist(let a) = $0 { a } else { nil } }
        }
    }
}

@AppEntity(schema: .audio.album)
struct SiriAlbum {
    static let defaultQuery = SiriAlbumQuery()
    let id: String
    var title: String
    var artistName: String
    var artists: [SiriArtist]
    var universalProductCode: String?

    init(id: String, title: String, artistName: String) {
        self.id = id
        self.title = title
        self.artistName = artistName
        artists = []
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "\(artistName)") }

    struct SiriAlbumQuery: EntityStringQuery {
        @MainActor
        func entities(for identifiers: [String]) async throws -> [SiriAlbum] {
            await AppModel.shared.siriMusic(identifiers).compactMap { if case .album(let a) = $0 { a } else { nil } }
        }

        @MainActor
        func entities(matching string: String) async throws -> [SiriAlbum] {
            try await AppModel.shared.siriMusic(said: string, only: .album).compactMap { if case .album(let a) = $0 { a } else { nil } }
        }
    }
}

@AppEntity(schema: .audio.song)
struct SiriSong {
    static let defaultQuery = SiriSongQuery()
    let id: String
    var title: String
    var artistName: String
    var composerName: String?
    var albumTitle: String?
    var artists: [SiriArtist]
    var album: SiriAlbum?
    var composers: [SiriArtist]
    var internationalStandardRecordingCode: String?

    init(id: String, title: String, artistName: String, albumTitle: String?) {
        self.id = id
        self.title = title
        self.artistName = artistName
        self.albumTitle = albumTitle
        artists = []
        composers = []
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "\(artistName)") }

    struct SiriSongQuery: EntityStringQuery {
        @MainActor
        func entities(for identifiers: [String]) async throws -> [SiriSong] {
            await AppModel.shared.siriMusic(identifiers).compactMap { if case .song(let s) = $0 { s } else { nil } }
        }

        @MainActor
        func entities(matching string: String) async throws -> [SiriSong] {
            try await AppModel.shared.siriMusic(said: string, only: .song).compactMap { if case .song(let s) = $0 { s } else { nil } }
        }
    }
}

@UnionValue
enum SiriPlaylistOwner {
    case person(IntentPerson)
    case name(String)
}

@AppEntity(schema: .audio.playlist)
struct SiriPlaylist {
    static let defaultQuery = SiriPlaylistQuery()
    let id: String
    var title: String
    var owner: SiriPlaylistOwner?
    var createdByMe: Bool?
    var curatedForMe: Bool?

    init(id: String, title: String, mix: Bool) {
        self.id = id
        self.title = title
        createdByMe = !mix
        curatedForMe = mix
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "Playlist") }

    struct SiriPlaylistQuery: EntityStringQuery {
        @MainActor
        func entities(for identifiers: [String]) async throws -> [SiriPlaylist] {
            await AppModel.shared.siriMusic(identifiers).compactMap { if case .playlist(let p) = $0 { p } else { nil } }
        }

        @MainActor
        func entities(matching string: String) async throws -> [SiriPlaylist] {
            try await AppModel.shared.siriMusic(said: string, only: .playlist).compactMap { if case .playlist(let p) = $0 { p } else { nil } }
        }
    }
}

@UnionValue
enum SiriMusic {
    case song(SiriSong)
    case album(SiriAlbum)
    case artist(SiriArtist)
    case playlist(SiriPlaylist)
}

/// Finds what was said.
struct SiriMusicQuery: IntentValueQuery {
    @MainActor
    func values(for input: AudioSearch) async throws -> [SiriMusic] {
        switch input.criteria {
        case .searchQuery(let said): return try await AppModel.shared.siriMusic(said: said)
        case .url(let links): return try await AppModel.shared.siriMusic(links: links)
        case .unspecified: return try await AppModel.shared.siriAnything()
        @unknown default: return []
        }
    }
}

@AppEnum(schema: .audio.playbackAttributes)
enum SiriPlayback: String {
    case shuffle
    case `repeat`

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.shuffle: "Shuffle", .repeat: "Repeat"]
}

@AppEnum(schema: .audio.queueInsertionLocation)
enum SiriQueuePlace: String {
    case next
    case tail

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.next: "Play Next", .tail: "Play Last"]
}

/// Part of Apple's shape; Resonance prepares nothing ahead.
@AppEntity(schema: .audio.warmupAudioQueueResult)
struct SiriPreparedQueue {
    static let defaultQuery = SiriPreparedQueueQuery()
    let id: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "Queue") }

    struct SiriPreparedQueueQuery: EntityStringQuery {
        func entities(for identifiers: [String]) async throws -> [SiriPreparedQueue] { [] }
        func entities(matching string: String) async throws -> [SiriPreparedQueue] { [] }
    }
}

/// Only for Siri: the Shortcuts app has Play Music.
@AppIntent(schema: .audio.playAudio)
struct SiriPlayAction: AudioStartingIntent {
    static let isAssistantOnly = true

    var audioEntity: SiriMusic
    var playbackAttributes: Set<SiriPlayback>
    var warmupAudioQueueResult: SiriPreparedQueue?
    var queueLocation: SiriQueuePlace?

    @MainActor
    func perform() async throws -> some IntentResult {
        try await AppModel.shared.playForSiri(audioEntity, shuffled: playbackAttributes.contains(.shuffle),
                                              repeated: playbackAttributes.contains(.repeat), queue: queueLocation)
        return .result()
    }
}

extension SiriMusic {
    init(_ choice: MusicChoice) {
        self = switch choice.kind {
        case .artist: .artist(SiriArtist(id: choice.id, name: choice.name))
        case .album: .album(SiriAlbum(id: choice.id, title: choice.name, artistName: choice.artistName ?? ""))
        case .liked, .playlist, .mix: .playlist(SiriPlaylist(id: choice.id, title: choice.name, mix: choice.kind == .mix))
        }
    }

    init(_ song: Track) {
        self = .song(SiriSong(id: "song:\(song.id)", title: song.title, artistName: song.artistLine, albumTitle: song.album?.title))
    }

    init(_ song: SearchSong) {
        self = .song(SiriSong(id: song.trackId.map { "song:\($0)" } ?? "video:\(song.videoId)", title: song.title,
                              artistName: song.artistLine, albumTitle: song.album?.title))
    }

    var id: String {
        switch self {
        case .song(let s): s.id
        case .album(let a): a.id
        case .artist(let a): a.id
        case .playlist(let p): p.id
        }
    }
}
