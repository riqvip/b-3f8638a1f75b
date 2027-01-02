import XCTest
@testable import Resonance

/// A pretend server: every request goes to `answer`.
final class StubServer: URLProtocol, @unchecked Sendable {
    typealias Answer = (status: Int, body: String)
    private static let lock = NSLock()
    nonisolated(unsafe) private static var answer: @Sendable (String, String) -> Answer = { _, _ in (404, "{}") }
    nonisolated(unsafe) private static var seen: [String] = []

    /// `reply` gets the method and the path with its query.
    static func start(_ reply: @escaping @Sendable (String, String) -> Answer) {
        lock.withLock { answer = reply; seen = [] }
    }

    static var requests: [String] { lock.withLock { seen } }

    static var configuration: URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubServer.self]
        return c
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let path = url.path + (url.query.map { "?\($0)" } ?? "")
        let method = request.httpMethod ?? "GET"
        let (reply, _) = Self.lock.withLock { (Self.answer, Self.seen.append("\(method) \(path)")) }
        let (status, body) = reply(method, path)
        let http = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// What this phone keeps must survive bad answers, damaged files and a new sign-in.
@MainActor final class OfflineTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: folder.lastPathComponent)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: folder.lastPathComponent)
    }

    private var api: API { API(server: URL(string: "https://stub.invalid")!, token: "t", configuration: StubServer.configuration) }

    nonisolated private static func manifest(device: String = "d1", songs: [String], stored: Bool = true, collections: Bool = true, gone: [String] = []) -> String {
        let tracks = songs.map {
            #"{"track_id":"\#($0)","audio_file_id":"f-\#($0)","codec":"opus_mp4","bytes":4,"ready":true,"stored":\#(stored),"stream_url":"/api/stream/\#($0)"}"#
        }.joined(separator: ",")
        let list = collections ? #"{"kind":"playlist","id":"p","title":"P","artwork_url":null,"track_count":\#(songs.count),"ready_count":\#(songs.count),"stored_count":0,"bytes":0}"# : ""
        return #"{"device":{"id":"\#(device)","name":"iPhone","platform":"iphone","download_codec":"opus_mp4"},"version":"v","collections":[\#(list)],"tracks":[\#(tracks)],"unplayable":[\#(gone.map { "\"\($0)\"" }.joined(separator: ","))]}"#
    }

    private func songFile(_ id: String) throws {
        let dir = folder.appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("song".utf8).write(to: dir.appendingPathComponent("\(id).m4a"))
    }

    private func save(index: String? = nil, manifest: String? = nil) throws {
        let dir = folder.appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let index { try Data(index.utf8).write(to: dir.appendingPathComponent("index.json")) }
        if let manifest { try Data(manifest.utf8).write(to: dir.appendingPathComponent("manifest.json")) }
    }

    private func downloads() -> Downloads { Downloads(folder: folder, configuration: StubServer.configuration, defaults: defaults) }

    nonisolated private static func entry(_ id: String, extra: String = "") -> String {
        #""\#(id)":{"trackId":"\#(id)","audioFileId":"f-\#(id)","bytes":4,"file":"\#(id).m4a"\#(extra)}"#
    }

    func testWordsAndArtistsStayWithTheSongs() async throws {
        let extras = OfflineExtras(folder: folder)
        let card = OfflineExtras.Card(id: "ar", name: "Mira Solen", playCount: 12, liked: true, description: "Night drives.",
                                      artworkUrl: "/api/artwork/a", bannerUrl: nil, aboutUrl: "/api/artwork/b?s=300")
        let words = OfflineExtras.Answer.Words(trackId: "one", lyrics: Lyrics(instrumental: false, plain: nil, synced: [LyricLine(ms: 10, text: "Hello")]))
        await extras.store(OfflineExtras.Answer(lyrics: [words], artists: [card]), for: ["one", "two"])

        // Read again at the next start.
        let later = OfflineExtras(folder: folder)
        XCTAssertEqual(later.lyrics("one")?.synced?.first?.text, "Hello")
        XCTAssertNil(later.lyrics("two"), "asked about, and it has none")
        XCTAssertEqual(later.artist("ar")?.playCount, 12)
        XCTAssertEqual(later.photoPaths, ["/api/artwork/b?s=1024"])

        let now = Date()
        let asked = ["one": OfflineExtras.Entry(at: now), "old": OfflineExtras.Entry(at: now.addingTimeInterval(-31 * 86_400))]
        XCTAssertEqual(OfflineExtras.due(["one", "old", "new"], asked: asked, now: now), ["new", "old"])

        later.wipe()
        XCTAssertNil(later.lyrics("one"))
        XCTAssertTrue(later.photoPaths.isEmpty)
    }

    func testAPageStillBeingFilledIsReadAgain() async throws {
        nonisolated(unsafe) var asked = 0
        StubServer.start { _, _ in
            asked += 1
            return (200, #"{"id":"ar","name":"Mira Solen","top_tracks":[],"albums":[],"singles":[],"refreshing":\#(asked < 2)}"#)
        }
        var shown = 0
        try await api.whileRefreshing({ try await $0.artist("ar") }, pending: { $0.refreshing == true }) { _ in shown += 1 }
        XCTAssertEqual(shown, 2)
    }

    func testTheSavedListIsReadAtTheNextStart() throws {
        try save(manifest: Self.manifest(songs: ["a", "b"]))
        let d = downloads()
        XCTAssertEqual(d.collections.map(\.title), ["P"])
        XCTAssertEqual(d.deviceId, "d1")
    }

    func testOneUnreadableEntryKeepsTheOthers() throws {
        for id in ["a", "b"] { try songFile(id) }
        // The details of b have a shape this build doesn't know; c isn't an entry at all.
        try save(index: "{\(Self.entry("a")),\(Self.entry("b", extra: #","track":{"id":5}"#)),\"c\":7}")
        let d = downloads()
        XCTAssertEqual(Set(d.stored.keys), ["a", "b"])
        XCTAssertNil(d.stored["b"]?.track)
    }

    func testADamagedIndexIsRebuiltFromTheFiles() throws {
        for id in ["a", "b", "x"] { try songFile(id) }
        try save(index: "{not json", manifest: Self.manifest(songs: ["a", "b"]))
        let d = downloads()
        XCTAssertEqual(Set(d.stored.keys), ["a", "b"], "x isn't on the list: which version it is isn't known")
        XCTAssertEqual(d.stored["a"]?.audioFileId, "f-a")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Downloads/index-damaged.json").path))
    }

    func testAFileThatArrivesBeforeAnyListIsKept() throws {
        let d = downloads()
        let file = folder.appendingPathComponent("arrived")
        try Data("song".utf8).write(to: file)
        d.finished("a|f-a|4", file, nil)
        XCTAssertEqual(d.stored["a"]?.audioFileId, "f-a")
    }

    func testACutOffFileIsNotStored() throws {
        try save(manifest: Self.manifest(songs: ["a"]))
        let d = downloads()
        let file = folder.appendingPathComponent("arrived")
        try Data("so".utf8).write(to: file)
        d.finished("a|f-a|4", file, nil)
        XCTAssertNil(d.stored["a"])
        XCTAssertTrue(d.failed.isEmpty, "it is fetched again")
    }

    func testBusyAnswersAreTriedAgainAndRefusalsAreNot() {
        for status in [502, 503, 409, 429] { XCTAssertTrue(DownloadProblem.answered(status).temporary, "\(status)") }
        for status in [404, 410, 422] { XCTAssertFalse(DownloadProblem.answered(status).temporary, "\(status)") }
        XCTAssertTrue(DownloadProblem.failed(URLError(.networkConnectionLost)).temporary)
        XCTAssertFalse(DownloadProblem.failed(URLError(.cannotWriteToFile)).temporary)
    }

    func testSigningInAgainKeepsTheDownloads() async throws {
        for id in ["a", "b"] { try songFile(id) }
        try save(index: "{\(Self.entry("a")),\(Self.entry("b"))}", manifest: Self.manifest(songs: ["a", "b"]))
        let put = Flag()
        StubServer.start { method, path in
            if method == "PUT", path == "/api/downloads/d2/collections" { put.set(); return (204, "") }
            // The new device's list is empty until the old one's collections are put on it.
            if path == "/api/downloads" { return (200, OfflineTests.manifest(device: "d2", songs: put.isSet ? ["a", "b"] : [], collections: put.isSet)) }
            return (404, "{}")
        }
        let d = downloads()
        d.api = api
        await d.sync()
        XCTAssertTrue(put.isSet)
        XCTAssertEqual(d.deviceId, "d2")
        XCTAssertEqual(Set(d.stored.keys), ["a", "b"])
    }

    func testASongYouTubeNoLongerGivesOutKeepsItsCopy() async throws {
        for id in ["a", "b", "c"] { try songFile(id) }
        try save(index: "{\(["a", "b", "c"].map { Self.entry($0) }.joined(separator: ","))}", manifest: Self.manifest(songs: ["a", "b", "c"]))
        // "b" can't be fetched any more, "c" was taken out of the list.
        StubServer.start { _, path in path == "/api/downloads" ? (200, OfflineTests.manifest(songs: ["a"], gone: ["b"])) : (404, "{}") }
        let d = downloads()
        d.api = api
        await d.sync()
        XCTAssertEqual(Set(d.stored.keys), ["a", "b"])
    }

    /// A downloaded album opens offline as every release it has, also one that was here before the
    /// server named them.
    func testEveryReleaseOfADownloadedAlbumIsRead() async throws {
        for id in ["a", "b"] { try songFile(id) }
        let old = Self.manifest(songs: ["a"]).replacingOccurrences(of: #""kind":"playlist","id":"p""#, with: #""kind":"album","id":"al""#)
        try save(index: "{\(["a", "b"].map { Self.entry($0) }.joined(separator: ","))}", manifest: old)
        let version = Version()
        StubServer.start { _, path in
            if path == "/api/downloads" {
                let releases = #""releases":[{"id":"al","version":"1","default":true,"track_ids":["a"]},{"id":"copy","version":"\#(version.value)","default":false,"track_ids":["a","b"]}],"#
                return (200, OfflineTests.manifest(songs: ["a", "b"]).replacingOccurrences(of: #""kind":"playlist","id":"p","#, with: #""kind":"album","id":"al","# + releases))
            }
            if path.hasPrefix("/api/albums/al") { return (200, #"{"id":"al","title":"A","artists":[],"artwork_url":null,"tracks":[]}"#) }
            return (404, "{}")
        }
        let asked = { StubServer.requests.filter { $0.hasPrefix("GET /api/albums/al") }.sorted() }
        let d = downloads()
        XCTAssertEqual(d.collections.first?.releases, nil)
        d.api = api
        await d.sync()
        XCTAssertEqual(Set(d.stored.keys), ["a", "b"], "nothing that is here goes")
        XCTAssertEqual(d.collections.first?.trackCount, 2, "the whole album's")
        XCTAssertTrue(asked().contains("GET /api/albums/al"))
        XCTAssertEqual(asked().filter { $0.hasSuffix("?edition=copy") }.count, 1)
        await d.sync()
        XCTAssertEqual(asked().filter { $0.hasSuffix("?edition=copy") }.count, 1, "read once")
        version.value = "2"
        await d.sync()
        XCTAssertEqual(asked().filter { $0.hasSuffix("?edition=copy") }.count, 2, "and again after it changed")
    }

    func testACombinedSongKeepsItsDownload() async throws {
        for id in ["a", "b"] { try songFile(id) }
        try save(index: "{\(["a", "b"].map { Self.entry($0) }.joined(separator: ","))}", manifest: Self.manifest(songs: ["a", "b"]))
        // "b" went into "c", which plays the same file; "a" went into "d", which plays another one.
        let tracks = #"[{"track_id":"c","audio_file_id":"f-b","codec":"opus_mp4","ready":true,"stored":true,"stream_url":"/c","previous_ids":["b"]},"#
            + #"{"track_id":"d","audio_file_id":"f-d","codec":"opus_mp4","ready":false,"stored":false,"stream_url":"/d","previous_ids":["a"]}]"#
        let combined = #"{"device":{"id":"d1","name":"iPhone","platform":"iphone","download_codec":"opus_mp4"},"version":"w","collections":[],"tracks":\#(tracks),"unplayable":[]}"#
        StubServer.start { _, path in path == "/api/downloads" ? (200, combined) : (404, "{}") }
        let d = downloads()
        d.api = api
        await d.sync()
        XCTAssertEqual(Array(d.stored.keys), ["c"])
        XCTAssertEqual(d.stored["c"]?.file, "b.m4a")
        XCTAssertNotNil(d.local("c"))
        XCTAssertFalse(StubServer.requests.contains { $0.contains("/c") && $0.hasPrefix("GET /c") })
    }

    func testAFileThatIsNoMusicCountsAsDamaged() async throws {
        try songFile("a")
        try save(index: "{\(Self.entry("a"))}")
        let d = downloads()
        let broken = await d.isDamaged("a")
        XCTAssertTrue(broken)
        let unknown = await d.isDamaged("b")
        XCTAssertFalse(unknown)
    }

    func testAListThatSuddenlyLacksHundredsOfSongsWaits() async throws {
        let ids = (0..<150).map { "t\($0)" }
        for id in ids { try songFile(id) }
        try save(index: "{\(ids.map { Self.entry($0) }.joined(separator: ","))}", manifest: Self.manifest(songs: ids))
        StubServer.start { _, path in path == "/api/downloads" ? (200, OfflineTests.manifest(songs: [], collections: false)) : (404, "{}") }
        let d = downloads()
        d.api = api
        await d.sync()
        XCTAssertEqual(d.stored.count, 150)
        // Still so an hour later: then it is meant.
        defaults.set(Date().addingTimeInterval(-3700), forKey: "downloads.bigRemovalSince")
        await d.sync()
        XCTAssertEqual(d.stored.count, 0)
    }

    func testOneRefusedListenDoesNotLoseTheOthers() async throws {
        // Batches with "bad" in them are refused; the stub sees only the size, so it counts.
        let outbox = Outbox(folder: folder)
        let refuse = Counter(3) // a batch of 4, of 2, and the one alone
        StubServer.start { _, _ in refuse.take() ? (422, #"{"error":{"code":"unknown_track","message":"x"}}"#) : (200, "{}") }
        outbox.api = nil
        for i in 0..<4 {
            outbox.enqueue(PlaybackEvent(eventId: "e\(i)", playId: "p", type: "play_start", trackId: "t", positionMs: 0, clientTs: "x",
                                         context: nil, shuffle: false, repeat: "off", extra: nil))
        }
        outbox.api = api
        await outbox.flush()
        XCTAssertEqual(outbox.pending, 4, "halved, nothing dropped yet")
        await outbox.flush()
        XCTAssertEqual(outbox.pending, 4)
        await outbox.flush()
        XCTAssertEqual(outbox.pending, 3, "only the one that was refused alone")
        for _ in 0..<4 { await outbox.flush() }
        XCTAssertEqual(outbox.pending, 0)
    }

    func testWaitingEditsCanBeTakenBack() async throws {
        let log = EditLog(folder: folder)
        let song = { (id: String) in Track(id: id, title: id, artists: []) }
        StubServer.start { _, _ in (503, "{}") }
        // Nothing is signed in: the edits are put into the file by hand and read back.
        let first = Edits.addToPlaylist("p", tracks: ["a", "b", "c"].map(song), label: "Added")
        let second = Edits.removeFromPlaylist("p", itemIds: ["i"], label: "Removed")
        try JSONEncoder().encode([first, second]).write(to: folder.appendingPathComponent("pending-edits.json"))
        let again = EditLog(folder: folder)
        XCTAssertTrue(log.pending.isEmpty)
        XCTAssertEqual(again.pending.count, 2)
        again.dropPendingAdds("p", [1])
        XCTAssertEqual(again.pendingAdds("p").map(\.id), ["a", "c"])
        XCTAssertEqual(again.pending[0].body?["track_ids"]?.arrayValue?.compactMap(\.stringValue), ["a", "c"])
        XCTAssertTrue(again.withdraw(second.id))
        XCTAssertFalse(again.withdraw(second.id))
        XCTAssertEqual(again.pending.count, 1)
    }

    func testAnEndedSignInIsNoticed() async throws {
        StubServer.start { _, _ in (401, #"{"error":{"code":"unauthenticated","message":"Sign in."}}"#) }
        let api = api
        var told = 0
        api.onSignedOut = { told += 1 }
        _ = try? await api.raw("GET", "/api/library")
        XCTAssertEqual(told, 1)
    }
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    func set() { lock.withLock { on = true } }
    var isSet: Bool { lock.withLock { on } }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var left: Int
    init(_ n: Int) { left = n }
    func take() -> Bool { lock.withLock { guard left > 0 else { return false }; left -= 1; return true } }
}

/// A value a stub server's answer reads while the test changes it.
private final class Version: @unchecked Sendable {
    private let lock = NSLock()
    private var current = "1"
    var value: String {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }
}
