import Foundation
import XCTest
@testable import Resonance

final class LibraryScrubberTests: XCTestCase {
    private let locale = Locale(identifier: "en_US")
    private let timeZone = TimeZone(identifier: "UTC")!

    private func label(_ sort: String, _ item: LibraryScrubItem) -> String? {
        LibraryScrubber.label(sort: sort, item: item, locale: locale, timeZone: timeZone)
    }

    func testRecentsShowsLastPlayedMonthAndYear() {
        let item = LibraryScrubItem(name: "Pogo", lastPlayedAt: "2026-12-15T10:00:00Z", addedAt: "2025-01-02T10:00:00Z")
        XCTAssertEqual(label("recents", item), "Dec 2026")
    }

    func testRecentsFallsBackToAddedWhenNeverPlayed() {
        let item = LibraryScrubItem(name: "Pogo", addedAt: "2026-03-09T10:00:00.500Z")
        XCTAssertEqual(label("recents", item), "Mar 2026")
    }

    func testRecentlyAddedUsesAddedMonthAndYear() {
        let item = LibraryScrubItem(name: "Glass Harbor", lastPlayedAt: "2026-12-15T10:00:00Z", addedAt: "2026-02-01T10:00:00Z")
        XCTAssertEqual(label("added", item), "Feb 2026")
    }

    func testRecentlyAddedFallsBackToLastPlayedWithoutAddedDate() {
        let item = LibraryScrubItem(name: "Liked Songs", lastPlayedAt: "2026-07-04T10:00:00Z")
        XCTAssertEqual(label("added", item), "Jul 2026")
    }

    func testCustomOrderUsesRecentsLabels() {
        let item = LibraryScrubItem(name: "Pogo", lastPlayedAt: "2026-06-01T10:00:00Z")
        XCTAssertEqual(label("custom", item), "Jun 2026")
    }

    func testAlphabeticalUsesFirstLetterOrHash() {
        XCTAssertEqual(label("alpha", LibraryScrubItem(name: "glass harbor")), "G")
        XCTAssertEqual(label("alpha", LibraryScrubItem(name: "  élan")), "É")
        XCTAssertEqual(label("alpha", LibraryScrubItem(name: "3 Doors Down")), "#")
        XCTAssertEqual(label("alpha", LibraryScrubItem(name: "†††")), "#")
        XCTAssertEqual(label("alpha", LibraryScrubItem(name: "  ")), "#")
    }

    func testCreatorUsesCreatorInitialAndFallsBackToName() {
        XCTAssertEqual(label("creator", LibraryScrubItem(name: "Glass Harbor", creator: "velvet static")), "V")
        XCTAssertEqual(label("creator", LibraryScrubItem(name: "Late Night Drive", creator: "")), "L")
        XCTAssertEqual(label("creator", LibraryScrubItem(name: "1999", creator: "")), "#")
    }

    func testMissingOrBadDatesGiveNoLabel() {
        XCTAssertNil(label("recents", LibraryScrubItem(name: "Liked Songs")))
        XCTAssertNil(label("added", LibraryScrubItem(name: "Liked Songs")))
        XCTAssertNil(label("recents", LibraryScrubItem(name: "Pogo", lastPlayedAt: "not a date")))
    }

    func testScrollMetricsProgressAndRange() {
        var metrics = LibraryScrollMetrics()
        metrics.offsetY = -120
        metrics.topInset = 120
        metrics.bottomInset = 80
        metrics.containerHeight = 800
        metrics.contentHeight = 1800
        XCTAssertTrue(metrics.canScroll)
        XCTAssertEqual(metrics.maxOffset, 1200, accuracy: 0.01)
        XCTAssertEqual(metrics.progress, 0, accuracy: 0.001)
        metrics.offsetY = 480
        XCTAssertEqual(metrics.progress, 0.5, accuracy: 0.001)
        metrics.offsetY = 1080
        XCTAssertEqual(metrics.progress, 1, accuracy: 0.001)
    }

    func testRecentSearchStoreKeepsNewestTwentyAndDeduplicates() {
        var items: [LibraryRecent] = []
        for i in 0..<25 {
            let item = LibraryRecent(kind: "playlist", refId: "p\(i)", title: "P\(i)", subtitle: "Playlist")
            items = LibraryRecentStore.adding(item, to: items)
        }
        XCTAssertEqual(items.count, 20)
        XCTAssertEqual(items.first?.refId, "p24")
        let again = LibraryRecent(kind: "playlist", refId: "p10", title: "P10", subtitle: "Playlist")
        let moved = LibraryRecentStore.adding(again, to: items)
        XCTAssertEqual(moved.count, 20)
        XCTAssertEqual(moved.first?.refId, "p10")
        XCTAssertEqual(moved.filter { $0.refId == "p10" }.count, 1)
        XCTAssertEqual(LibraryRecentStore.removing(moved[0], from: moved).count, 19)
    }

    /// Searching found nothing that is in a folder (owner, 2026-12-28).
    func testSearchLooksIntoFolders() {
        XCTAssertFalse(LibraryView.lists(in: "f1", flat: false))
        XCTAssertTrue(LibraryView.lists(in: "f1", flat: true))
        XCTAssertTrue(LibraryView.lists(in: nil, flat: false))
    }
}
