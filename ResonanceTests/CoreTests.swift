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
              "image_id": "01a2228d-d12c-7fa0-89ad-bc8f273bfce6", "width": 960, "height": 960}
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
        XCTAssertEqual(artist.photos?.about?.width, 960)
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

    @MainActor func testQueueMoveJumpAndContinueFrom() {
        let player = Player()
        let tracks = (0..<6).map { Track(id: "t\($0)", title: "T\($0)", artists: []) }
        player.play(tracks, at: 0, context: nil, title: nil, shuffled: false)
        let uids = player.entries.map(\.uid)
        player.move(uid: uids[4], before: uids[1], queued: true)
        XCTAssertEqual(player.entries.map(\.track.id), ["t0", "t4", "t1", "t2", "t3", "t5"])
        XCTAssertTrue(player.entries[1].queued)
        player.continueFrom((0..<3).map { Track(id: "c\($0)", title: "C\($0)", artists: []) }, at: 1, context: nil, title: nil)
        XCTAssertEqual(player.entries.map(\.track.id), ["t0", "t4", "c1", "c2"], "Hand-queued songs stay first, then the list from the picked song")
        player.clearUpcoming()
        XCTAssertEqual(player.entries.map(\.track.id), ["t0"])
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
}
