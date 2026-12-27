import XCTest
@testable import Resonance

/// What "play …" finds.
final class SiriTests: XCTestCase {
    func testTakesTheRequestApart() {
        XCTAssertEqual(SpokenMusic("Play my gym playlist").words, ["gym"])
        XCTAssertEqual(SpokenMusic("Play my gym playlist").kind, .playlist)
        XCTAssertEqual(SpokenMusic("the album Volume Beta").words, ["volume", "beta"])
        XCTAssertEqual(SpokenMusic("songs by M83").kind, .artist)
        XCTAssertEqual(SpokenMusic("songs by M83").words, ["m83"])
        let song = SpokenMusic("Reunion by M83")
        XCTAssertEqual(song.name, ["reunion"])
        XCTAssertEqual(song.by, ["m83"])
        XCTAssertEqual(song.terms, "reunion m83")
        XCTAssertEqual(SpokenMusic("Daily Mix 1").words, ["daily", "mix", "1"])
        XCTAssertEqual(SpokenMusic("<3").words, ["<3"])
        XCTAssertEqual(SpokenMusic("playlist").words, ["playlist"])
    }

    func testTheVeryNameWins() throws {
        let said = SpokenMusic("Stand by Me")
        XCTAssertEqual(said.score("Stand by Me", artist: "Ben E. King", kind: .song), 100)
        let by = SpokenMusic("Reunion by M83")
        let right = try XCTUnwrap(by.score("Reunion", artist: "M83", kind: .song))
        XCTAssertGreaterThan(right, try XCTUnwrap(by.score("Reunion (Live)", artist: "M83", kind: .song)))
        XCTAssertNil(by.score("Reunion", artist: "Somebody Else", kind: .song))
        XCTAssertNil(by.score("Midnight City", artist: "M83", kind: .song))
        let gym = SpokenMusic("gym playlist")
        XCTAssertGreaterThan(try XCTUnwrap(gym.score("Gym", kind: .playlist)), try XCTUnwrap(gym.score("Gym", kind: .song)))
        XCTAssertEqual(SpokenMusic("beyonce").score("Beyoncé", kind: .artist), 100)
        XCTAssertEqual(SpokenMusic("my heart playlist").score("<3", kind: .playlist), 100)
        XCTAssertNil(SpokenMusic("heart").score("<4", kind: .playlist))
        XCTAssertEqual(SpokenMusic("chill wave").score("Chillwave", kind: .playlist), 100)
    }

    func testOnlyListsAreToldToSiri() {
        XCTAssertEqual(MusicChoice(PlayContext(type: "playlist", id: "1"), title: "Gym")?.id, "playlist:1")
        XCTAssertEqual(MusicChoice(PlayContext(type: "liked"), title: "Liked Songs")?.id, "liked")
        XCTAssertNil(MusicChoice(PlayContext(type: "search", id: "q"), title: nil))
        XCTAssertNil(MusicChoice(PlayContext(type: "album"), title: "No ID"))
    }

    @MainActor
    func testFindsAndPlays() async throws {
        let model = AppModel()
        model.connect(API(server: URL(string: "https://demo.invalid")!, token: "demo", demo: DemoData()))
        let nothing = try await model.siriAnything()
        XCTAssertEqual(nothing.count, 1, "something to start with")
        let sections = await model.musicChoices()
        let list = try XCTUnwrap(sections.first { $0.title == "Playlists" }?.items.last)
        let found = try await model.siriMusic(said: "play my \(list.name) playlist")
        XCTAssertEqual(found.first?.id, list.id)
        try await model.playForSiri(XCTUnwrap(found.first), shuffled: false, repeated: true, queue: nil)
        XCTAssertEqual(model.player.context, list.context)
        XCTAssertEqual(model.player.repeatMode, .all)
        model.player.pause()
        let on = try await model.siriAnything()
        XCTAssertEqual(on.first?.id, AppModel.siriLastQueue)
        try await model.playForSiri(XCTUnwrap(on.first), shuffled: false, repeated: false, queue: nil)
        XCTAssertTrue(model.player.isPlaying)
        model.player.pause()
    }
}
