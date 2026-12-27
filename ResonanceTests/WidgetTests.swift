import XCTest
@testable import Resonance

/// What the app writes for the widgets, on the demo library.
final class WidgetTests: XCTestCase {
    private func folder() throws -> WidgetShare {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("widgets-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return WidgetShare(folder: folder)
    }

    func testTheGroupIsNamedAfterTheSignedApp() {
        XCTAssertEqual(WidgetShare.names(bundle: "com.riqvip.resonance.TEAM", given: []), ["group.com.riqvip.resonance.TEAM"])
        XCTAssertEqual(WidgetShare.names(bundle: "com.riqvip.resonance.TEAM.widgets", given: []), ["group.com.riqvip.resonance.TEAM"])
        XCTAssertEqual(WidgetShare.names(bundle: "a.b", given: ["group.x"]).first, "group.x")
    }

    func testASongStopsByItselfAfterItsEnd() {
        let now = Date()
        var song = WidgetSong(id: "1", title: "T", artist: "A", playing: true, saved: false, endsAt: now.addingTimeInterval(100))
        XCTAssertTrue(song.at(now.addingTimeInterval(150)).playing)
        XCTAssertFalse(song.at(now.addingTimeInterval(161)).playing)
        let same = song
        song.endsAt = now.addingTimeInterval(102)
        XCTAssertTrue(song.looksLike(same))
        song.endsAt = now.addingTimeInterval(130)
        XCTAssertFalse(song.looksLike(same))
        song = same
        song.saved = true
        XCTAssertFalse(song.looksLike(same))
    }

    func testCoversNothingShowsAreRemoved() throws {
        let share = try folder()
        for file in ["a", "b"] { try share.write(cover: Data([1]), file) }
        share.prune(keeping: ["a"])
        XCTAssertTrue(share.hasCover("b"), "a new one may be on screen")
        share.prune(keeping: ["a"], olderThan: 0)
        XCTAssertTrue(share.hasCover("a"))
        XCTAssertFalse(share.hasCover("b"))
    }

    @MainActor
    func testFollowsThePlayerAndEmptiesOnSignOut() async throws {
        let share = try folder()
        let model = AppModel()
        model.connect(API(server: URL(string: "https://demo.invalid")!, token: "demo", demo: DemoData()))
        await model.restored?.value
        var drawn: [String] = []
        let feed = WidgetFeed(model: model, share: share) { drawn += $0 }
        let tracks = try await model.api!.likedTracks().map(\.track)
        model.player.play(tracks, at: 0, context: PlayContext(type: "liked"), title: "Liked Songs")
        feed.publish()
        let first = try XCTUnwrap(share.song())
        XCTAssertEqual(first.id, tracks[0].id)
        XCTAssertTrue(first.playing)
        XCTAssertNil(first.device)
        XCTAssertTrue(drawn.contains(WidgetShare.Kind.playPause))
        drawn = []
        feed.publish()
        XCTAssertEqual(drawn, [], "nothing changed")
        model.player.pause()
        feed.publish()
        XCTAssertEqual(share.song()?.playing, false)
        await model.library.refresh(model.api!)
        await feed.writeLibrary()
        XCTAssertEqual(share.music().first?.id, "liked")
        feed.clear()
        XCTAssertNil(share.song())
        XCTAssertEqual(share.music(), [])
    }
}
