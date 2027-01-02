import XCTest
@testable import Resonance

@MainActor final class CoreTests: XCTestCase {
    private let decoder: JSONDecoder = { let d = JSONDecoder(); d.keyDecodingStrategy = .convertFromSnakeCase; return d }()

    func testUUIDv7IsTimeOrderedAndVersioned() {
        let a = UUIDv7.make(date: Date(timeIntervalSince1970: 1_000))
        let b = UUIDv7.make(date: Date(timeIntervalSince1970: 2_000))
        XCTAssertLessThan(a, b)
        XCTAssertEqual(a.count, 36)
        XCTAssertEqual(Array(a)[14], "7")
        XCTAssertNotNil(UUID(uuidString: a))
    }

    func testLinkWithoutAMatchIsKnownByName() throws {
        let url = try XCTUnwrap(URL(string: "https://demo.invalid"))
        let answer = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil))
        func error(_ details: String) -> APIError {
            API.error(answer, Data(#"{"error":{"code":"link_not_found","message":"No"\#(details)}}"#.utf8))
        }
        let song = try XCTUnwrap(error(#","details":{"kind":"track","title":"Low Tide","artists":["Mira Solen","Okan"],"service":"Spotify","url":"https://open.spotify.com/track/a"}"#).unmatched)
        XCTAssertEqual(song.terms, "Low Tide Mira Solen")
        XCTAssertEqual(song.line, "No exact match for “Low Tide” by Mira Solen, Okan on YouTube Music. Here’s what a search finds.")
        XCTAssertNil(error("").unmatched)
        let other = error(#","details":{"something":1}"#)
        XCTAssertNil(other.unmatched)
        XCTAssertEqual(other.code, "link_not_found", "Details of another shape don't hide the error")
    }

    func testSearchItemsDecodeByTheirOwnFields() throws {
        let json = """
        {"results":[
          {"video_id":"v1","track_id":null,"title":"Song","artists":[{"name":"A"}],"artwork_album_id":null,"artwork_mode":"auto","cached":false,"explicit":false},
          {"browse_id":"MPRE1","title":"Album","artists":[{"name":"A"}],"year":2020},
          {"browse_id":"UC1","name":"Artist","artist_kind":"artist"},
          {"playlist_id":"PL1","title":"List","kind":"community"},
          {"something_new":true}
        ],"mixes":[]}
        """
        let r = try decoder.decode(SearchResults.self, from: Data(json.utf8))
        XCTAssertEqual(r.results.items.count, 4, "Unknown kinds are dropped, the rest kept")
        guard case .song(let s) = r.results.items[0] else { return XCTFail("song") }
        XCTAssertEqual(s.videoId, "v1")
        guard case .album = r.results.items[1], case .artist = r.results.items[2], case .playlist = r.results.items[3] else { return XCTFail("kinds") }
    }

    func testArtistsWhoShareANameAreToldApart() throws {
        let json = """
        [{"browse_id":"UC1","id":"a","name":"Twins","artist_kind":"artist","known_for":["Amber","Apple"],
          "namesakes":[{"id":"b","name":"Twins","kind":"artist","known_for":["Bark"]}]},
         {"browse_id":"UC2","name":"Twins of Somewhere","artist_kind":"artist"},
         {"browse_id":"UC3","name":"Uploads","artist_kind":"channel","known_for":[]}]
        """
        let found = SearchArtist.withNamesakes(try decoder.decode([SearchArtist].self, from: Data(json.utf8)))
        XCTAssertEqual(found.map(\.line), ["Artist · Amber, Apple", "Artist · Bark", "Artist", "Channel"])
        XCTAssertEqual(found.map(\.id), ["a", "b", nil, nil], "the second page follows the first and opens by its own ID")
        XCTAssertEqual(Set(found.map(\.browseId)).count, 4, "rows need their own identity")
    }

    func testAlbumSongsShowTheAlbumTheyArePlayedFrom() throws {
        let json = """
        {"id":"al","title":"Discovery","artists":[],"artwork_url":"/album","artwork_color":"#111111","year":2001,"tracks":[
          {"disc":1,"position":1,"track":{"id":"t1","title":"One","artists":[],"album":{"id":"main","title":"Hits"},"artwork_url":"/main","artwork_mode":"auto"}},
          {"disc":1,"position":2,"track":{"id":"t2","title":"Two","artists":[],"artwork_url":"/picked","artwork_mode":"custom"}},
          {"disc":1,"position":3,"stub":{"title":"No source","artists":[]}}
        ]}
        """
        var album = try decoder.decode(Album.self, from: Data(json.utf8))
        XCTAssertEqual(album.songs.map(\.artworkUrl), ["/album", "/picked"], "A cover you picked stays")
        XCTAssertEqual(album.songs.map(\.album?.id), ["al", "al"])
        album.artworkUrl = nil
        XCTAssertEqual(album.songs.first?.artworkUrl, "/main", "An album without a cover leaves the song's")
    }

    func testASongPlaysAsTheReleaseItIsStartedFrom() throws {
        let json = """
        {"id":"al","title":"Discovery (copy)","artists":[],"artwork_url":"/copy","year":2001,"edition_id":"al","editions":[
          {"id":"al","title":"Discovery","song_count":1,"selected":true,"default":true,"chosen":false,"year":2001,"kind":"album"},
          {"id":"copy","title":"Discovery (copy)","song_count":2,"selected":false,"default":false,"chosen":false}],
         "tracks":[{"disc":1,"position":1,"track":{"id":"t1","title":"One","artists":[],
           "album":{"id":"al","title":"Discovery"},"artwork_url":"/regular","artwork_mode":"auto"}}]}
        """
        let album = try decoder.decode(Album.self, from: Data(json.utf8))
        XCTAssertEqual(album.read(as: "copy").songs.first?.album?.route, .release(album: "al", "copy"))
        XCTAssertEqual(album.read(as: "al").songs.first?.album?.route, .album("al"), "the default one's link stays plain")
        XCTAssertEqual(album.read(as: nil).songs.first?.album?.releaseId, nil)
        let song = try XCTUnwrap(album.read(as: "copy").songs.first)
        XCTAssertEqual(song.artworkUrl, "/copy")
        XCTAssertEqual(song.onItsOwn.artworkUrl, "/regular", "queued by hand it is its own album's again")
        XCTAssertEqual(song.onItsOwn.album, AlbumRef(id: "al", title: "Discovery"))
        XCTAssertTrue(try XCTUnwrap(album.editions?.first).detail.hasSuffix("1 song · Default"))
    }

    func testASongsReleaseAndTheListsAreOptional() throws {
        let song = try decoder.decode(Track.self, from: Data(#"{"id":"t","title":"T","artists":[],"album":{"id":"al","release_id":"copy","title":"A"}}"#.utf8))
        XCTAssertEqual(song.album?.route, .release(album: "al", "copy"))
        let old = try decoder.decode(Track.self, from: Data(#"{"id":"t","title":"T","artists":[],"album":{"id":"al","title":"A"}}"#.utf8))
        XCTAssertEqual(old.album?.route, .album("al"))
        // Servers before 1.2.0 refuse a list with a field they don't know.
        let plain = try JSONEncoder().encode(PlayContext(type: "album", id: "al"))
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains("release"))
        let context = try decoder.decode(RemoteContext.self, from: Data(#"{"type":"album","id":"al","release_id":"copy","name":"A"}"#.utf8)).list
        XCTAssertEqual(context, PlayContext(type: "album", id: "al", releaseId: "copy"))
        XCTAssertTrue(context.sameList(as: PlayContext(type: "album", id: "al")), "one album, whichever release plays")
        XCTAssertNotEqual(context, PlayContext(type: "album", id: "al"))
    }

    func testHomeSkipsItemsItDoesNotKnow() throws {
        let json = """
        {"generated_at":"x","sections":[{"id":"recent","title":"Recent","subtitle":null,"items":[
          {"type":"liked","count":3},{"type":"podcast","podcast":{}},
          {"type":"mix","mix":{"id":"m","title":"Daily Mix 1","subtitle":"s","description":"d","artwork_urls":[],"color":null,"in_library":false,"kind":"daily","next_update_at":null,"season":null,"track_count":5,"updated_at":null}}
        ]}]}
        """
        let home = try decoder.decode(Home.self, from: Data(json.utf8))
        XCTAssertEqual(home.sections[0].items.items.map(\.id), ["liked", "mix:m"])
    }

    func testLibraryNodesDecodeFoldersAndPlaylists() throws {
        let json = """
        {"nodes":[{"kind":"folder","id":"f","name":"F","created_at":"x"},{"kind":"playlist","id":"p","name":"P","artwork_urls":[],"created_at":"x","duration_ms":0,"read_only":false,"track_count":2,"updated_at":"x","version":1}],
         "pins":[{"kind":"liked","id":null,"pinned_at":"x"}],"mixes":[],"liked":{},"local":{"track_count":0},"clips":{"track_count":0},"root_order":[]}
        """
        let tree = try decoder.decode(LibraryTree.self, from: Data(json.utf8))
        XCTAssertEqual(tree.nodes.items.map(\.id), ["folder:f", "playlist:p"])
    }

    func testArtistDecodesBannerURL() throws {
        let json = """
        {"id":"a1","name":"A","kind":"artist","artwork_url":null,"banner_url":"/api/artwork/x?s=1600&wide=true",
         "top_tracks":[],"albums":[],"singles":[]}
        """
        let artist = try decoder.decode(Artist.self, from: Data(json.utf8))
        XCTAssertEqual(artist.bannerUrl, "/api/artwork/x?s=1600&wide=true")
    }

    func testArtistDecodesArtworkAndBannerURLsFromServerShape() throws {
        // Key names and shapes copied from GET /api/artists/{id} (artist_response in catalog.rs).
        let json = """
        {
          "id": "01a1e7e1-53e1-7458-9175-8b289749eeb6",
          "name": "Mac Miller",
          "kind": "artist",
          "artwork_url": "/api/artwork/01a1e9ef-5d08-701b-8cf4-3e82c576c4fd",
          "artwork_color": "#4e0611",
          "artwork_color_muted": "#3f121a",
          "artwork_custom": false,
          "artwork_fallback": false,
          "banner_url": "/api/artwork/01a2228d-cd91-7043-bc8a-8dcc09d188d3?s=1600&wide=true",
          "about_url": "/api/artwork/01a2228d-ca9f-7067-9f58-f77c0ed134a9",
          "bio_source": "wikipedia",
          "description": "Malcolm James McCormick was an American rapper.",
          "description_details": {"text": "Malcolm James McCormick was an American rapper.", "language": "en",
            "sources": [{"source": "wikipedia", "title": "Mac Miller", "language": "en"}]},
          "details_edited": false,
          "can_reset_details": false,
          "first_played_at": "2026-11-01T10:00:00Z",
          "last_played_at": "2026-12-15T10:00:00Z",
          "gallery": [{"id": "01a2228d-d12d-7b48-9a43-3b4fab7b6bdb", "url": "/api/artwork/01a2228d-cd91-7043-bc8a-8dcc09d188d3",
            "width": 1920, "height": 1080, "kind": "background", "source": "fanart", "sources": ["fanart"],
            "member_ids": ["01a2228d-d12d-7b48-9a43-3b4fab7b6bdb"]}],
          "about_gallery": ["/api/artwork/01a2228d-ca9f-7067-9f58-f77c0ed134a9"],
          "genres": ["hip hop", "jazz rap"],
          "liked": true,
          "ms_played": 70063156,
          "play_count": 414,
          "photos": {
            "picture": {"url": "/api/artwork/01a1e9ef-5d08-701b-8cf4-3e82c576c4fd", "source": "ytm_picture", "custom": false, "mode": "auto",
              "image_id": "01a2228d-d12c-7fa0-89ad-bc8f273bfce6", "width": 700, "height": 700},
            "banner": {"url": "/api/artwork/01a2228d-cd91-7043-bc8a-8dcc09d188d3?s=1600&wide=true", "source": "fanart", "custom": false, "mode": "auto",
              "image_id": "01a2228d-d12d-7b48-9a43-3b4fab7b6bdb", "width": 1920, "height": 1080},
            "about": {"url": "/api/artwork/01a2228d-ca9f-7067-9f58-f77c0ed134a9", "source": "ytm_picture", "custom": false, "mode": "auto",
              "image_id": "01a2228d-d12c-7fa0-89ad-bc8f273bfce6", "width": 538, "height": 640}
          },
          "playlists": [],
          "refreshing": false,
          "singles": [],
          "stale": false,
          "tags": [],
          "top_tracks": [{"id": "01a1e7e5-0000-7000-8000-000000000001", "title": "The Spins",
            "artists": [{"id": "01a1e7e1-53e1-7458-9175-8b289749eeb6", "name": "Mac Miller", "kind": "artist"}],
            "album": {"id": "01a1e7d2-0000-7000-8000-000000000002", "title": "K.I.D.S.", "year": 2010},
            "artwork_url": "/api/artwork/01a2228d-0000-7000-8000-000000000003", "duration_ms": 192000, "explicit": true,
            "unavailable": false, "play_count": 42}],
          "albums": [{"id": "01a1e7d2-0000-7000-8000-000000000002", "title": "K.I.D.S.", "kind": "album", "year": 2010,
            "artists": [{"id": "01a1e7e1-53e1-7458-9175-8b289749eeb6", "name": "Mac Miller"}],
            "artwork_url": "/api/artwork/01a2228d-0000-7000-8000-000000000003", "track_count": 14, "liked": true}],
          "unmatched_tracks": []
        }
        """
        let artist = try decoder.decode(Artist.self, from: Data(json.utf8))
        XCTAssertEqual(artist.artworkUrl, "/api/artwork/01a1e9ef-5d08-701b-8cf4-3e82c576c4fd")
        XCTAssertEqual(artist.bannerUrl, "/api/artwork/01a2228d-cd91-7043-bc8a-8dcc09d188d3?s=1600&wide=true")
        XCTAssertEqual(artist.aboutUrl, "/api/artwork/01a2228d-ca9f-7067-9f58-f77c0ed134a9")
        XCTAssertEqual(artist.aboutBig, "/api/artwork/01a2228d-ca9f-7067-9f58-f77c0ed134a9?s=1024")
        XCTAssertEqual(artist.topTracks.first?.title, "The Spins")
        XCTAssertEqual(artist.albums.first?.title, "K.I.D.S.")
        XCTAssertEqual(artist.playCount, 414)
        XCTAssertEqual(artist.msPlayed, 70_063_156)
        XCTAssertEqual(artist.firstPlayedAt, "2026-11-01T10:00:00Z")
        XCTAssertEqual(artist.lastPlayedAt, "2026-12-15T10:00:00Z")
        XCTAssertEqual(Format.shortTime(ms: 70_063_156), "19 h")
    }

    func testArtworkURLKeepsWideAndReplacesSize() {
        let api = API(server: URL(string: "https://example.invalid")!, token: nil)
        let previous = ImageLoader.shared.api
        ImageLoader.shared.api = api
        defer { ImageLoader.shared.api = previous }
        let wide = ImageLoader.shared.url("/api/artwork/abc?s=1600&wide=true", pixels: 1170)
        XCTAssertEqual(wide?.path, "/api/artwork/abc")
        XCTAssertEqual(wide?.query, "s=2048&wide=true")
        let added = ImageLoader.shared.url("/api/artwork/abc?wide=true", pixels: 100)
        XCTAssertEqual(added?.query, "wide=true&s=128")
        let plain = ImageLoader.shared.url("/api/artwork/abc", pixels: 64)
        XCTAssertEqual(plain?.query, "s=64")
    }

    @MainActor func testQueueOrderPlayNextAndAddToQueue() {
        let player = Player()
        let tracks = (0..<5).map { Track(id: "t\($0)", title: "T\($0)", artists: []) }
        player.play(tracks, at: 0, context: nil, title: nil, shuffled: false)
        player.addToQueue([Track(id: "q1", title: "Q1", artists: [])])
        player.addToQueue([Track(id: "q2", title: "Q2", artists: [])])
        player.playNext([Track(id: "n1", title: "N1", artists: [])])
        XCTAssertEqual(player.upNext.map(\.track.id), ["n1", "q1", "q2"])
        XCTAssertEqual(player.nextFrom.map(\.track.id), ["t1", "t2", "t3", "t4"])
    }

    @MainActor func testShuffleOffRestoresTheListOrder() {
        let player = Player()
        let tracks = (0..<30).map { Track(id: "t\($0)", title: "T\($0)", artists: []) }
        player.play(tracks, at: 0, context: nil, title: nil, shuffled: false)
        player.toggleShuffle()
        player.toggleShuffle()
        XCTAssertEqual(player.nextFrom.map(\.track.id), (1..<30).map { "t\($0)" })
    }

    @MainActor func testShuffleOffKeepsTheUnplayedSongsAheadOfAQueuedOne() {
        let player = Player()
        let tracks = (0..<20).map { Track(id: "t\($0)", title: "T\($0)", artists: []) }
        player.play(tracks, at: 0, context: nil, title: nil, shuffled: false)
        player.toggleShuffle()
        player.playNext([Track(id: "q", title: "Q", artists: [])])
        player.jump(to: player.entries[player.index + 1].uid)
        XCTAssertEqual(player.current?.id, "q")
        player.toggleShuffle()
        XCTAssertEqual(player.upcoming.map(\.track.id), (1..<20).map { "t\($0)" }, "it was put in right behind the first song")
        // Played, it doesn't come up again.
        player.toggleShuffle()
        player.jump(to: player.entries[player.index + 1].uid)
        player.toggleShuffle()
        XCTAssertFalse(player.upcoming.contains { $0.track.id == "q" })
    }

    @MainActor func testMoreSongsForAStationGoBeforeAutoplay() {
        let player = Player()
        let song = { (id: String) in Track(id: id, title: id, artists: []) }
        player.loadQueue(["s", "x"].map(song), index: 0, context: nil, title: nil, position: 0, play: false, autoplay: [false, true])
        player.extend(["a", "b"].map(song))
        XCTAssertEqual(player.entries.map(\.track.id), ["s", "a", "b", "x"])
    }

    func testClipsAndUnknownShapesDecode() throws {
        let clip = #"{"id":"c","title":"Clip","artists":[],"clip":{"source_track_id":"s","segments":[{"start_ms":0,"end_ms":5}],"fade_in_ms":0,"fade_out_ms":0}}"#
        let json = #"{"id":"p","name":"P","items":[{"id":"i1","track":\#(clip)},{"id":"i2","track":{"id":"t","title":"T","artists":[],"clip":null}}],"read_only":false}"#
        let list = try decoder.decode(Playlist.self, from: Data(json.utf8))
        XCTAssertEqual(list.items.compactMap(\.track).map(\.isClip), [true, false])
        XCTAssertEqual(list.items[0].track?.clip?.sourceTrackId, "s")
        // Saved on the phone and read again.
        let saved = try JSONDecoder().decode(Track.self, from: JSONEncoder().encode(list.items[0].track!))
        XCTAssertTrue(saved.isClip)
    }

    func testAnswersAreMatchedToTheIdsAskedFor() {
        let track = { (id: String) in Track(id: id, title: id, artists: []) }
        // "b" was combined with "z" since: the answer comes under that name, in the same place.
        XCTAssertEqual(API.aligned(["a", "b"], [track("a"), track("z")]).map(\.0), ["a", "b"])
        // One is gone: only the names are left to go by.
        XCTAssertEqual(API.aligned(["a", "b", "c"], [track("a"), track("c")]).map(\.0), ["a", "c"])
    }

    func testTheServerGetsThePartOfALongQueueAroundTheSongPlaying() {
        XCTAssertEqual(QueueStore.window(3000, at: 2999), 0..<3000)
        XCTAssertEqual(QueueStore.window(8000, at: 1000), 800..<5800)
        XCTAssertEqual(QueueStore.window(8000, at: 7999), 3000..<8000)
    }

    func testSortingByFirstListen() {
        let row = { (id: String, first: String?) in SongRowItem(key: id, track: Track(id: id, title: id, artists: [], firstPlayedAt: first)) }
        let rows = [row("a", "2024-05-01T10:00:00Z"), row("b", nil), row("c", "2025-01-02T03:04:05.678Z")]
        XCTAssertEqual(TrackSorting.sorted(rows, by: ListSort(key: "first", dir: "desc")).map(\.key), ["c", "a", "b"])
    }

    @MainActor func testQueueMoveJumpAndContinueFrom() {
        let player = Player()
        let tracks = (0..<6).map { Track(id: "t\($0)", title: "T\($0)", artists: []) }
        player.play(tracks, at: 0, context: nil, title: nil, shuffled: false)
        let uids = player.entries.map(\.uid)
        player.move(uid: uids[4], before: uids[1], queued: true)
        XCTAssertEqual(player.entries.map(\.track.id), ["t0", "t4", "t1", "t2", "t3", "t5"])
        XCTAssertTrue(player.entries[1].queued)
        player.continueFrom((0..<3).map { Track(id: "c\($0)", title: "C\($0)", artists: []) }, at: 1, context: nil, title: nil)
        XCTAssertEqual(player.upcoming.map(\.track.id), ["t4", "c1", "c2"], "Hand-queued songs stay first, then the list from the picked song")
        XCTAssertEqual(player.current?.id, "t0")
        player.clearUpcoming()
        XCTAssertTrue(player.upcoming.isEmpty)
    }

    func testBackToTheStartIsANewPlay() {
        XCTAssertTrue(Player.startsOver(from: 31, to: 0, duration: 200))
        XCTAssertFalse(Player.startsOver(from: 29, to: 0, duration: 200), "not really heard yet")
        XCTAssertFalse(Player.startsOver(from: 120, to: 3, duration: 200), "a small jump back")
        XCTAssertTrue(Player.startsOver(from: 18, to: 1, duration: 20), "the end of a short one")
    }

    @MainActor func testShuffleAfterContinueFromTakesTheWholeList() {
        let songs = { (name: String, n: Int) in (0..<n).map { Track(id: "\(name)\($0)", title: "\(name)\($0)", artists: []) } }
        let player = Player()
        // Started at the old list's third song: its first two were skipped.
        player.play(songs("t", 6), at: 2, context: nil, title: nil, shuffled: false)
        player.continueFrom(songs("c", 10), at: 5, context: nil, title: nil)
        XCTAssertEqual(player.upcoming.map(\.track.id), (5..<10).map { "c\($0)" })
        player.toggleShuffle()
        XCTAssertEqual(player.current?.id, "t2")
        XCTAssertEqual(Set(player.upcoming.map(\.track.id)), Set((0..<10).map { "c\($0)" }), "all of the album, none of the old list")
        player.toggleShuffle()
        XCTAssertEqual(player.upcoming.map(\.track.id), (5..<10).map { "c\($0)" })

        // Shuffle was on already: the picked song first, then all the others.
        player.toggleShuffle()
        player.continueFrom(songs("d", 10), at: 5, context: nil, title: nil)
        XCTAssertEqual(player.upcoming.first?.track.id, "d5")
        XCTAssertEqual(Set(player.upcoming.map(\.track.id)), Set((0..<10).map { "d\($0)" }))
        XCTAssertEqual(player.current?.id, "t2")
    }

    @MainActor func testLoadQueueKeepsUidsAndStaysPaused() {
        let player = Player()
        let tracks = (0..<3).map { Track(id: "t\($0)", title: "T\($0)", artists: [], durationMs: 200_000) }
        player.loadQueue(tracks, uids: ["a", "b", "c"], index: 1, context: PlayContext(type: "playlist", id: "p"), title: "P",
                         position: 42, play: false, queued: [false, false, true], order: [2, 0, 1])
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.currentEntry?.uid, "b")
        XCTAssertEqual(player.position, 42)
        XCTAssertEqual(player.upNext.map(\.uid), ["c"])
    }

    func testRemoteStateEncodesTheServerFieldNames() throws {
        let state = RemoteState(version: 1, trackId: "t", track: nil, positionMs: 5, paused: true, volume: 1, muted: false, shuffle: false,
                                repeat: "off", queue: [QueueRef(uid: "u", trackId: "t2")], queueTotal: 1, currentUid: "c", context: nil)
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: e.encode(state)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["version", "track_id", "position_ms", "paused", "volume", "muted", "shuffle", "repeat", "queue", "queue_total", "current_uid"])
        let item = try XCTUnwrap((json["queue"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(item.keys), ["uid", "track_id"], "queued is left out unless set")
    }

    func testActedEnvelopeDecodes() throws {
        let json = """
        {"acted_at":"2026-12-13T10:00:00Z","applied_fields":["name"],"kept_fields":[],
         "replaced_fields":[{"entity_kind":"playlist","entity_id":"p","field":"name","previous_acted_at":"2026-12-13T09:00:00Z","previous_device_id":"d","previous_value":"Old"}],
         "deleted":false,"revived":false,"entity":{"id":"p","name":"New"}}
        """
        let e = try decoder.decode(ActedEnvelope.self, from: Data(json.utf8))
        XCTAssertEqual(e.replacedFields.first?.previousValue, .string("Old"))
        XCTAssertEqual(e.entity?["id"]?.stringValue, "p")
    }

    func testAnOfflineAddGoesOnWithoutTheSongsAlreadyThere() {
        func add(_ ids: [String]) -> Edit {
            Edit(method: "POST", path: "/api/playlists/p/items", body: ["track_ids": .array(ids.map { .string($0) })], label: "Added")
        }
        func ids(_ edit: Edit?) -> [String]? { edit?.body?["track_ids"]?.arrayValue?.compactMap(\.stringValue) }
        XCTAssertEqual(ids(add(["a", "b", "c"]).leavingOut(["b"])), ["a", "c"])
        XCTAssertEqual(ids(add(["a", "b", "a"]).leavingOut(["a"])), ["a", "b"], "listed twice: once is right")
        XCTAssertNil(add(["a"]).leavingOut(["a"]))
        XCTAssertNil(add(["a", "b"]).leavingOut(["x"]), "nothing to leave out: never send the same again")
    }

    @MainActor func testRevertingAReplacedLikeAndName() {
        let like = ActedEnvelope.Replaced(entityKind: "track", entityId: "t", field: "liked", previousActedAt: nil, previousDeviceId: nil, previousValue: .bool(true))
        let edit = EditLog.revert(like)
        XCTAssertEqual(edit?.method, "PUT")
        XCTAssertEqual(edit?.path, "/api/likes/track/t")
        let name = ActedEnvelope.Replaced(entityKind: "playlist", entityId: "p", field: "name", previousActedAt: nil, previousDeviceId: nil, previousValue: .string("Old"))
        XCTAssertEqual(EditLog.revert(name)?.body?["name"], .string("Old"))
    }

    private func row(_ key: String, _ title: String, durationMs: Int = 1000, cached: Bool? = nil, unavailable: Bool? = nil,
                     color: String? = nil) -> SongRowItem {
        let track = Track(id: "id-\(title)", title: title, artists: [ArtistRef(name: "Artist")],
                          artworkColor: color, durationMs: durationMs, unavailable: unavailable, cached: cached)
        return SongRowItem(key: key, track: track, addedAt: nil)
    }

    func testTrackSortingKeepsTiesInOrderForAscendingAndReversesForDescending() {
        let rows = [row("a", "Same", durationMs: 3), row("b", "Same", durationMs: 1), row("c", "Same", durationMs: 2)]
        let asc = TrackSorting.sorted(rows, by: ListSort(key: "title", dir: "asc"))
        XCTAssertEqual(asc.map(\.key), ["a", "b", "c"], "Ties keep list order ascending")
        let desc = TrackSorting.sorted(rows, by: ListSort(key: "title", dir: "desc"))
        XCTAssertEqual(desc.map(\.key), ["c", "b", "a"], "Ties turn around descending")
        let byDuration = TrackSorting.sorted(rows, by: ListSort(key: "duration", dir: "asc"))
        XCTAssertEqual(byDuration.map(\.key), ["b", "c", "a"])
    }

    func testCollectionListBuilderSortsFiltersAndIndexesRows() {
        let rows = [
            row("one", "Café Song", durationMs: 1000, cached: true, color: "#112233"),
            row("dup", "Café Song", durationMs: 2000, cached: false),
            row("two", "Other", durationMs: 3000, cached: true, unavailable: true),
        ]
        let filtered = CollectionListBuilder.build(CollectionListInput(
            all: rows, sort: ListSort(key: "title", dir: "asc"), needle: "cafe", playFromShown: false))
        XCTAssertEqual(filtered.shown.map(\.key), ["one", "dup"], "Filter folds diacritics and sorts by title, keeping ties")
        XCTAssertEqual(filtered.songs.compactMap(\.durationMs), [1000, 2000], "Playback skips unavailable songs")
        XCTAssertEqual(filtered.playIndex["one"], 0)
        XCTAssertEqual(filtered.playIndex["dup"], 1)
        XCTAssertNil(filtered.playIndex["two"])
        XCTAssertEqual(filtered.playableCount, 2)
        XCTAssertEqual(filtered.onServer, 1, "Only playable cached songs count")
        XCTAssertEqual(filtered.durationMs, 6000)
        XCTAssertEqual(filtered.firstArtworkColor, "#112233")
        XCTAssertEqual(filtered.needle, "cafe")

        // Liked Songs plays only the filtered/sorted rows.
        let liked = CollectionListBuilder.build(CollectionListInput(
            all: rows, sort: ListSort(key: "title", dir: "asc"), needle: "cafe", playFromShown: true))
        XCTAssertEqual(liked.songs.compactMap(\.durationMs), [1000, 2000])
        XCTAssertEqual(liked.playIndex["one"], 0)
        XCTAssertEqual(liked.playIndex["dup"], 1)
        XCTAssertEqual(liked.onServer, 1, "Header counts still cover the whole list")
    }

    func testCollectionListBuilderWithoutSortKeepsCustomOrder() {
        let rows = [row("b", "B"), row("a", "A")]
        let result = CollectionListBuilder.build(CollectionListInput(all: rows, sort: nil, needle: "", playFromShown: false))
        XCTAssertEqual(result.shown.map(\.key), ["b", "a"])
        XCTAssertEqual(result.songs.map(\.title), ["B", "A"])
        XCTAssertEqual(result.needle, "")
    }

    private func device(_ id: String, online: Bool = true, playing: Bool = false, since: String? = nil, seen: String? = nil) -> Device {
        Device(id: id, name: id, kind: "desktop", online: online, canPlay: online, playing: playing, playingSince: since, lastSeenAt: seen)
    }

    private func chosen(_ list: [Device], lastActive: String?, now: Date, focus: String? = nil, departed: Set<String> = [],
                        localPlaying: Bool = false) -> String? {
        DevicePresence.target(list, me: "phone", localPlaying: localPlaying, focus: focus, leader: nil, lastActive: lastActive,
                              departed: departed, now: now)?.id
    }

    func testADeviceThatDroppedOffStaysTheLastOneForHalfAnHour() {
        let seen = "2026-12-24T12:00:00Z"
        let at = Date(timeIntervalSince1970: DevicePresence.time(seen)!)
        let list = [device("phone"), device("pc", online: false, seen: seen), device("mac")]
        XCTAssertEqual(chosen(list, lastActive: "pc", now: at.addingTimeInterval(29 * 60)), "pc")
        XCTAssertEqual(chosen(list, lastActive: "pc", now: at.addingTimeInterval(30 * 60)), "pc")
        XCTAssertNil(chosen(list, lastActive: "pc", now: at.addingTimeInterval(30 * 60 + 1)))
        // Music anywhere else, this iPhone's own music or a pick that's on wins over it.
        XCTAssertEqual(chosen(list + [device("tv", playing: true, since: seen)], lastActive: "pc", now: at), "tv")
        XCTAssertEqual(chosen(list, lastActive: "pc", now: at, localPlaying: true), "phone")
        XCTAssertEqual(chosen(list, lastActive: "pc", now: at, focus: "mac"), "mac")
        // A pick that's off doesn't count.
        XCTAssertEqual(chosen(list, lastActive: "mac", now: at, focus: "pc"), "mac")
    }

    func testAGoodbyeOrAnUnseenDeviceIsNeverTheLastOne() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let seen = Format.iso.string(from: now)
        XCTAssertNil(chosen([device("pc", online: false, seen: seen)], lastActive: "pc", now: now, departed: ["pc"]))
        // The server clears the last-seen time of a device that said goodbye.
        XCTAssertNil(chosen([device("pc", online: false)], lastActive: "pc", now: now))
        XCTAssertEqual(DevicePresence.listed([device("phone"), device("pc", online: false), device("mac", online: false, seen: seen)],
                                             me: "phone", departed: [], now: now).map(\.id), ["mac"])
        XCTAssertTrue(DevicePresence.listed([device("mac", online: false, seen: seen)], me: "phone", departed: ["mac"], now: now).isEmpty)
    }

    func testPickingAPlayingDeviceOnlyControlsIt() {
        XCTAssertFalse(DevicePresence.movesMusic(playing: true, grouped: false, hasMusic: true), "Its own music goes on")
        XCTAssertTrue(DevicePresence.movesMusic(playing: false, grouped: false, hasMusic: true))
        XCTAssertFalse(DevicePresence.movesMusic(playing: false, grouped: true, hasMusic: true))
        XCTAssertFalse(DevicePresence.movesMusic(playing: false, grouped: false, hasMusic: false))
    }

    func testSharedMusicLinks() {
        func link(_ url: String) -> String? { AppLink.music(in: URL(string: url)!) }
        XCTAssertEqual(link("resonance://open?link=https%3A%2F%2Fopen.spotify.com%2Ftrack%2Fabc%3Fsi%3D1"), "https://open.spotify.com/track/abc?si=1")
        XCTAssertNil(link("resonance://open"))
        XCTAssertNil(link("resonance://open?link=javascript%3Aalert(1)"))
        XCTAssertNil(link("resonance://delete?link=https%3A%2F%2Fexample.com"))
        // What the share menu makes of a link and of a text around one.
        let shared = AppLink.first(in: "Listen to Neon Tide https://music.youtube.com/watch?v=abc&si=1 now")!
        XCTAssertEqual(AppLink.music(in: AppLink.opening(shared)!), "https://music.youtube.com/watch?v=abc&si=1")
        XCTAssertNil(AppLink.first(in: "no link, mail me@example.com"))
    }

    func testNotOpenWordingIsTheWebs() {
        XCTAssertTrue(DevicePresence.isAsleep(device("pc", online: false), unreachable: []))
        XCTAssertTrue(DevicePresence.isAsleep(device("pc"), unreachable: ["pc"]))
        XCTAssertFalse(DevicePresence.isAsleep(device("pc"), unreachable: []))
        XCTAssertEqual(DevicePresence.lastPlayedLine("Studio PC"), "Last played on Studio PC")
        XCTAssertEqual(DevicePresence.closedDetail("Paper Lanterns"), "Not open · Paper Lanterns")
        XCTAssertEqual(DevicePresence.closedDetail(nil), "Not open")
        XCTAssertEqual(DevicePresence.failure("timeout", name: "Studio PC"), "Studio PC isn't open right now.")
        XCTAssertEqual(DevicePresence.failure("device_offline", name: "Studio PC"), "Studio PC isn't open right now.")
        XCTAssertEqual(DevicePresence.failure("disconnected", name: "Studio PC"), "Not connected to your server right now.")
        XCTAssertTrue(DevicePresence.meansNotOpen("timeout"))
        XCTAssertFalse(DevicePresence.meansNotOpen("stale_version"))
    }

    func testHomeShowsTheServersGreetingWhileItIsCurrentElseThePlainOne() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let at = { (s: String) in Date(timeIntervalSince1970: DevicePresence.time(s)!) }
        let message = try decoder.decode(GreetingMessage.self, from: Data(#"{"text":"Big week for Halden","kind":"listening","until":"2026-12-24T18:00:00Z"}"#.utf8))
        XCTAssertEqual(GreetingText.shown(message, now: at("2026-12-24T17:59:59Z"), calendar: calendar), "Big week for Halden")
        XCTAssertEqual(GreetingText.shown(message, now: at("2026-12-24T18:00:00Z"), calendar: calendar), "Good evening")
        XCTAssertEqual(GreetingText.shown(nil, now: at("2026-12-24T09:00:00Z"), calendar: calendar), "Good morning")
        XCTAssertEqual([0, 4, 5, 11, 12, 17, 18, 23].map { GreetingText.plain(hour: $0) },
                       ["Good night", "Good night", "Good morning", "Good morning", "Good afternoon", "Good afternoon", "Good evening", "Good evening"])
        XCTAssertEqual(GreetingText.wait(message, now: at("2026-12-24T17:00:00Z")), 3601)
        XCTAssertEqual(GreetingText.wait(message, now: at("2026-12-24T19:00:00Z")), 300)
        XCTAssertEqual(GreetingText.wait(nil, now: at("2026-12-24T19:00:00Z")), 300)
    }

    func testWhilePausedTheDeviceThatPlayedLastIsShown() throws {
        func state(_ track: String?, _ played: String?) throws -> RemoteState {
            let json: [String: Any?] = [
                "version": 1, "track_id": track, "position_ms": 0, "paused": true, "volume": 1.0,
                "muted": false, "shuffle": false, "repeat": "off", "queue": [], "queue_total": 0,
                "played_at": played
            ]
            let data = try JSONSerialization.data(withJSONObject: json.compactMapValues { $0 })
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            return try decoder.decode(RemoteState.self, from: data)
        }
        // Microseconds from the server: parsed, not dropped.
        XCTAssertEqual(DevicePresence.time("2026-12-21T09:41:47.464906Z")!, 1_797_846_107.464906, accuracy: 0.000_01)
        XCTAssertEqual(DevicePresence.time("2026-12-21T09:41:47Z")!, 1_797_846_107, accuracy: 0.000_01)
        let pc = try state("a", "2026-12-21T09:41:47.5Z")
        let edge = try state("b", "2026-12-20T09:41:47Z")
        let fresh = try state("b", nil)
        XCTAssertFalse(DevicePresence.playedLater(edge, than: pc))
        XCTAssertFalse(DevicePresence.playedLater(fresh, than: pc))
        XCTAssertTrue(DevicePresence.playedLater(pc, than: edge))
        XCTAssertTrue(DevicePresence.playedLater(edge, than: nil))
        XCTAssertTrue(DevicePresence.playedLater(edge, than: try state(nil, nil)))
        XCTAssertFalse(DevicePresence.playedLater(try state(nil, "2026-12-22T00:00:00Z"), than: pc))
        XCTAssertEqual(DevicePresence.lastPlayed(["pc": pc, "edge": edge, "fresh": fresh]), "pc")
        XCTAssertNil(DevicePresence.lastPlayed(["fresh": fresh]))
    }

    @MainActor func testDraggingBetweenThePartsOfTheQueue() {
        func slot(_ id: String, queued: Bool = false, autoplay: Bool = false) -> Playback.Slot {
            Playback.Slot(uid: id, track: Track(id: id, title: id, artists: []), queued: queued, autoplay: autoplay)
        }
        let song = Track(id: "now", title: "Now", artists: [])
        let lines = QueueLine.lines(current: song, playing: true, upNext: [], rest: [slot("a"), slot("b")],
                                    autoplay: [slot("x", autoplay: true)], list: "Kids", more: 0)
        let note = "note-Drag songs here to play them next."
        XCTAssertEqual(lines.map(\.id), ["heading-now", "current", "heading-queued", note, "heading-rest", "a", "b", "heading-autoplay", "x"])
        XCTAssertEqual(QueueLine.firstDrop(lines), 3)
        func place(_ order: [String], _ uid: String) -> String {
            let p = QueueLine.place(order.compactMap { id in lines.first { $0.id == id } }, uid)
            return "\(p.before ?? "end") \(p.queued ? "queued" : "list")"
        }
        // Dropped on "Drag songs here", above or below the note.
        XCTAssertEqual(place(["heading-now", "current", "heading-queued", "b", note, "heading-rest", "a", "heading-autoplay", "x"], "b"), "a queued")
        XCTAssertEqual(place(["heading-now", "current", "heading-queued", note, "b", "heading-rest", "a", "heading-autoplay", "x"], "b"), "a queued")
        // Within the list, and to the very end.
        XCTAssertEqual(place(["heading-queued", note, "heading-rest", "b", "a", "heading-autoplay", "x"], "b"), "a list")
        XCTAssertEqual(place(["heading-queued", note, "heading-rest", "b", "heading-autoplay", "x", "a"], "a"), "end list")
    }

    func testOnlyAnErrorAboutOneSongSkipsIt() {
        for code in ["source_not_found", "source_unavailable", "not_found", "playback_failed"] {
            let f = SongFailure(code: code)
            XCTAssertEqual(f.next(skipped: 0, hasNext: true), .skip, code)
            XCTAssertEqual(f.next(skipped: 0, hasNext: false), .stay, code)
            XCTAssertEqual(f.next(skipped: 3, hasNext: true), .giveUp, code)
        }
        // These would hit the next song too.
        for code in ["source_rate_limited", "source_blocked", "source_bot_check", "http_500", "unknown"] {
            XCTAssertEqual(SongFailure(code: code).next(skipped: 0, hasNext: true), .stay, code)
        }
        XCTAssertEqual(SongFailure(code: "offline").next(skipped: 0, hasNext: true), .nextDownloaded)
        XCTAssertEqual(SongFailure(code: "source_not_found").message, "YouTube no longer has this song.")
        XCTAssertEqual(SongFailure(code: "http_500").message, "Something went wrong playing this song.")
    }

    func testAPlaylistThatJoinsAnotherSaysSoAndOffersNoChoice() throws {
        let option = SyncLinkOption(playlistId: "other", name: "Other", similarity: 0.7, addedCount: 0, removedCount: 0)
        var p = SyncPlaylistPreview(spotifyId: "s", name: "Mix", playlistId: "mine", playlistName: "My mix",
                                    addedCount: 1, removedCount: 0, movedCount: 0, linkOptions: [option])
        XCTAssertEqual(p.joins, "My mix")
        XCTAssertFalse(p.canChoose)
        p.playlistId = nil
        XCTAssertNil(p.joins)
        XCTAssertTrue(p.canChoose)
    }

    func testAPlayErrorIsReportedAsTheServerTakesIt() throws {
        XCTAssertEqual(Devices.reportedError("Couldn't play X:\nThe network was lost.")?.message,
                       "Couldn't play X: The network was lost.")
        XCTAssertEqual(Devices.reportedError(String(repeating: "a", count: 500))?.message.unicodeScalars.count, 200)
        XCTAssertNil(Devices.reportedError(" \n "))
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let state = try decoder.decode(RemoteState.self, from: Data("""
        {"version":1,"position_ms":0,"paused":false,"volume":1,"muted":false,"shuffle":false,"repeat":"off",
         "queue":[],"queue_total":0,"busy":"fetching","error":{"message":"Gone","retryable":false}}
        """.utf8))
        XCTAssertEqual(state.busy, "fetching")
        XCTAssertEqual(state.error?.message, "Gone")
    }

    // MARK: Loudness on an album (ADR 0159)

    private func song(_ id: String, album: String?, no: Int?, disc: Int? = nil) -> Track {
        var t = Track(id: id, title: id, artists: [])
        t.album = album.map { AlbumRef(id: $0, title: $0) }
        t.trackNo = no
        t.discNo = disc
        t.durationMs = 1000
        return t
    }

    func testSongFollowsOnItsAlbum() {
        XCTAssertTrue(song("b", album: "x", no: 5).follows(song("a", album: "x", no: 4)))
        XCTAssertTrue(song("b", album: "x", no: 1, disc: 2).follows(song("a", album: "x", no: 11, disc: 1)))
        XCTAssertFalse(song("b", album: "x", no: 6).follows(song("a", album: "x", no: 4)))
        XCTAssertFalse(song("b", album: "y", no: 5).follows(song("a", album: "x", no: 4)))
        XCTAssertFalse(song("b", album: nil, no: 5).follows(song("a", album: nil, no: 4)))
    }

    func testAlbumLoudnessOfDownloads() throws {
        func stored(_ id: String, _ album: String?, lufs: Double?, ms: Int) -> StoredSong {
            var t = song(id, album: album, no: 1)
            t.durationMs = ms
            return StoredSong(trackId: id, audioFileId: id, bytes: 1, file: id, lufs: lufs, track: t)
        }
        let quiet = stored("a", "x", lufs: -20, ms: 1000)
        let alone = [quiet, stored("other", "y", lufs: -5, ms: 1000), stored("unmeasured", "x", lufs: nil, ms: 1000)]
        XCTAssertNil(Loudness.album(of: quiet, among: alone))
        let album = try XCTUnwrap(Loudness.album(of: quiet, among: alone + [stored("b", "x", lufs: -10, ms: 3000)]))
        XCTAssertEqual(album, 10 * log10((0.01 + 0.3) / 4), accuracy: 1e-9)
        XCTAssertEqual(Loudness(song: -20, album: -10).gain(onAlbum: true), Float(pow(10, -4.0 / 20)), accuracy: 1e-5)
        XCTAssertEqual(Loudness(song: -20, album: -10).gain(onAlbum: false), 1)
        XCTAssertEqual(Loudness().gain(onAlbum: true), 1)
    }

    func testTextSlidesOnlyWhenItDoesNotFit() {
        XCTAssertEqual(SlidingText.travel(length: 300, room: 200), 100)
        XCTAssertEqual(SlidingText.travel(length: 200.4, room: 200), 0)
        XCTAssertEqual(SlidingText.travel(length: 100, room: 200), 0)
        XCTAssertEqual(SlidingText.travel(length: 100, room: 0), 0)
    }
}
