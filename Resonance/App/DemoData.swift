import Foundation

/// Synthetic data for demo mode (`--demo`): UI tests and screenshots never touch a real server or
/// anyone's library. Every name here is made up.
final class DemoData {
    let artists: [ArtistSummary]
    let albums: [AlbumSummary]
    let tracks: [Track]
    let playlists: [PlaylistSummary]
    let mixes: [Mix]

    init() {
        let artistNames = ["Velvet Static", "Mira Holloway", "The Paper Lanterns", "Kito Rain", "Northbound Echo", "Saffron Hill", "Juno Park", "Ash & Ember"]
        artists = artistNames.enumerated().map { i, name in
            ArtistSummary(id: "artist-\(i)", name: name, artworkUrl: "demo:artist\(i)", artworkColor: nil, bannerUrl: "demo:banner\(i)", kind: i == 3 ? "channel" : "artist", liked: i < 4)
        }
        let albumTitles = ["Glass Harbor", "Midnight Orchard", "Low Tide Radio", "Paper Moons", "Signal Fires", "Soft Machinery", "Golden Hour Static", "Afterglow District"]
        albums = albumTitles.enumerated().map { i, title in
            AlbumSummary(id: "album-\(i)", title: title, artists: [ArtistRef(id: "artist-\(i)", name: artistNames[i])], artworkUrl: "demo:album\(i)",
                         kind: i % 3 == 2 ? "single" : "album", year: 2018 + i, trackCount: 10, liked: i < 5)
        }
        let songTitles = ["Neon Tide", "Paper Planes at Dusk", "Holloway Lights", "Static Bloom", "Northern Wires", "Slow Satellites", "Saffron Skies",
                          "Ember Lines", "Midnight Orchard", "Glass Harbor", "Quiet Engines", "Tidal Hearts", "Echo Valley", "Lantern Season",
                          "Velvet Morning", "Kites in Winter", "Signal Fires", "Afterglow", "Soft Machinery", "Golden Hour", "Drift", "Coastline",
                          "Parallel Streets", "Moonlit Arcade"]
        tracks = songTitles.enumerated().map { i, title in
            let a = i % artistNames.count
            return Track(id: "track-\(i)", title: title, artists: [ArtistRef(id: "artist-\(a)", name: artistNames[a])],
                         album: AlbumRef(id: "album-\(a)", title: albumTitles[a], year: 2018 + a), artworkUrl: "demo:album\(a)",
                         artworkColor: ["#5b2a86", "#1e5f74", "#8a3b12", "#24543a", "#3b3f8a", "#7a1f3d", "#5c5a12", "#1f4a6e"][a],
                         durationMs: 150_000 + (i * 7_919) % 120_000, explicit: i % 7 == 3, liked: i % 3 == 0, unavailable: false,
                         playCount: 40 - i, trackNo: i % 10 + 1, discNo: 1)
        }
        let playlistNames = ["Late Night Drive", "Focus Flow", "Sunday Morning", "Running Mix", "Rainy Day Jazz", "Summer 2026"]
        playlists = playlistNames.enumerated().map { i, name in
            PlaylistSummary(id: "playlist-\(i)", name: name, description: i == 0 ? "Songs for the empty highway" : nil,
                            artworkUrls: ["demo:playlist\(i)"], coverColor: ["#2d4a8a", "#2a6b4f", "#8a6b2d", "#8a2d4a", "#3d2d8a", "#8a4a2d"][i],
                            trackCount: 18 + i * 3, durationMs: (18 + i * 3) * 200_000, readOnly: false, version: 1, updatedAt: "2026-12-1\(i)T10:00:00Z")
        }
        mixes = (1...4).map { i in
            Mix(id: "mix-daily-\(i)", title: "Daily Mix \(i)", subtitle: "\(artistNames[i]), \(artistNames[i + 1]) and more", description: nil,
                kind: "daily", color: ["#c4423b", "#3b8ec4", "#3bc48a", "#c4a03b"][i - 1], artworkUrls: ["demo:mix\(i)"], trackCount: 50, inLibrary: i == 1)
        }
    }

    var home: Home {
        Home(sections: [
            HomeSection(id: "shortcuts", title: "Shortcuts", items: Lenient([.liked(count: 128)] + playlists.prefix(4).map { .playlist($0) } + [.mix(mixes[0]), .album(albums[0]), .playlist(playlists[4])])),
            HomeSection(id: "mixes", title: "Made for you", items: Lenient(mixes.map { .mix($0) })),
            HomeSection(id: "recent", title: "Recently played", items: Lenient(albums.prefix(6).map { .album($0) })),
            HomeSection(id: "top_artists", title: "Your top artists", items: Lenient(artists.prefix(6).map { .artist($0, reason: nil) })),
            HomeSection(id: "your_playlists", title: "Your playlists", items: Lenient(playlists.map { .playlist($0) })),
        ])
    }

    func search(_ q: String) -> SearchResults {
        let songs = tracks.prefix(12).map { t in
            SearchItem.song(SearchSong(videoId: "v-\(t.id)", trackId: nil, title: t.title, artists: t.artists, album: t.album, artworkUrl: t.artworkUrl, durationMs: t.durationMs, explicit: t.explicit))
        }
        let albumHits = albums.prefix(3).map { a in SearchItem.album(SearchAlbum(browseId: "b-\(a.id)", title: a.title, artists: a.artists, artworkUrl: a.artworkUrl, kind: "Album", year: a.year)) }
        return SearchResults(results: Lenient(Array(albumHits) + songs), mixes: [mixes[1]])
    }

    func librarySearch(_ q: String) -> LibrarySearch {
        LibrarySearch(tracks: Array(tracks.prefix(4)), albums: [albums[1]], artists: [artists[0]], playlists: [playlists[0]])
    }

    var library: LibraryTree {
        LibraryTree(nodes: Lenient(playlists.map { .playlist($0) } + [.folder(Folder(id: "folder-0", name: "Moods"))]),
                    pins: [Pin(kind: "liked", id: nil), Pin(kind: "playlist", id: "playlist-0")],
                    mixes: [SavedMix(id: mixes[0].id, mix: mixes[0])], local: nil, clips: nil)
    }

    var likedAlbums: [LikedAlbum] { albums.prefix(5).map { LikedAlbum(album: $0, likedAt: "2026-12-0\($0.id.last!)T10:00:00Z") } }
    var likedArtists: [LikedArtist] { artists.prefix(4).map { LikedArtist(artist: $0, likedAt: "2026-11-2\($0.id.last!)T10:00:00Z") } }
    var likedIds: LikedIds { LikedIds(tracks: tracks.filter { $0.liked == true }.map(\.id), albums: likedAlbums.map(\.album.id), artists: likedArtists.map(\.artist.id)) }
    var likedTracks: [LikedTrack] { tracks.filter { $0.liked == true }.map { LikedTrack(likedAt: "2026-12-01T10:00:00Z", track: $0) } }

    /// Answers for routes the app reads with the generic `send`, as JSON in the server's shape.
    func json(_ method: String, _ path: String) -> Data? {
        let route = path.split(separator: "?").first.map(String.init) ?? path
        let parts = route.split(separator: "/")
        if method == "GET", parts.count == 3, parts[1] == "albums" {
            let e = JSONEncoder()
            e.keyEncodingStrategy = .convertToSnakeCase
            return try? e.encode(album(String(parts[2])))
        }
        let value: Any?
        switch (method, route) {
        case ("GET", "/api/library/memberships"):
            var tracksIn: [String: [[String: String]]] = [:]
            for p in playlists.prefix(3) {
                for item in playlist(p.id).items {
                    guard let t = item.track else { continue }
                    tracksIn[t.id, default: []].append(["playlist_id": p.id, "item_id": item.id])
                }
            }
            value = ["tracks": tracksIn]
        case ("GET", "/api/greeting"):
            value = ["text": "Big week for \(artists[1].name)", "until": Format.iso.string(from: Date().addingTimeInterval(3600))]
        case ("GET", "/api/settings/save"): value = ["target": "playlist", "playlist_id": "playlist-0"]
        case ("GET", "/api/taste/exclusions/ids"): value = ["songs": ["track-5"], "albums": [String](), "artists": [String](), "playlists": [String]()]
        case ("GET", "/api/settings/share"): value = ["services": ["youtube_music", "youtube", "spotify", "songlink"]]
        case ("GET", _) where route.hasPrefix("/api/share/"):
            value = ["links": [["service": "songlink", "url": "https://song.link/demo"], ["service": "youtube_music", "url": "https://music.youtube.com/demo"]]]
        case (let m, _) where m != "GET": value = [String: String]()
        default: value = demoExtra(method, route)
        }
        guard let value else { return nil }
        return try? JSONSerialization.data(withJSONObject: value)
    }

    func playlist(_ id: String) -> Playlist {
        let p = playlists.first { $0.id == id } ?? playlists[0]
        var rng = SeededRandom(seed: id.hashValueStable)
        let items = tracks.shuffled(using: &rng).prefix(16).enumerated().map { i, t in
            PlaylistItem(id: "\(id)-item-\(i)", addedAt: nil, track: t)
        }
        return Playlist(id: p.id, name: p.name, description: p.description, artworkUrls: p.artworkUrls, coverColor: p.coverColor,
                        trackCount: items.count, durationMs: items.reduce(0) { $0 + ($1.track?.durationMs ?? 0) }, readOnly: false, version: 1, items: Array(items))
    }

    func album(_ id: String) -> Album {
        let a = albums.first { $0.id == id } ?? albums[0]
        let songs = tracks.enumerated().filter { $0.element.album?.id == a.id || $0.offset % 8 == Int(String(a.id.last!)) ?? 0 }.prefix(10)
        return Album(id: a.id, title: a.title, artists: a.artists, artworkUrl: a.artworkUrl, artworkColor: "#3b3f8a", kind: a.kind, year: a.year, liked: a.liked,
                     releaseDate: "March 14, \(a.year ?? 2020)", durationMs: songs.reduce(0) { $0 + ($1.element.durationMs ?? 0) },
                     label: "℗ \(a.year ?? 2020) Lantern Records", description: nil,
                     tracks: songs.enumerated().map { i, t in var t = t.element; t.trackNo = i + 1; return AlbumTrack(disc: 1, position: i + 1, track: t) },
                     editions: [
                         Release(id: a.id, title: a.title, year: a.year, artworkUrl: a.artworkUrl, selected: true, default: true, chosen: false, kind: a.kind, songCount: songs.count),
                         Release(id: "\(a.id)-custom", title: "\(a.title) (Original Motion Picture Score and Songs from the Film) [Custom]", year: a.year,
                                 artworkUrl: a.artworkUrl, selected: false, default: false, chosen: false, kind: a.kind, songCount: songs.count + 1),
                     ])
    }

    func artist(_ id: String) -> Artist {
        let a = artists.first { $0.id == id } ?? artists[0]
        return Artist(id: a.id, name: a.name, artworkUrl: a.artworkUrl, bannerUrl: a.bannerUrl, kind: a.kind ?? "artist", liked: a.liked,
                      description: "\(a.name) make warm, hazy songs about night drives and small towns. This biography is placeholder text for the demo.",
                      genres: ["indie pop", "dream pop"], playCount: 312, msPlayed: 47_400_000,
                      firstPlayedAt: "2025-03-02T10:00:00Z", lastPlayedAt: "2026-12-12T21:00:00Z",
                      topTracks: Array(tracks.prefix(10)),
                      albums: Array(albums.filter { $0.kind == "album" }.prefix(5)), singles: Array(albums.filter { $0.kind == "single" }),
                      playlists: [
                        YouTubePlaylist(playlistId: "yt-\(a.id)-0", title: "\(a.name) essentials", artworkUrl: "demo:ytplaylist0", author: nil, itemCount: 24, kind: "playlist"),
                        YouTubePlaylist(playlistId: "yt-\(a.id)-1", title: "Long drives", artworkUrl: "demo:ytplaylist1", author: nil, itemCount: 18, kind: "playlist")
                      ])
    }

    func mixDetails(_ id: String) -> MixDetails {
        var rng = SeededRandom(seed: id.hashValueStable)
        return MixDetails(mix: mixes.first { $0.id == id } ?? mixes[0], tracks: Array(tracks.shuffled(using: &rng).prefix(20)))
    }

    var charts: SongCharts {
        SongCharts(country: "US", charts: [
            SongChart(id: "top", title: "Top 100 Songs", kind: "top", tracks: Array(tracks.prefix(20))),
            SongChart(id: "trending", title: "Trending", kind: "trending", tracks: Array(tracks.reversed().prefix(20))),
        ])
    }

    var devices: [Device] {
        [
            Device(id: "device-phone", name: "iPhone", kind: "phone", platform: "iphone", downloadCodec: "opus_mp4", online: true, canPlay: true, playing: false),
            Device(id: "device-mac", name: "Studio Mac", kind: "desktop", platform: "desktop", online: true, canPlay: true, playing: true, playingSince: "2026-12-13T21:00:00Z"),
            Device(id: "device-kitchen", name: "Kitchen speaker", kind: "other", online: true, canPlay: true, playing: false),
            Device(id: "device-ipad", name: "iPad", kind: "tablet", online: false, canPlay: false, playing: false),
        ]
    }

    /// What the Mac in the devices demo is playing.
    var macState: RemoteState {
        let t = tracks[5]
        return RemoteState(version: 3, trackId: t.id,
                           track: RemoteTrack(id: t.id, title: t.title, artists: t.artists.map { RemoteArtist(id: $0.id ?? "", name: $0.name) },
                                              album: t.album.map { RemoteAlbum(id: $0.id ?? "", title: $0.title) }, artworkUrl: t.artworkUrl, durationMs: t.durationMs),
                           positionMs: 61_000, paused: false, volume: 0.7, muted: false, shuffle: true, repeat: "off",
                           queue: tracks[6...12].map { QueueRef(uid: "mac-\($0.id)", trackId: $0.id) }, queueTotal: 7, currentUid: "mac-now",
                           context: RemoteContext(type: "playlist", id: playlists[1].id, name: playlists[1].name))
    }

    var history: [HistoryItem] {
        let now = Date()
        return tracks.prefix(16).enumerated().map { i, t in
            HistoryItem(playId: "play-\(i)", startedAt: Format.iso.string(from: now.addingTimeInterval(Double(-i) * 3600 * 5)),
                        msPlayed: (t.durationMs ?? 180_000) - (i % 3) * 40_000, origin: i % 5 == 4 ? "spotify_import" : "native",
                        device: i % 2 == 0 ? "iPhone" : "Studio Mac", track: t)
        }
    }

    var deleted: [DeletedItem] {
        [
            DeletedItem(kind: "playlist", id: "deleted-0", title: "Old Road Trip", subtitle: "24 songs", artworkUrls: ["demo:playlist3"],
                        deletedAt: Format.iso.string(from: Date().addingTimeInterval(-86_400 * 2)), purgeAt: Format.iso.string(from: Date().addingTimeInterval(86_400 * 28))),
            DeletedItem(kind: "folder", id: "deleted-1", title: "Workout", subtitle: "3 playlists",
                        deletedAt: Format.iso.string(from: Date().addingTimeInterval(-86_400 * 9)), purgeAt: Format.iso.string(from: Date().addingTimeInterval(86_400 * 21))),
            DeletedItem(kind: "track", id: "deleted-2", title: "Demo upload", subtitle: "Velvet Static", artworkUrl: "demo:album0",
                        deletedAt: Format.iso.string(from: Date().addingTimeInterval(-86_400 * 20)), purgeAt: Format.iso.string(from: Date().addingTimeInterval(86_400 * 10)), trackKind: "local"),
        ]
    }

    var stats: StatsView.StatsData {
        let cal = Calendar.current
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let timeline = (0..<28).map { d in
            TimelinePoint(start: f.string(from: cal.date(byAdding: .day, value: d - 27, to: Date())!), plays: 20 + (d * 37) % 40, msPlayed: (40 + (d * 53) % 90) * 60_000)
        }
        var cells: [ClockCell] = []
        for d in 0..<7 {
            for h in 0..<24 {
                let wave = Int(sin(Double(h - 6) / 24 * Double.pi * 2) * 60 + 40)
                let minutes = max(0, wave + (d * 7 + h * 3) % 25)
                cells.append(ClockCell(weekday: d, hour: h, plays: 0, msPlayed: minutes * 60_000))
            }
        }
        let topTracks: [TopItem] = tracks.prefix(10).enumerated().map { i, t in
            TopItem(rank: i + 1, previousRank: i == 2 ? nil : i + (i % 3), plays: Double(60 - i * 4), msPlayed: 0, track: t)
        }
        let topArtists: [TopItem] = artists.prefix(8).enumerated().map { i, a in
            TopItem(rank: i + 1, previousRank: i + 2, plays: Double(200 - i * 17), msPlayed: 0, artist: a)
        }
        let topAlbums: [TopItem] = albums.prefix(8).enumerated().map { i, a in
            TopItem(rank: i + 1, previousRank: i, plays: Double(120 - i * 9), msPlayed: 0, album: a)
        }
        let overview = StatsOverview(plays: 1_284, msPlayed: 3_912 * 60_000, tracks: 642, artists: 211, albums: 305, activeDays: 27, days: 28,
                                     newArtists: 34, newTracks: 188, skipRate: 0.18, completionRate: 0.71,
                                     previous: StatsPrevious(plays: 1_120, msPlayed: 3_400 * 60_000, tracks: 590, artists: 190))
        return StatsView.StatsData(
            overview: overview,
            top: ["tracks": topTracks, "artists": topArtists, "albums": topAlbums],
            timeline: Timeline(bucket: "day", items: timeline),
            clock: ListeningClock(cells: cells),
            streaks: Streaks(current: Streak(days: 12, from: f.string(from: cal.date(byAdding: .day, value: -11, to: Date())!), to: f.string(from: Date())),
                             longest: Streak(days: 41, from: "2026-03-02", to: "2026-04-11")),
            devices: DeviceStats(items: [DeviceStat(name: "iPhone", kind: "phone", plays: 800, msPlayed: 2_400 * 60_000),
                                         DeviceStat(name: "Studio Mac", kind: "desktop", plays: 400, msPlayed: 1_300 * 60_000),
                                         DeviceStat(name: "Kitchen speaker", kind: "other", plays: 84, msPlayed: 212 * 60_000)]))
    }

    var records: StatsRecords {
        StatsRecords(sessions: 1_204, medianSessionMs: 38 * 60_000,
                     longestSession: .init(from: "2026-08-26T14:10:00", to: "2026-08-26T21:52:00", msPlayed: 462 * 60_000, plays: 131, tracks: 118),
                     biggestDay: .init(day: "2026-08-26", msPlayed: 582 * 60_000, plays: 164, tracks: 140),
                     biggestMonth: .init(start: "2026-07-01", msPlayed: 6_840 * 60_000, plays: 2_012),
                     mostDifferentSongs: .init(day: "2026-08-26", msPlayed: 582 * 60_000, plays: 164, tracks: 140),
                     mostNewSongs: .init(day: "2026-03-14", tracks: 52),
                     songInADay: .init(day: "2026-05-02", plays: 19, track: tracks[0]),
                     artistInADay: .init(day: "2026-05-02", plays: 61, artist: artists[0]),
                     longestBreak: .init(from: "2026-02-03", to: "2026-02-08", days: 6))
    }

    var taste: StatsTaste {
        let names = ["dream pop", "indie rock", "electronic", "ambient", "folk"]
        let starts = (1...12).map { String(format: "2026-%02d-01", $0) }
        return StatsTaste(buckets: starts.map { .init(start: $0, plays: 100) },
                          series: names.enumerated().map { i, n in
                              .init(name: n, plays: (0..<12).map { m in 16 + 10 * sin(Double(m) / 3 + Double(i) * 1.3) })
                          }, coverage: 0.93)
    }

    var countries: StatsCountries {
        let codes = ["US", "GB", "SE", "FR", "CA", "JP", "AU", "DE", "SG"]
        return StatsCountries(items: codes.enumerated().map { i, c in
            .init(country: c, artists: 9 - i, plays: 900 / (i + 1), top: [.init(artist: artists[i % artists.count], plays: 200 / (i + 1))])
        }, coverage: 0.88)
    }

    var lyrics: Lyrics {
        let lines = ["City lights are fading slow", "Down the road we used to know", "Every signal, every sign", "Pulling me back to the line",
                     "", "Neon tide, neon tide", "Hold me till the morning light", "Neon tide, neon tide", "We were golden for a night"]
        return Lyrics(instrumental: false, plain: lines.joined(separator: "\n"),
                      synced: lines.enumerated().map { LyricLine(ms: 2_000 + $0.offset * 4_000, text: $0.element) })
    }
}

/// Repeatable shuffles so screenshots look the same every run.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: Int) { state = UInt64(truncatingIfNeeded: seed) | 1 }
    mutating func next() -> UInt64 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return state
    }
}

/// Opens the screen a UI test asks for with `--demo-screen`.
enum DemoScreens {
    static func apply(_ model: AppModel) async {
        guard model.isDemo, let screen = model.demoScreen, let demo = model.api?.demo else { return }
        try? await Task.sleep(for: .milliseconds(300))
        let playlist = demo.playlist("playlist-0")
        func startPlaying() {
            model.player.play(playlist.tracks, at: 0, context: PlayContext(type: "playlist", id: playlist.id), title: playlist.name)
            model.player.seek(to: 47)
        }
        switch screen {
        case "playing": startPlaying()
        case "nowplaying": startPlaying(); model.showNowPlaying = true
        case "library": model.tab = .library
        case "search": model.tab = .search
        case "playlist": startPlaying(); model.homePath.append(Route.playlist(playlist.id))
        case "album": model.homePath.append(Route.album("album-0"))
        case "artist": model.homePath.append(Route.artist("artist-0"))
        case "liked": model.homePath.append(Route.liked)
        case "mix": model.homePath.append(Route.mix("mix-daily-1"))
        case "settings": model.homePath.append(Route.settings)
        case "menu": startPlaying(); model.sheet = .addTo(playlist.tracks[2])
        case "aboutsong": model.sheet = .about(AboutTarget(kind: "song", id: playlist.tracks[0].id, title: playlist.tracks[0].title, subtitle: playlist.tracks[0].artistLine, artwork: playlist.tracks[0].artworkUrl))
        case "aboutalbum": model.sheet = .about(AboutTarget(kind: "album", id: "album-0", title: demo.albums[0].title, subtitle: demo.albums[0].artistLine, artwork: demo.albums[0].artworkUrl))
        case "notifications", "remindercard", "reminderstack":
            let songs = playlist.tracks
            let soon = Date().addingTimeInterval(20 * 3600)
            var list = [Reminder(target: ReminderTarget(songs[0]), at: Date().addingTimeInterval(-7200), due: true),
                        Reminder(target: ReminderTarget(songs[1]), note: "for the road trip", at: soon),
                        Reminder(target: ReminderTarget(songs[2]), at: nil)]
            if screen == "reminderstack" { list += songs[3...6].map { Reminder(target: ReminderTarget($0), at: Date(), due: true) } }
            model.reminders.loadDemo(list)
            if screen == "notifications" { model.reminders.hideCard(); model.homePath.append(Route.notifications) }
        case "remindsheet": model.sheet = .remind(ReminderTarget(playlist.tracks[0]), change: nil)
        case "remindertimes": model.homePath.append(Route.settingsPage("reminders"))
        case "albumsong": model.homePath.append(Route.song(album: "album-0", release: nil, track: demo.album("album-0").songs.last?.id ?? ""))
        case "charts": model.homePath.append(Route.charts)
        case "madeforyou": model.homePath.append(Route.madeForYou)
        case "discography": model.homePath.append(Route.discography("artist-0"))
        case "general": model.homePath.append(Route.settingsPage("general"))
        case "librarysettings": model.homePath.append(Route.settingsPage("library"))
        case "details": model.homePath.append(Route.settingsPage("details"))
        case "sound":
            model.player.crossfadeMs = 6000
            model.player.eqEnabled = true
            model.player.eqGains = [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]
            model.homePath.append(Route.settingsPage("playback"))
        case "create": model.showCreate = true
        case "profile": startPlaying(); model.showProfile = true
        case "searching": model.tab = .search; model.searchQuery = "neon"
        case "clips": model.homePath.append(Route.clips)
        case "history": model.homePath.append(Route.history)
        case "stats": model.homePath.append(Route.stats)
        case "deleted": model.homePath.append(Route.deleted)
        case "downloads": model.downloads.loadDemo(demo); model.homePath.append(Route.downloads)
        case "devices":
            startPlaying()
            model.devices.loadDemo(demo, controlling: false)
            model.showDevices = true
        case "remote":
            model.devices.loadDemo(demo, controlling: true)
            model.showNowPlaying = true
        case "remotebar":
            model.devices.loadDemo(demo, controlling: true)
            model.tab = .library
        case "asleepbar":
            model.devices.loadDemo(demo, controlling: false, asleep: true)
            model.tab = .library
        case "asleepdevices":
            model.devices.loadDemo(demo, controlling: false, asleep: true)
            model.showDevices = true
        case "offline":
            model.downloads.loadDemo(demo)
            Connectivity.shared.simulateOffline()
            model.tab = .library
        case "offlineplaylist":
            model.downloads.loadDemo(demo)
            Connectivity.shared.simulateOffline()
            model.homePath.append(Route.playlist(playlist.id))
        case "manage": model.homePath.append(Route.settings)
        case "spotify": model.homePath.append(Route.manage("spotify"))
        case "uploads": model.homePath.append(Route.manage("uploads"))
        case "matching": model.homePath.append(Route.manage("matching"))
        case "autochanges": model.homePath.append(Route.manage("autochanges"))
        case "duplicates": model.homePath.append(Route.manage("duplicates"))
        case "system": model.homePath.append(Route.manage("system"))
        case "serversettings": model.homePath.append(Route.manage("serversettings"))
        case "syncnotes":
            model.edits.notes = [
                SyncNote(title: "Replaced: Renamed a playlist to “Night Drive”", detail: "Studio Mac had set the name to “Late Night Drive”.",
                         fix: Edits.renamePlaylist("playlist-0", name: "Late Night Drive", description: nil), fixLabel: "Use theirs instead"),
                SyncNote(title: "Not changed: Unliked “Static Bloom”", detail: "Studio Mac changed the like to yes later.",
                         fix: Edits.like("track", "track-3", false, label: "Unliked “Static Bloom”"), fixLabel: "Use mine instead"),
            ]
            model.showSyncNotes = true
        default: break
        }
    }
}

/// Made-up data for the owner tools in demo mode.
enum DemoManage {
    static let demo = DemoData()

    static var accounts: [SpotifyAccount] {
        [SpotifyAccount(id: "acct-1", label: "Main", displayName: "demo listener", connected: true, bridgeEnabled: true, bridgeLastOkAt: Format.iso.string(from: Date().addingTimeInterval(-300)),
                        syncEnabled: true, syncLastOkAt: Format.iso.string(from: Date().addingTimeInterval(-3600)), plays: 48_210),
         SpotifyAccount(id: "acct-2", label: "Old account", connected: false, bridgeEnabled: false, syncEnabled: false, plays: 9_120)]
    }

    static var batches: [ImportBatch] {
        [ImportBatch(id: "batch-1", source: "upload", status: "staged", account: ImportAccountRef(id: "acct-2", label: "Old account"),
                     fileNames: ["my_spotify_data.zip"], createdAt: Format.iso.string(from: Date().addingTimeInterval(-600)),
                     preview: ImportPreview(plays: ImportPlays(total: 9_120, new: 412, alreadyImported: 8_708, msPlayed: 0, uniqueTracks: 2_300, newTracks: 96),
                                            library: ImportLibrary(tracks: 310, albums: 42, artists: 18, new: 12), playlists: ImportPlaylists(total: 14, new: 2, items: 600))),
         ImportBatch(id: "batch-0", source: "upload", status: "committed", account: ImportAccountRef(id: "acct-1", label: "Main"),
                     fileNames: ["export.zip"], createdAt: Format.iso.string(from: Date().addingTimeInterval(-86_400 * 12)),
                     preview: ImportPreview(plays: ImportPlays(total: 40_000, new: 40_000, alreadyImported: 0, msPlayed: 0, uniqueTracks: 8_000, newTracks: 8_000)))]
    }

    static var uploads: [Upload] {
        demo.tracks.prefix(4).enumerated().map { i, t in
            Upload(id: "up-\(i)", fileName: "\(t.title).flac", status: i == 3 ? "failed" : "ready", attached: i == 1, sizeBytes: 24_000_000 + i * 3_000_000,
                   createdAt: Format.iso.string(from: Date().addingTimeInterval(Double(-i) * 7200)), errorMessage: i == 3 ? "The file isn't audio the server can read." : nil,
                   track: i == 3 ? nil : t)
        }
    }

    static var summary: MatchingSummary {
        MatchingSummary(pending: 120, review: 34, unmatched: 211, matched: 7_902, manual: 58, ignored: 12, ratePerHour: 900, etaSeconds: 480, artistConflicts: 0)
    }

    static var matches: MatchPage {
        let items = demo.tracks.prefix(6).enumerated().map { i, t in
            MatchItem(uri: "spotify:track:demo\(i)", title: t.title, artist: t.artistLine, album: t.album?.title, durationMs: t.durationMs, plays: 40 - i * 5,
                      status: "review", score: 0.8 - Double(i) * 0.04, track: t,
                      candidates: [MatchCandidate(videoId: "v\(i)", title: t.title + " (Official Audio)", artists: [t.artistLine], album: t.album?.title,
                                                  artworkUrl: t.artworkUrl, durationMs: t.durationMs, score: 0.8, reasons: ["title", "artist"], variant: nil)])
        }
        return MatchPage(items: Array(items), nextCursor: nil, total: 34)
    }

    static var autoChanges: AutoChangePage {
        let summaries = ["Combined two copies of “Neon Tide” by Velvet Static", "Put “Glass Harbor” back as an album, not a single",
                         "Switched “Static Bloom” to the official audio", "Renamed “Echo Valley (Remastered)” back to “Echo Valley”"]
        let cats = ["songs_merged", "albums_merged", "sources", "titles"]
        return AutoChangePage(items: summaries.enumerated().map { i, s in
            AutoChange(id: "ac-\(i)", kind: "merged_pair", category: cats[i], summary: s, createdAt: Format.iso.string(from: Date().addingTimeInterval(Double(-i) * 40_000)),
                       canUndo: i != 2, undoneAt: i == 3 ? Format.iso.string(from: Date()) : nil)
        }, counts: ["songsMerged": 12, "albumsMerged": 3, "sources": 40, "albums": 7, "titles": 2, "yours": 5], nextCursor: nil)
    }

    static var duplicates: DuplicatePage {
        let t = demo.tracks
        return DuplicatePage(items: [DuplicatePair(id: "dup-1", kind: "same_song", a: t[0], b: t[9], aPlays: 30, bPlays: 4, suggestedKeep: t[0].id)],
                             nextCursor: nil, total: 1)
    }

    static var system: SystemView.Data {
        SystemView.Data(
            status: SystemStatus(version: "0.36.1", worker: WorkerStatus(ok: true),
                                 cache: CacheStatus(usedBytes: 38_000_000_000, capBytes: 60_000_000_000, fileCount: 9_812, freeDiskBytes: 410_000_000_000,
                                                    pinnedBytes: 2_000_000_000, jobs: JobCounts(queued: 3, running: 1, failed: 2), warnings: []),
                                 warnings: []),
            jobs: Jobs(kinds: [JobKind(kind: "spotify_match", queued: 120, running: 1, failed: 0, done24H: 900),
                               JobKind(kind: "audio_fetch", queued: 2, running: 1, failed: 2, done24H: 140)],
                       failures: [JobFailure(id: "job-1", kind: "audio_fetch", attempts: 5, error: "source_unavailable", payloadSummary: "track Neon Tide", updatedAt: Format.iso.string(from: Date()))]),
            errors: [LogLine(at: Format.iso.string(from: Date().addingTimeInterval(-900)), level: "warn", message: "slow statement: execution time exceeded alert threshold", target: "sqlx")],
            backups: Backups(status: "ok", lastSuccessAt: Format.iso.string(from: Date().addingTimeInterval(-20_000))))
    }
}

extension DemoData {
    /// More demo routes for the editors, About and Settings screens (server-shaped JSON).
    func demoExtra(_ method: String, _ route: String) -> Any? {
        let parts = route.split(separator: "/").map(String.init)
        func track(_ id: String) -> [String: Any] {
            let t = tracks.first { $0.id == id } ?? tracks[0]
            return ["id": t.id, "title": t.title, "artists": t.artists.map { ["id": $0.id ?? "", "name": $0.name] },
                    "artwork_url": t.artworkUrl ?? "", "duration_ms": t.durationMs ?? 200000, "explicit": t.isExplicit]
        }
        switch route {
        case "/api/mixes":
            return ["sections": [["id": "daily", "title": "Your daily mixes", "mixes": mixes.map { ["id": $0.id, "title": $0.title, "subtitle": $0.subtitle, "artwork_urls": $0.artworkUrls, "color": $0.color ?? ""] }],
                                 ["id": "discover", "title": "Discover", "mixes": mixes.prefix(2).map { ["id": $0.id + "-d", "title": "Discover " + $0.title, "subtitle": $0.subtitle, "artwork_urls": $0.artworkUrls] }]]]
        case "/api/new-releases":
            let day = { (ago: Double) in String(Format.iso.string(from: Date().addingTimeInterval(-ago * 86_400)).prefix(10)) }
            return ["items": albums.prefix(5).enumerated().map { i, a in
                ["album": ["id": a.id, "title": a.title, "artists": a.artists.map { ["id": $0.id ?? "", "name": $0.name] },
                           "artwork_url": a.artworkUrl ?? "", "kind": a.kind ?? "album", "year": 2026] as [String: Any],
                 "date": day(Double(i * i) + 1), "new": i < 2, "read": i >= 2] as [String: Any]
            }, "unseen": 2, "until": "2026-12-30T18:00:00Z"]
        case "/api/recent": return ["tracks": tracks.prefix(8).map { track($0.id) }]
        case "/api/settings/autoplay": return ["uploads": false]
        case "/api/settings/display": return ["views": "short"]
        case "/api/taste/exclusions": return [["id": "track-5", "kind": "song", "name": tracks[5].title, "subtitle": tracks[5].artistLine, "excluded_at": "2026-12-01T10:00:00Z"]]
        case "/api/settings/main-album": return ["order": ["album", "ep", "single", "compilation", "other", "own"], "date": "oldest", "default_release": "newest", "refreshing": false]
        case "/api/settings/artist-images": return ["enabled": true, "fanart_configured": false]
        case "/api/settings/artist-photo-order": return ["picture": ["ytm_picture", "youtube_avatar", "fanart", "theaudiodb", "deezer", "spotify", "album"],
                                                         "banner": ["ytm_banner", "youtube_banner", "fanart", "theaudiodb"],
                                                         "about": ["ytm_picture", "youtube_avatar", "fanart", "theaudiodb", "deezer", "spotify", "ytm_banner", "youtube_banner", "fanart_banner", "theaudiodb_banner"]]
        case "/api/settings/description-order": return ["artist": ["youtube_music", "wikipedia", "theaudiodb", "youtube"], "album": ["youtube_music", "wikipedia", "theaudiodb"], "song": ["youtube_music", "wikipedia", "theaudiodb"]]
        case "/api/settings/descriptions": return ["english_only": true]
        case "/api/settings/discovery": return ["lastfm_key_set": false]
        case "/api/auth/passkeys": return ["passkeys": [["id": "pk-1", "name": "Studio Mac", "created_at": "2026-11-01T10:00:00Z", "last_used_at": "2026-12-12T10:00:00Z"]]]
        default: break
        }
        if parts.count >= 3, parts[1] == "tracks" {
            let id = parts[2]
            switch parts.count > 3 ? parts[3] : "" {
            case "": return track(id).merging(["metadata_edited": true]) { a, _ in a }
            case "about": return ["listening": ["play_count": 42, "ms_played": 8_400_000, "first_played_at": "2025-03-02T10:00:00Z", "last_played_at": "2026-12-12T21:00:00Z"],
                                  "genres": ["indie pop", "dream pop"], "tags": ["night"], "covers": [["url": "demo:album0"], ["url": "demo:album3"]],
                                  "releases": [["id": "album-0", "title": albums[0].title, "kind": "album", "year": 2018, "cover_url": "demo:album0"]],
                                  "description": ["text": "A slow-building song about driving home after a long night, recorded in one take.", "language": "en", "sources": [["source": "wikipedia", "language": "en"]]]]
            case "credits": return ["people": [["name": tracks[0].artists[0].name, "artist_id": "artist-0", "roles": ["Main artist"]], ["name": "Rowan Pike", "roles": ["Writer", "Producer"]]], "pending": false]
            default: return nil
            }
        }
        if parts.count >= 3, parts[1] == "albums" {
            let id = parts[2]
            switch parts.count > 3 ? parts[3] : "" {
            case "about": return ["listening": ["song_plays": 310, "ms_played": 62_000_000, "songs_played": 9, "song_count": 10, "first_played_at": "2024-01-02T10:00:00Z", "last_played_at": "2026-12-10T10:00:00Z"],
                                  "genres": ["indie pop"], "tags": [], "covers": [["url": "demo:album0"]],
                                  "releases": [["id": id, "title": albums[0].title, "year": 2018, "cover_url": "demo:album0"], ["id": id + "-r", "title": albums[0].title + " (Deluxe)", "year": 2020, "cover_url": "demo:album3"]],
                                  "facts": ["release_date": "2018-03-14", "label": "Lantern Records", "song_count": 10, "duration_ms": 2_520_000, "copyrights": [["kind": "P", "text": "2018 Lantern Records"]]]]
            default: return nil
            }
        }
        return nil
    }
}
