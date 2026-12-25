import XCTest
@testable import Resonance

@MainActor final class PreferencesTests: XCTestCase {
    func testDecodeServerResponseMapsKnownKeysAndIgnoresUnknown() throws {
        let json = """
        {
          "values": {
            "accent": { "mode": "custom", "color": "#A78BFA" },
            "autoplay": false,
            "display_server_marks": false,
            "display_about_last_played": true,
            "crossfade_ms": 4000,
            "normalize": false,
            "library_sort": "alpha",
            "list_views": {
              "liked": { "sort": { "key": "added", "dir": "desc" }, "view": "compact" },
              "playlist:019a0000-0000-7000-8000-000000000001": { "sort": null, "view": "list" }
            },
            "track_columns": { "liked": { "hidden": ["views"], "widths": { "artist": 200 } } },
            "open_folders": ["019a0000-0000-7000-8000-000000000002"],
            "collection_shuffle": { "liked:": true },
            "future_server_key": { "nested": [1, 2, 3] }
          },
          "saved": ["accent", "autoplay", "library_sort", "list_views"]
        }
        """

        let response = try PreferencesMapper.decodeResponse(Data(json.utf8))
        XCTAssertEqual(response.saved, Set(["accent", "autoplay", "library_sort", "list_views"]))
        XCTAssertEqual(response.values.accent, SyncedAccent(mode: "custom", color: "#a78bfa"))
        XCTAssertEqual(response.values.autoplay, false)
        XCTAssertEqual(response.values.displayServerMarks, false)
        XCTAssertEqual(response.values.displayAboutLastPlayed, true)
        XCTAssertEqual(response.values.crossfadeMs, 4000)
        XCTAssertEqual(response.values.normalize, false)
        XCTAssertEqual(response.values.librarySort, "alpha")
        XCTAssertEqual(
            response.values.listViews?["liked"],
            SyncedListView(sort: SyncedListSort(key: "added", dir: "desc"), view: "compact")
        )
        XCTAssertEqual(
            response.values.listViews?["playlist:019a0000-0000-7000-8000-000000000001"],
            SyncedListView(sort: nil, view: "list")
        )
    }

    func testDecodeIgnoresUnsupportedOrInvalidValuesWithoutCrashing() throws {
        let json = """
        {
          "values": {
            "accent": { "mode": "neon_future", "color": "not-hex" },
            "autoplay": "yes",
            "crossfade_ms": 99999,
            "library_sort": "by_bpm",
            "list_views": {
              "liked": { "sort": { "key": "unknown_key", "dir": "sideways" }, "view": "compact" },
              "bad_view": { "sort": null, "view": "grid" }
            },
            "normalize": true
          },
          "saved": ["normalize"]
        }
        """

        let response = try PreferencesMapper.decodeResponse(Data(json.utf8))
        XCTAssertNil(response.values.accent)
        XCTAssertNil(response.values.autoplay)
        XCTAssertNil(response.values.crossfadeMs)
        XCTAssertNil(response.values.librarySort)
        XCTAssertEqual(response.values.normalize, true)
        // Valid view with unsupported sort key drops the invalid sort while keeping the valid view.
        XCTAssertEqual(response.values.listViews?["liked"], SyncedListView(sort: nil, view: "compact"))
        XCTAssertNil(response.values.listViews?["bad_view"])
    }

    func testDecodeWsPreferencesIncludingSaveTarget() throws {
        let json = """
        {
          "autoplay": false,
          "save_target": { "target": "playlist", "playlist_id": "019a0000-0000-7000-8000-000000000010" }
        }
        """
        let raw = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        let values = PreferencesMapper.decodeValues(raw)
        XCTAssertEqual(values.autoplay, false)
        XCTAssertNil(values.normalize)
        XCTAssertEqual(
            values.saveTarget,
            SaveTarget(target: "playlist", playlistId: "019a0000-0000-7000-8000-000000000010")
        )
    }

    func testRoundTripPatchAndMergedListViewsPreserveOtherEntries() throws {
        let existing: [String: SyncedListView] = [
            "liked": SyncedListView(sort: SyncedListSort(key: "added", dir: "desc"), view: "list"),
            "playlist:p1": SyncedListView(sort: SyncedListSort(key: "title", dir: "asc"), view: "compact"),
            "local": SyncedListView(sort: nil, view: "compact")
        ]
        let merged = PreferencesMapper.mergedListViews(
            existing: existing,
            list: "liked",
            compact: true,
            fallbackSort: nil
        )
        let accent = try XCTUnwrap(PreferencesMapper.accentJSON(mode: "preset", color: "#3DDC97"))
        let patchData = try PreferencesMapper.encodePatch([
            "accent": accent,
            "autoplay": .bool(false),
            "list_views": PreferencesMapper.listViewsJSON(merged)
        ])

        let decodedJSON = try JSONDecoder().decode(JSONValue.self, from: patchData)
        let roundTripped = PreferencesMapper.decodeValues(decodedJSON)
        XCTAssertEqual(roundTripped.accent, SyncedAccent(mode: "preset", color: "#3ddc97"))
        XCTAssertEqual(roundTripped.autoplay, false)
        XCTAssertEqual(
            roundTripped.listViews?["liked"],
            SyncedListView(sort: SyncedListSort(key: "added", dir: "desc"), view: "compact")
        )
        XCTAssertEqual(roundTripped.listViews?["playlist:p1"], existing["playlist:p1"])
        XCTAssertEqual(roundTripped.listViews?["local"], existing["local"])
    }

    func testCellularRuleOnDownloadAndCoverRequests() throws {
        let suite = "com.riqvip.resonance.tests.cellular.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // Default is off (Wi-Fi only).
        XCTAssertFalse(Downloads.allowCellular(defaults: defaults))

        let songURL = URL(string: "https://music.example/api/stream/abc?format=opus_mp4&download=true")!
        let coverURL = URL(string: "https://music.example/api/artwork/xyz?s=1024")!

        let wifiSong = Downloads.downloadRequest(url: songURL, cookie: "resonance_session=tok", allowCellular: false)
        XCTAssertFalse(wifiSong.allowsCellularAccess)
        XCTAssertFalse(wifiSong.allowsExpensiveNetworkAccess)
        XCTAssertEqual(wifiSong.value(forHTTPHeaderField: "Cookie"), "resonance_session=tok")

        let cellularSong = Downloads.downloadRequest(url: songURL, cookie: "resonance_session=tok", allowCellular: true)
        XCTAssertTrue(cellularSong.allowsCellularAccess)
        XCTAssertTrue(cellularSong.allowsExpensiveNetworkAccess)

        let wifiCover = OfflineCovers.coverRequest(url: coverURL, cookie: "resonance_session=tok", allowCellular: false)
        XCTAssertFalse(wifiCover.allowsCellularAccess)
        XCTAssertFalse(wifiCover.allowsExpensiveNetworkAccess)
        XCTAssertEqual(wifiCover.value(forHTTPHeaderField: "Accept"), "image/webp,image/jpeg")

        let cellularCover = OfflineCovers.coverRequest(url: coverURL, cookie: nil, allowCellular: true)
        XCTAssertTrue(cellularCover.allowsCellularAccess)
        XCTAssertTrue(cellularCover.allowsExpensiveNetworkAccess)

        defaults.set(true, forKey: Downloads.cellularKey)
        XCTAssertTrue(Downloads.allowCellular(defaults: defaults))
    }
}
