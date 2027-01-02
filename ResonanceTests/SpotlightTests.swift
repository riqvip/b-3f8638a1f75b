import XCTest
@testable import Resonance

/// What of the library the iPhone's search finds.
final class SpotlightTests: XCTestCase {
    private actor Phone {
        private(set) var items: [String: SpotlightItem] = [:]
        private(set) var writes = 0
        func add(_ new: [SpotlightItem]) { for item in new { items[item.id] = item }; writes += new.count }
        func remove(_ ids: [String]) { for id in ids { items[id] = nil } }
        func clear() { items = [:] }
    }

    @MainActor
    func testWritesOnlyWhatChanged() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("spotlight-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        let phone = Phone()
        let index = SpotlightIndex(add: { await phone.add($0) }, remove: { await phone.remove($0) }, clear: { await phone.clear() })
        var online = false
        func feed() -> SpotlightFeed { SpotlightFeed(index: index, file: file) { _ in online ? Data([1]) : nil } }
        let heart = MusicChoice(kind: .playlist, itemId: "1", name: "<3", artwork: "/cover")
        let album = MusicChoice(kind: .album, itemId: "2", name: "Volume Beta", detail: "Album · C418")

        let first = feed()
        first.update([.liked, heart, album])
        await first.finished()
        var found = await phone.items
        XCTAssertEqual(found.keys.sorted(), ["album:2", "liked", "playlist:1"])
        XCTAssertTrue(try XCTUnwrap(found["playlist:1"]).otherNames.contains("heart"), "nobody types <3")
        XCTAssertEqual(found["playlist:1"]?.title, "<3 (heart)")
        XCTAssertEqual(found["album:2"]?.title, "Volume Beta")
        XCTAssertNil(found["playlist:1"]?.cover)

        // The next start, still without its cover, then with it.
        let second = feed()
        second.update([.liked, heart, album])
        await second.finished()
        var writes = await phone.writes
        XCTAssertEqual(writes, 3, "nothing new")
        online = true
        second.update([.liked, heart, album])
        await second.finished()
        writes = await phone.writes
        XCTAssertEqual(writes, 4, "only the cover that was missing")

        second.update([.liked, album])
        await second.finished()
        found = await phone.items
        XCTAssertEqual(found.keys.sorted(), ["album:2", "liked"])
        second.update([])
        await second.finished()
        found = await phone.items
        XCTAssertEqual(found.count, 2, "a library that didn’t load empties nothing")

        second.clear()
        await second.finished()
        found = await phone.items
        XCTAssertTrue(found.isEmpty)
    }

    @MainActor
    func testATappedLineOpensItsPage() {
        let model = AppModel()
        model.connect(API(server: URL(string: "https://demo.invalid")!, token: "demo", demo: DemoData()))
        model.open(found: "nonsense")
        XCTAssertTrue(model.libraryPath.isEmpty)
        model.open(found: "playlist:1")
        XCTAssertEqual(model.tab, .library)
        XCTAssertEqual(model.libraryPath.count, 1)
    }
}
