import Foundation

// Shapes of the Resonance API (server/openapi.json), decoded with snake_case → camelCase.
// Fields the app doesn't need are left out; anything the server may omit is optional.

nonisolated struct ArtistRef: Codable, Hashable, Sendable {
    var id: String?
    var name: String
    var browseId: String?
    var kind: String?
}

nonisolated struct AlbumRef: Codable, Hashable, Sendable {
    var id: String?
    var title: String
    var year: Int?
    var browseId: String?
    /// The release of the album the song is on, unless that's the album's default one (1.2.0).
    var releaseId: String?
}

/// What a clip was cut from. The server sends more; the phone only needs to know that it is one.
nonisolated struct ClipInfo: Codable, Hashable, Sendable {
    var sourceTrackId: String?

    init(sourceTrackId: String?) { self.sourceTrackId = sourceTrackId }

    /// Never fails: a shape this build doesn't know must not take the whole list with it.
    init(from decoder: Decoder) throws {
        let c = try? decoder.container(keyedBy: CodingKeys.self)
        sourceTrackId = try? c?.decodeIfPresent(String.self, forKey: .sourceTrackId)
    }
}

nonisolated struct Track: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var artists: [ArtistRef]
    var album: AlbumRef?
    var artworkUrl: String?
    var artworkColor: String?
    var durationMs: Int?
    var explicit: Bool?
    var liked: Bool?
    var unavailable: Bool?
    var local: Bool?
    var playCount: Int?
    var msPlayed: Int?
    var trackNo: Int?
    var discNo: Int?
    var views: Int?
    var lastPlayedAt: String?
    /// A clip cut from another song's video (0.34).
    var clip: ClipInfo?
    var metadataEdited: Bool?
    var artworkCustom: Bool?
    var artworkMode: String?
    var firstPlayedAt: String?
    /// The server has its audio (web "on server" mark).
    var cached: Bool?
    /// What it plays from.
    var source: TrackOrigin?
    /// Where it belongs by itself, while it is played as a song of the album it was started from.
    var home: TrackHome?

    var artistLine: String { artists.map(\.name).joined(separator: ", ") }
    var isExplicit: Bool { explicit ?? false }
    var isUnavailable: Bool { unavailable ?? false }
    var isClip: Bool { clip != nil }
    var onSoundCloud: Bool { source?.provider == "soundcloud" }
    /// Queued by hand, a song is no part of the album it was picked on (web `onItsOwn`).
    var onItsOwn: Track {
        guard let home else { return self }
        var track = self
        track.album = home.album
        track.artworkUrl = home.artworkUrl
        track.artworkColor = home.artworkColor
        track.home = nil
        return track
    }
    var duration: TimeInterval { Double(durationMs ?? 0) / 1000 }
}

nonisolated struct TrackOrigin: Codable, Hashable, Sendable {
    var provider: String?
}

nonisolated struct TrackHome: Codable, Hashable, Sendable {
    var album: AlbumRef?
    var artworkUrl: String?
    var artworkColor: String?
}

nonisolated struct AlbumSummary: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var artists: [ArtistRef]
    var artworkUrl: String?
    var artworkColor: String?
    var kind: String?
    var year: Int?
    /// `YYYY`, `YYYY-MM` or `YYYY-MM-DD`, as far as the server knows it.
    var releaseDate: String?
    var trackCount: Int?
    var liked: Bool?
    var local: Bool?

    var artistLine: String { artists.map(\.name).joined(separator: ", ") }
    var kindLabel: String {
        switch kind?.lowercased() {
        case "single": "Single"
        case "ep": "EP"
        case "compilation": "Compilation"
        default: "Album"
        }
    }
}

nonisolated struct ArtistSummary: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var artworkUrl: String?
    var artworkColor: String?
    var bannerUrl: String?
    var kind: String?
    var liked: Bool?
    /// Up to two release titles, only when several artists have this name (server 1.4.0).
    var knownFor: [String]?

    /// The line under an artist in search; with several of that name it says which.
    var line: String { artistLine(kind: kind, knownFor: knownFor) }
}

/// "Artist", or "Artist · CUATRO, Golden Year" when the name alone doesn't tell who it is.
nonisolated func artistLine(kind: String?, knownFor: [String]?) -> String {
    ([kind == "channel" ? "Channel" : "Artist"] + (knownFor.flatMap { $0.isEmpty ? nil : [$0.joined(separator: ", ")] } ?? [])).joined(separator: " · ")
}

nonisolated struct PlaylistSummary: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var description: String?
    var artworkUrls: [String]?
    var coverUrl: String?
    var coverColor: String?
    var trackCount: Int?
    var durationMs: Int?
    var folderId: String?
    var readOnly: Bool?
    var version: Int?
    var updatedAt: String?
    var lastPlayedAt: String?
    var createdAt: String?
    /// A followed YouTube playlist: its songs come from YouTube, read-only.
    var origin: PlaylistOrigin?
    var spotifySync: PlaylistSpotifySync?

    var artwork: String? { coverUrl ?? artworkUrls?.first }
}

nonisolated struct PlaylistOrigin: Codable, Hashable, Sendable {
    var kind: String
    var playlistId: String
    var author: String?
    var syncedAt: String?
}

nonisolated struct PlaylistSpotifySync: Codable, Hashable, Sendable {
    var accountId: String
    var spotifyId: String
    var syncedAt: String?
    var hiddenCount: Int?
    var ownerName: Bool?
    var ownerDescription: Bool?
}

nonisolated struct Mix: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var subtitle: String
    var description: String?
    var kind: String?
    var color: String?
    var artworkUrls: [String]
    var trackCount: Int?
    var inLibrary: Bool?
}

nonisolated struct PlaylistItem: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var addedAt: String?
    var track: Track?
}

nonisolated struct Playlist: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var origin: PlaylistOrigin?
    var spotifySync: PlaylistSpotifySync?
    var description: String?
    var artworkUrls: [String]?
    var coverUrl: String?
    var coverColor: String?
    var trackCount: Int?
    var durationMs: Int?
    var readOnly: Bool?
    var version: Int?
    var items: [PlaylistItem]

    var artwork: String? { coverUrl ?? artworkUrls?.first }
    var tracks: [Track] { items.compactMap(\.track) }
}

nonisolated struct AlbumTrack: Codable, Hashable, Sendable {
    var disc: Int?
    var position: Int?
    var track: Track?
    /// A song with no source yet: only its name (title-only entries, Spotify history).
    var stub: Stub?
    var placeholderSearching: Bool?
}

nonisolated struct Stub: Codable, Hashable, Sendable {
    var title: String
    var artists: [String]
    var album: String?
    var durationMs: Int?
    var trackId: String?

    /// For "Find in album", which looks through songs.
    var asTrack: Track { Track(id: trackId ?? title, title: title, artists: artists.map { ArtistRef(id: nil, name: $0) }) }
}

nonisolated struct Album: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var artists: [ArtistRef]
    var artworkUrl: String?
    var artworkColor: String?
    var kind: String?
    var year: Int?
    var liked: Bool?
    var releaseDate: String?
    var durationMs: Int?
    var label: String?
    var description: String?
    var tracks: [AlbumTrack]
    var descriptionDetails: ShownDescription?
    /// The server still looks up its songs or cover: read it again shortly.
    var refreshing: Bool?
    var editions: [Release]?
    var editionId: String?
    var editable: Bool?
    var local: Bool?
    var removable: Bool?
    var edited: Bool?
    var canReset: Bool?
    var detailsEdited: Bool?
    var canResetDetails: Bool?
    var canResetReleases: Bool?
    var artworkCustom: Bool?
    var copyrights: [Copyright]?
    var playCount: Int?
    var msPlayed: Int?
    var stale: Bool?
    var artworkColorMuted: String?
    /// The release this was read as, unless that's the default one. The app fills it in.
    var release: String?

    /// The release the album shows unless another is asked for.
    var defaultRelease: String? { editions?.first { $0.selected }?.id }
    /// Marks what was asked for: `of` nil or the default release leaves its links plain.
    func read(as of: String?) -> Album {
        var album = self
        album.release = of == defaultRelease ? nil : of
        return album
    }

    var artistLine: String { artists.map(\.name).joined(separator: ", ") }
    /// The songs as played from this album: each belongs to it while it plays, and shows its cover
    /// unless the owner picked one for the song, which shows everywhere (as `album-play.ts`).
    var songs: [Track] {
        tracks.compactMap { entry in
            guard var track = entry.track else { return nil }
            track.home = TrackHome(album: track.album, artworkUrl: track.artworkUrl, artworkColor: track.artworkColor)
            track.album = AlbumRef(id: id, title: title, year: year, releaseId: release)
            if let artworkUrl, (track.artworkMode ?? "auto") == "auto" {
                track.artworkUrl = artworkUrl
                track.artworkColor = artworkColor
            }
            return track
        }
    }
    var summary: AlbumSummary {
        AlbumSummary(id: id, title: title, artists: artists, artworkUrl: artworkUrl, artworkColor: artworkColor, kind: kind, year: year,
                     trackCount: tracks.count, liked: liked, local: local)
    }
    /// The shown description, or the plain one with an old Wikipedia footer split off.
    var about: ShownDescription? {
        if let d = descriptionDetails { return d }
        guard let text = description?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if let r = text.range(of: #"\n+\s*From Wikipedia[^\n]*$"#, options: [.regularExpression, .caseInsensitive]) {
            return ShownDescription(text: String(text[..<r.lowerBound]), language: "und", sources: [DescriptionSource(source: "wikipedia", language: "und")])
        }
        return ShownDescription(text: text, language: "und", sources: [])
    }
}

nonisolated struct Copyright: Codable, Hashable, Sendable {
    var kind: String
    var text: String
}

nonisolated struct ShownDescription: Codable, Hashable, Sendable {
    var text: String
    var language: String?
    var sources: [DescriptionSource]

    var sourceLine: String {
        sources.map { s in
            let names = ["owner": "You", "youtube_music": "YouTube Music", "wikipedia": "Wikipedia", "theaudiodb": "TheAudioDB", "youtube": "YouTube channel"]
            var parts = [names[s.source] ?? s.source]
            if let t = s.title { parts.append(t) }
            if let l = s.language, l != "en", l != "und" { parts.append(l) }
            return parts.joined(separator: " · ") + (s.source == "wikipedia" ? " (CC BY-SA)" : "")
        }.joined(separator: " · ")
    }
}

nonisolated struct DescriptionSource: Codable, Hashable, Sendable {
    var source: String
    var title: String?
    var language: String?
}

/// One release of an album (`editions` on the album).
nonisolated struct Release: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var year: Int?
    var releaseDate: String?
    var artworkUrl: String?
    var labelLines: [String]?
    var selected: Bool
    var `default`: Bool?
    /// You made it the default. Only servers since 1.2.0 say so, and only they let you look at a
    /// release without choosing it.
    var chosen: Bool?
    var kind: String?
    var songCount: Int?
    var fromSource: Bool?
    var edited: Bool?
    var artworkCustom: Bool?

    var detail: String {
        let n = songCount ?? 0
        return [year.map(String.init), kind.map(AlbumKind.label), "\(n) \(n == 1 ? "song" : "songs")",
                chosen != nil && selected ? "Default" : nil].compactMap { $0 }.joined(separator: " · ")
    }
}

nonisolated enum AlbumKind {
    static func label(_ kind: String?) -> String {
        switch kind?.lowercased() {
        case "single": "Single"
        case "ep": "EP"
        case "compilation": "Compilation"
        default: "Album"
        }
    }
}

nonisolated struct YouTubePlaylist: Codable, Hashable, Sendable {
    var playlistId: String
    var title: String
    var artworkUrl: String?
    var author: String?
    var itemCount: Int?
    var kind: String?
}

nonisolated struct Artist: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var artworkUrl: String?
    var artworkColor: String?
    var bannerUrl: String?
    var kind: String?
    var liked: Bool?
    var description: String?
    var genres: [String]?
    var playCount: Int?
    var msPlayed: Int?
    var firstPlayedAt: String?
    var lastPlayedAt: String?
    var topTracks: [Track]
    var albums: [AlbumSummary]
    var singles: [AlbumSummary]
    var playlists: [YouTubePlaylist]?
    var descriptionDetails: ShownDescription?
    var stale: Bool?
    var artworkColorMuted: String?
    var aboutUrl: String?
    var artworkFallback: Bool?
    var unmatchedTracks: [Track]?
    /// The server still looks the page up: read it again shortly.
    var refreshing: Bool?
    var artworkCustom: Bool?
    var canResetDetails: Bool?

    /// What the card in Now playing shows, and what is kept of it offline.
    var cardPhoto: String? { aboutBig ?? bannerUrl ?? artworkUrl }

    /// The About photo big whatever its size, else the round picture, else text only (web `aboutPhotos`).
    var aboutBig: String? {
        guard let url = aboutUrl else { return nil }
        return url.components(separatedBy: "?")[0] + "?s=1024"
    }
    var aboutRound: String? {
        guard aboutBig == nil, let url = artworkUrl, artworkFallback != true else { return nil }
        return url
    }
}

nonisolated struct MixDetails: Codable, Hashable, Sendable {
    var mix: Mix
    var tracks: [Track]
}

nonisolated struct SongChart: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var kind: String?
    var tracks: [Track]
}

nonisolated struct SongCharts: Codable, Hashable, Sendable {
    var country: String
    var charts: [SongChart]
    var countries: [ChartCountry]?
    var artists: [ChartArtist]?
    var updatedAt: String?
}

nonisolated struct ChartCountry: Codable, Hashable, Sendable { var code: String; var name: String }

nonisolated struct ChartArtist: Codable, Hashable, Sendable {
    var rank: Int
    var trend: String?
    var name: String
    var browseId: String
    var artworkUrl: String?
    var artistId: String?
}

// MARK: Home

nonisolated enum HomeItem: Codable, Hashable, Sendable, Identifiable {
    case playlist(PlaylistSummary)
    case album(AlbumSummary)
    case artist(ArtistSummary, reason: String?)
    case liked(count: Int)
    case mix(Mix)
    case track(Track)

    var id: String {
        switch self {
        case .playlist(let p): "playlist:\(p.id)"
        case .album(let a): "album:\(a.id)"
        case .artist(let a, _): "artist:\(a.id)"
        case .liked: "liked"
        case .mix(let m): "mix:\(m.id)"
        case .track(let t): "track:\(t.id)"
        }
    }

    private enum Keys: String, CodingKey { case type, playlist, album, artist, reason, count, mix, track }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "playlist": self = .playlist(try c.decode(PlaylistSummary.self, forKey: .playlist))
        case "album": self = .album(try c.decode(AlbumSummary.self, forKey: .album))
        case "artist": self = .artist(try c.decode(ArtistSummary.self, forKey: .artist), reason: try c.decodeIfPresent(String.self, forKey: .reason))
        case "liked": self = .liked(count: try c.decode(Int.self, forKey: .count))
        case "mix": self = .mix(try c.decode(Mix.self, forKey: .mix))
        case "track": self = .track(try c.decode(Track.self, forKey: .track))
        case let other: throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown home item \(other)")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .playlist(let p): try c.encode("playlist", forKey: .type); try c.encode(p, forKey: .playlist)
        case .album(let a): try c.encode("album", forKey: .type); try c.encode(a, forKey: .album)
        case .artist(let a, let r): try c.encode("artist", forKey: .type); try c.encode(a, forKey: .artist); try c.encodeIfPresent(r, forKey: .reason)
        case .liked(let n): try c.encode("liked", forKey: .type); try c.encode(n, forKey: .count)
        case .mix(let m): try c.encode("mix", forKey: .type); try c.encode(m, forKey: .mix)
        case .track(let t): try c.encode("track", forKey: .type); try c.encode(t, forKey: .track)
        }
    }
}

/// Decodes a list element by element, dropping the ones this app version can't read instead of
/// failing the whole screen (the server may add new kinds of items).
/// Decodes to nil where the value has a shape this build doesn't know, instead of failing
/// everything around it.
nonisolated struct Loose<Value: Decodable & Sendable>: Decodable, Sendable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

nonisolated struct Lenient<Element: Codable & Hashable & Sendable>: Codable, Hashable, Sendable {
    var items: [Element]
    init(_ items: [Element]) { self.items = items }
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var out: [Element] = []
        while !c.isAtEnd {
            if let value = try? c.decode(Element.self) { out.append(value) } else { _ = try? c.decode(Skip.self) }
        }
        items = out
    }
    func encode(to encoder: Encoder) throws { try items.encode(to: encoder) }
    private struct Skip: Decodable {}
}

nonisolated struct HomeSection: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var subtitle: String?
    var items: Lenient<HomeItem>
}

nonisolated struct Home: Codable, Hashable, Sendable {
    var sections: [HomeSection]
}

// MARK: Search

nonisolated struct SearchSong: Codable, Hashable, Sendable {
    var videoId: String
    var trackId: String?
    var title: String
    var artists: [ArtistRef]
    var album: AlbumRef?
    var artworkUrl: String?
    var durationMs: Int?
    var explicit: Bool?

    var artistLine: String { artists.map(\.name).joined(separator: ", ") }
}

nonisolated struct SearchAlbum: Codable, Hashable, Sendable {
    var browseId: String
    var title: String
    var artists: [ArtistRef]
    var artworkUrl: String?
    var kind: String?
    var year: Int?
}

nonisolated struct SearchArtist: Codable, Hashable, Sendable {
    var browseId: String
    var id: String?
    var name: String
    var artworkUrl: String?
    var artistKind: String?
    var knownFor: [String]?
    var namesakes: [ArtistSummary]?

    var line: String { artistLine(kind: artistKind, knownFor: knownFor) }

    /// YouTube Music has one page for all artists of this name: the other pages follow theirs.
    static func withNamesakes(_ found: [SearchArtist]) -> [SearchArtist] {
        found.flatMap { a in
            [a] + (a.namesakes ?? []).map {
                SearchArtist(browseId: $0.id, id: $0.id, name: $0.name, artworkUrl: $0.artworkUrl, artistKind: $0.kind, knownFor: $0.knownFor)
            }
        }
    }
}

nonisolated enum SearchItem: Codable, Hashable, Sendable {
    case song(SearchSong)
    case album(SearchAlbum)
    case artist(SearchArtist)
    case playlist(YouTubePlaylist)

    // The server sends these untagged; each has a field only it carries.
    private enum Keys: String, CodingKey { case videoId, playlistId, artistKind, browseId }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        if c.contains(.videoId) { self = .song(try SearchSong(from: decoder)) }
        else if c.contains(.playlistId) { self = .playlist(try YouTubePlaylist(from: decoder)) }
        else if c.contains(.artistKind) { self = .artist(try SearchArtist(from: decoder)) }
        else { self = .album(try SearchAlbum(from: decoder)) }
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .song(let s): try s.encode(to: encoder)
        case .album(let a): try a.encode(to: encoder)
        case .artist(let a): try a.encode(to: encoder)
        case .playlist(let p): try p.encode(to: encoder)
        }
    }
}

nonisolated struct SearchResults: Codable, Hashable, Sendable {
    var results: Lenient<SearchItem>
    var mixes: [Mix]
}

nonisolated struct LibrarySearch: Codable, Hashable, Sendable {
    var tracks: [Track]
    var albums: [AlbumSummary]
    var artists: [ArtistSummary]
    var playlists: [PlaylistSummary]
}

// MARK: Library

nonisolated struct Folder: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var parentId: String?
    /// The server sends it; used by the Library date scrubber ("Recently added").
    var createdAt: String?
}

nonisolated enum LibraryNode: Codable, Hashable, Sendable, Identifiable {
    case folder(Folder)
    case playlist(PlaylistSummary)

    var id: String {
        switch self {
        case .folder(let f): "folder:\(f.id)"
        case .playlist(let p): "playlist:\(p.id)"
        }
    }

    private enum Keys: String, CodingKey { case kind }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        if try c.decode(String.self, forKey: .kind) == "folder" { self = .folder(try Folder(from: decoder)) }
        else { self = .playlist(try PlaylistSummary(from: decoder)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .folder(let f): try c.encode("folder", forKey: .kind); try f.encode(to: encoder)
        case .playlist(let p): try c.encode("playlist", forKey: .kind); try p.encode(to: encoder)
        }
    }
}

nonisolated struct Pin: Codable, Hashable, Sendable {
    var kind: String
    var id: String?
}

nonisolated struct LibraryCount: Codable, Hashable, Sendable {
    var trackCount: Int?
    var lastPlayedAt: String?
}

nonisolated struct SavedMix: Codable, Hashable, Sendable {
    var id: String
    var mix: Mix
    var lastPlayedAt: String?
    /// The server sends it; used by the Library date scrubber ("Recently added").
    var addedAt: String?
}

nonisolated struct RootEntry: Codable, Hashable, Sendable {
    var kind: String
    var id: String?
}

nonisolated struct LibraryTree: Codable, Hashable, Sendable {
    var nodes: Lenient<LibraryNode>
    var rootOrder: [RootEntry]?
    var pins: [Pin]
    var mixes: [SavedMix]
    var local: LibraryCount?
    var clips: LibraryCount?
    var liked: LibraryCount?
}

nonisolated struct LikedAlbum: Codable, Hashable, Sendable {
    var album: AlbumSummary
    var likedAt: String?
    var lastPlayedAt: String?

    init(from decoder: Decoder) throws {
        album = try AlbumSummary(from: decoder)
        let c = try decoder.container(keyedBy: Keys.self)
        likedAt = try c.decodeIfPresent(String.self, forKey: .likedAt)
        lastPlayedAt = try c.decodeIfPresent(String.self, forKey: .lastPlayedAt)
    }
    init(album: AlbumSummary, likedAt: String?) { self.album = album; self.likedAt = likedAt }
    func encode(to encoder: Encoder) throws {
        try album.encode(to: encoder)
        var c = encoder.container(keyedBy: Keys.self)
        try c.encodeIfPresent(likedAt, forKey: .likedAt)
        try c.encodeIfPresent(lastPlayedAt, forKey: .lastPlayedAt)
    }
    private enum Keys: String, CodingKey { case likedAt, lastPlayedAt }
}

nonisolated struct LikedArtist: Codable, Hashable, Sendable {
    var artist: ArtistSummary
    var likedAt: String?
    var lastPlayedAt: String?

    init(from decoder: Decoder) throws {
        artist = try ArtistSummary(from: decoder)
        let c = try decoder.container(keyedBy: Keys.self)
        likedAt = try c.decodeIfPresent(String.self, forKey: .likedAt)
        lastPlayedAt = try c.decodeIfPresent(String.self, forKey: .lastPlayedAt)
    }
    init(artist: ArtistSummary, likedAt: String?) { self.artist = artist; self.likedAt = likedAt }
    func encode(to encoder: Encoder) throws {
        try artist.encode(to: encoder)
        var c = encoder.container(keyedBy: Keys.self)
        try c.encodeIfPresent(likedAt, forKey: .likedAt)
        try c.encodeIfPresent(lastPlayedAt, forKey: .lastPlayedAt)
    }
    private enum Keys: String, CodingKey { case likedAt, lastPlayedAt }
}

nonisolated struct LikedAlbums: Codable, Hashable, Sendable { var items: [LikedAlbum] }
nonisolated struct LikedArtists: Codable, Hashable, Sendable { var items: [LikedArtist] }

nonisolated struct LikedTrack: Codable, Hashable, Sendable {
    var likedAt: String?
    var track: Track
}

nonisolated struct LikedTracks: Codable, Hashable, Sendable {
    var items: [LikedTrack]
    var nextCursor: String?
    var total: Int
}

nonisolated struct LikedIds: Codable, Hashable, Sendable {
    var tracks: [String]
    var albums: [String]
    var artists: [String]
}

// MARK: Playback

nonisolated struct PrepareResult: Codable, Hashable, Sendable {
    var status: String
    var streamUrl: String
    var format: String
    var sourceId: String?
    var loudnessLufs: Double?
    /// The same over the song's whole album.
    var albumLoudnessLufs: Double?
    var durationMs: Int?
}

nonisolated struct LyricLine: Codable, Hashable, Sendable {
    var ms: Int
    var text: String
}

nonisolated struct Lyrics: Codable, Hashable, Sendable {
    var instrumental: Bool
    var plain: String?
    var synced: [LyricLine]?
}

nonisolated struct PlayContext: Codable, Hashable, Sendable {
    var type: String
    var id: String?
    /// The release of the album that plays, when it isn't the default one (1.2.0).
    var releaseId: String?

    /// The same list, whichever release of an album plays.
    func sameList(as other: PlayContext?) -> Bool { type == other?.type && id == other?.id }

    /// Whether this release of an album is the one in `playing`; `standard` is the album's default one,
    /// which a list without a release plays.
    func isRelease(of playing: PlayContext?, standard: String?) -> Bool {
        sameList(as: playing) && (playing?.releaseId ?? standard) == (releaseId ?? standard)
    }
}

nonisolated struct PlaybackEvent: Codable, Hashable, Sendable {
    var eventId: String
    var playId: String
    var type: String
    var trackId: String
    var positionMs: Int
    var clientTs: String
    var context: PlayContext?
    var shuffle: Bool
    var `repeat`: String
    var extra: EventExtra?
}

nonisolated struct EventExtra: Codable, Hashable, Sendable {
    var fromMs: Int?
    var toMs: Int?
    var reason: String?
    var sourceId: String?
    var code: String?
    /// The device's IANA time zone on play_start, so Stats puts the listen on the local day.
    var tz: String?
}

nonisolated struct AuthStatus: Codable, Hashable, Sendable {
    var authenticated: Bool
    var passkeyLoginAvailable: Bool
    var setupRequired: Bool
}

nonisolated struct Health: Codable, Hashable, Sendable {
    var status: String
    var version: String
}

nonisolated struct RecentSearch: Codable, Hashable, Sendable, Identifiable {
    var kind: String
    var id: String
    var track: Track?
    var album: AlbumSummary?
    var artist: ArtistSummary?
    var playlist: PlaylistSummary?
    var key: String { "\(kind):\(id)" }
}

nonisolated struct RecentSearches: Codable, Hashable, Sendable { var items: Lenient<RecentSearch> }
