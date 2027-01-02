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
        let heart = SpokenMusic("my heart playlist")
        let sign = try XCTUnwrap(heart.score("<3", kind: .playlist))
        XCTAssertGreaterThan(try XCTUnwrap(heart.score("Heart", kind: .playlist)), sign)
        XCTAssertGreaterThan(sign, try XCTUnwrap(heart.score("Heart Songs", kind: .playlist)))
        XCTAssertNil(SpokenMusic("heart").score("<4", kind: .playlist))
        XCTAssertEqual(SpokenMusic("chill wave").score("Chillwave", kind: .playlist), 100)
    }

    func testYoursComesBeforeAnythingElseOfThatName() {
        XCTAssertGreaterThan(SpokenMusic.rank(.album, mine: true), SpokenMusic.rank(.artist, mine: false), "an album you saved, a band you never heard of")
        XCTAssertGreaterThan(SpokenMusic.rank(.album, mine: true), SpokenMusic.rank(.playlist, mine: false))
        XCTAssertGreaterThan(SpokenMusic.rank(.playlist, mine: true), SpokenMusic.rank(.song, mine: true))
        XCTAssertLessThan(SpokenMusic.rank(.playlist, mine: true), 20, "a name with its artist still wins")
    }

    func testSignsAndEmojiAreReadAsWords() {
        XCTAssertEqual(SpokenMusic.otherNames("<3").first, "heart")
        XCTAssertEqual(SpokenMusic.otherNames("Songs <3").first, "Songs heart")
        XCTAssertEqual(SpokenMusic.otherNames("</3"), ["broken heart"])
        XCTAssertEqual(SpokenMusic.otherNames("🔥"), ["fire"])
        XCTAssertEqual(SpokenMusic.otherNames("Gym ❤️"), ["Gym heart"])
        XCTAssertEqual(SpokenMusic.otherNames("Night Vibes"), [])
        XCTAssertEqual(SpokenMusic.otherNames("1989"), [])
        XCTAssertEqual(SpokenMusic("my fire playlist").score("🔥", kind: .playlist), 132)
        XCTAssertEqual(SpokenMusic("gym").score("Gym 🔥", kind: .playlist), 100)
        XCTAssertEqual(SpokenMusic("gym fire").score("Gym 🔥", kind: .playlist), 92)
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

    @MainActor
    func testThisSongIsLikedAddedAndFollowedByMoreLikeIt() async throws {
        let model = AppModel()
        model.connect(API(server: URL(string: "https://demo.invalid")!, token: "demo", demo: DemoData()))
        do {
            try await model.stationForSiri()
            XCTFail("nothing plays yet")
        } catch { XCTAssertEqual(error as? ActionError, .nothingPlaying) }
        let sections = await model.musicChoices()
        let lists = try XCTUnwrap(sections.first { $0.title == "Playlists" }?.items)
        let list = try XCTUnwrap(lists.last)
        try await model.playByAction(list, on: .here, shuffled: false)
        let song = try XCTUnwrap(model.player.current)

        try await model.saveForSiri(SiriMusic(song), true)
        try await model.addForSiri(SiriMusic(song), to: SiriPlaylist(id: "liked", title: "Liked Songs", mix: false))
        XCTAssertTrue(model.isLiked(song.id))
        try await model.addForSiri(SiriMusic(song), to: SiriPlaylist(id: list.id, title: list.name, mix: false))
        do {
            try await model.addForSiri(SiriMusic(song), to: SiriPlaylist(id: "mix:1", title: "Mix", mix: true))
            XCTFail("a mix takes no songs")
        } catch { XCTAssertTrue(error is ActionError) }

        try await model.stationForSiri()
        XCTAssertEqual(model.player.current?.id, song.id, "the playing song goes on")
        XCTAssertEqual(model.player.context, PlayContext(type: "radio", id: song.id))
        XCTAssertFalse(model.player.upcoming.contains { $0.track.id == song.id })
        XCTAssertTrue(model.player.isPlaying)

        try await model.playByAction(list, on: .here, shuffled: false)
        let started = model.player.currentEntry?.uid
        try await model.playForSiri(SiriMusic(song), shuffled: false, repeated: false, queue: nil)
        XCTAssertEqual(model.player.currentEntry?.uid, started, "it doesn’t start over")
        XCTAssertEqual(model.player.context, PlayContext(type: "radio", id: song.id))
        model.player.pause()
    }

    @MainActor
    func testWhichPlaylistFindsOnlyPlaylists() async throws {
        let model = AppModel()
        model.connect(API(server: URL(string: "https://demo.invalid")!, token: "demo", demo: DemoData()))
        let sections = await model.musicChoices()
        let list = try XCTUnwrap(sections.first { $0.title == "Playlists" }?.items.last)
        let found = try await model.siriMusic(said: list.name, only: .playlist)
        XCTAssertEqual(found.first?.id, list.id)
        for music in found { guard case .playlist = music else { return XCTFail("\(music.id)") } }
        let none = try await model.siriMusic(said: "playlist", only: .artist)
        XCTAssertFalse(none.contains { if case .artist = $0 { false } else { true } })
    }
}
