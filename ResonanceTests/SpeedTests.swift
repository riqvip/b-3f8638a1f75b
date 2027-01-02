import XCTest
@testable import Resonance

/// How long the main thread is held up: meanwhile the screen stands still. At 120 Hz a frame has 8 ms.
final class MainThreadWatch: @unchecked Sendable {
    private let lock = NSLock()
    private var longest = 0.0
    private var on = true

    /// The longest stretch in milliseconds during which the main thread did nothing else.
    @MainActor static func longest(_ work: () async throws -> Void) async rethrows -> Double {
        let watch = MainThreadWatch()
        Thread.detachNewThread {
            while watch.running {
                let asked = DispatchTime.now().uptimeNanoseconds
                let answered = DispatchSemaphore(value: 0)
                DispatchQueue.main.async {
                    watch.note(Double(DispatchTime.now().uptimeNanoseconds - asked) / 1_000_000)
                    answered.signal()
                }
                answered.wait()
                usleep(500)
            }
        }
        try? await Task.sleep(for: .milliseconds(20))
        watch.reset()
        try await work()
        try? await Task.sleep(for: .milliseconds(20))
        return watch.stop()
    }

    private var running: Bool { lock.withLock { on } }
    private func reset() { lock.withLock { longest = 0 } }
    private func note(_ ms: Double) { lock.withLock { longest = max(longest, ms) } }
    private func stop() -> Double { lock.withLock { on = false; return longest } }
}

/// A library of the size the app is used with: the screen must not wait for any of it.
@MainActor final class SpeedTests: XCTestCase {
    nonisolated private static let songs = 3_150
    private var folder: URL!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Downloads"), withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: folder.lastPathComponent)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: folder.lastPathComponent)
    }

    private var api: API { API(server: URL(string: "https://stub.invalid")!, token: "t", configuration: StubServer.configuration) }

    /// `atMost` is far above what it takes, for a busy Mac and a build that isn't optimised.
    private func report(_ what: String, _ ms: Double, atMost limit: Double? = nil) {
        print(String(format: "SPEED %@: %.1f ms", what, ms))
        if let limit { XCTAssertLessThan(ms, limit, "\(what) holds up the screen") }
    }

    nonisolated private static func id(_ i: Int) -> String { String(format: "01a1e7d2-9ffc-73f9-948c-%012d", i) }

    nonisolated private static func track(_ i: Int) -> Track {
        var t = Track(id: id(i), title: "Song number \(i)", artists: [ArtistRef(id: id(i % 400), name: "Artist \(i % 400)")])
        t.album = AlbumRef(id: id(i % 900), title: "Album \(i % 900)", year: 2020)
        t.artworkUrl = "/api/artwork/\(id(i % 1500))"
        t.artworkColor = "#336699"
        t.durationMs = 200_000
        return t
    }

    /// One song (the last) the server never gets ready.
    nonisolated private static let manifest: String = {
        let tracks = (0..<songs).map { i in
            let ready = i < songs - 1
            return #"{"track_id":"\#(id(i))","audio_file_id":\#(ready ? "\"f-\(i)\"" : "null"),"codec":"opus_mp4","bytes":4,"ready":\#(ready),"stored":\#(ready),"stream_url":"/api/stream/\#(id(i))?format=opus_mp4&download=true"}"#
        }.joined(separator: ",")
        return #"{"device":{"id":"d1","name":"iPhone","platform":"iphone","download_codec":"opus_mp4"},"version":"v","collections":[{"kind":"playlist","id":"p","title":"P","artwork_url":null,"track_count":\#(songs),"ready_count":\#(songs - 1),"stored_count":\#(songs - 1),"bytes":0}],"tracks":[\#(tracks)],"unplayable":[]}"#
    }()

    private func fill() throws {
        let dir = folder.appendingPathComponent("Downloads")
        var index: [String: StoredSong] = [:]
        for i in 0..<(Self.songs - 1) {
            let id = Self.id(i)
            index[id] = StoredSong(trackId: id, audioFileId: "f-\(i)", bytes: 4, file: "\(id).m4a", lufs: -9, track: Self.track(i))
            try Data("song".utf8).write(to: dir.appendingPathComponent("\(id).m4a"))
        }
        try JSONEncoder().encode(index).write(to: dir.appendingPathComponent("index.json"))
        try Data(Self.manifest.utf8).write(to: dir.appendingPathComponent("manifest.json"))
    }

    func testDownloadsInStepWithTheServer() async throws {
        try fill()
        let answer = Self.manifest
        let unchanged = Flag()
        StubServer.start { _, path in
            if path == "/api/downloads" { return unchanged.isSet ? (304, "") : (200, answer) }
            return (404, "{}")
        }
        let clock = ContinuousClock()
        var made: Downloads?
        let opening = clock.measure { made = Downloads(folder: folder, configuration: StubServer.configuration, defaults: defaults) }
        report("reading the downloads at the start", Double(opening.components.attoseconds) / 1e15 + Double(opening.components.seconds) * 1000)
        let d = try XCTUnwrap(made)
        XCTAssertEqual(d.stored.count, Self.songs - 1)
        d.api = api
        report("sync with a new list", await MainThreadWatch.longest { await d.sync() }, atMost: 100)
        unchanged.set()
        // The first look after the list came notes that everything is done.
        await d.sync()
        report("sync with nothing new", await MainThreadWatch.longest { await d.sync() }, atMost: 100)
        XCTAssertEqual(d.stored.count, Self.songs - 1)
    }

    func testLibraryRefresh() async throws {
        let members = (0..<5_950).map { #""\#(Self.id($0))":[{"playlist_id":"\#(Self.id($0 % 40))","item_id":"\#(Self.id($0 + 9_000))"}]"# }.joined(separator: ",")
        let body = #"{"tracks":{\#(members)}}"#
        StubServer.start { _, path in path == "/api/library/memberships" ? (200, body) : (404, "{}") }
        let store = LibraryStore()
        let api = api
        report("which playlists the songs are in", await MainThreadWatch.longest { await store.refresh(api) }, atMost: 100)
        XCTAssertEqual(store.memberships.count, 5_950)
    }

    func testStartingAndRestoringALongQueue() async throws {
        let songs = (0..<3_000).map(Self.track)
        let player = Player()
        report("starting a list of 3,000", await MainThreadWatch.longest { player.play(songs, at: 5, context: PlayContext(type: "playlist", id: "p"), title: "P") })
        player.pause()
        let saved = QueueStore.Saved(entries: songs.enumerated().map { .init(uid: Self.id($0), track: $1, seq: Double($0), queued: false) },
                                     index: 5, position: 3, context: nil, title: "P", shuffle: false, repeat: "off")
        try JSONEncoder().encode(saved).write(to: folder.appendingPathComponent("queue.json"))
        let store = QueueStore(folder: folder, defaults: defaults)
        store.api = api
        let other = Player()
        report("the last queue at the start", await MainThreadWatch.longest { await store.restore(other) })
        XCTAssertEqual(other.entries.count, 3_000)
    }

    /// The same answer as iOS's own reader, for every shape the server writes.
    func testDatesAreReadRight() throws {
        let plain = ISO8601DateFormatter()
        for text in ["1970-01-01T00:00:00Z", "2000-02-29T23:59:59Z", "2024-12-31T12:30:05Z", "2027-03-01T00:00:00+02:00", "1969-07-20T20:17:40Z", "2026-10-25T01:30:00-05:30"] {
            XCTAssertEqual(Format.seconds(text), plain.date(from: text)?.timeIntervalSince1970, text)
        }
        XCTAssertEqual(try XCTUnwrap(Format.seconds("2027-01-02T07:22:00.541865Z")), try XCTUnwrap(Format.seconds("2027-01-02T07:22:00Z")) + 0.541865, accuracy: 1e-6)
        for text in ["", "2027-01-02", "2027-13-02T07:22:00Z", "2027-01-02T07:22:00", "2027-01-02T07:22:00.5", "yesterday at seven o'clock"] { XCTAssertNil(Format.seconds(text), text) }
        XCTAssertNil(Format.date(nil))
    }

    func testLyricLinesThatDontFitWaitUnderTheEdge() {
        XCTAssertEqual(WholeLines.places([30, 30, 30], room: 120, spacing: 12), [0, 42, 84])
        // The third would stick out by half: it starts below.
        XCTAssertEqual(WholeLines.places([30, 30, 60], room: 120, spacing: 12), [0, 42, 128])
        XCTAssertEqual(WholeLines.places([300, 30], room: 120, spacing: 12).first, 0)
    }

    func testADevicesReportIsReadWithItsMessage() throws {
        let report = #"{"type":"state","device_id":"d","state":{"version":3,"track_id":"t","position_ms":5,"paused":false,"volume":1,"muted":false,"shuffle":false,"repeat":"off","queue":[{"uid":"u","track_id":"t2"}],"queue_total":1}}"#
        let read = try XCTUnwrap(Incoming(Data(report.utf8)))
        XCTAssertEqual(read.type, "state")
        XCTAssertEqual(read.message["device_id"]?.stringValue, "d")
        XCTAssertEqual(read.state?.queue.first?.trackId, "t2")
        // Another shape than this build knows: the rest still counts.
        let other = try XCTUnwrap(Incoming(Data(#"{"type":"command_result","id":"c","ok":false,"state":{"version":"x"}}"#.utf8)))
        XCTAssertNil(other.state)
        XCTAssertEqual(other.message["ok"]?.boolValue, false)
        XCTAssertNil(Incoming(Data("[]".utf8)))
    }

    func testAnswersAreThereAtOnceAndGoneAfterClearing() async {
        let cache = ResponseCache(folder: folder)
        cache.store(Data("one".utf8), for: "a")
        cache.store(Data("two".utf8), for: "a")
        XCTAssertEqual(cache.load("a"), Data("two".utf8))
        cache.clear()
        XCTAssertNil(cache.load("a"))
        cache.store(Data("three".utf8), for: "a")
        try? await Task.sleep(for: .milliseconds(200))
        let later = await ResponseCache(folder: folder).read("a")
        XCTAssertEqual(later, Data("three".utf8), "on disk")
    }

    /// What is drawn 48 points wide doesn't keep 1,024 pixels in memory.
    func testCoversAreKeptAtTheSizeTheyAreDrawn() throws {
        func picture(_ width: Int, _ height: Int) throws -> Data {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { c in
                UIColor.red.setFill()
                c.fill(CGRect(x: 0, y: 0, width: width, height: height))
            }.pngData())
        }
        XCTAssertEqual(ImageLoader.scaled(try picture(1024, 1024), pixels: 144)?.size, CGSize(width: 144, height: 144))
        XCTAssertEqual(ImageLoader.scaled(try picture(1000, 500), pixels: 100)?.size, CGSize(width: 200, height: 100), "its short side fills the box")
        XCTAssertNil(ImageLoader.scaled(try picture(128, 128), pixels: 144), "never made bigger")
        XCTAssertNil(ImageLoader.scaled(Data("no picture".utf8), pixels: 144))
    }

    func testDates() {
        let clock = ContinuousClock()
        var sum = 0.0
        let took = clock.measure { for i in 0..<1_000 { sum += DevicePresence.time("2027-01-02T07:22:\(10 + i % 50).541865Z") ?? 0 } }
        report("1,000 dates", Double(took.components.attoseconds) / 1e15 + Double(took.components.seconds) * 1000, atMost: 100)
        XCTAssertGreaterThan(sum, 0)
    }
}
