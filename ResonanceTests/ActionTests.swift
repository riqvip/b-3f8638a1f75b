import XCTest
@testable import Resonance

/// What the Shortcuts actions offer and do, on the demo library.
final class ActionTests: XCTestCase {
    func testChoicesKeepTheirKindInTheirID() throws {
        XCTAssertEqual(MusicChoice.liked.id, "liked")
        XCTAssertEqual(MusicChoice(kind: .mix, itemId: "artist-1:2", name: "M").id, "mix:artist-1:2")
        XCTAssertEqual(MusicChoice.parse("liked")?.kind, .liked)
        let mix = try XCTUnwrap(MusicChoice.parse("mix:artist-1:2"))
        XCTAssertEqual(mix.kind, .mix)
        XCTAssertEqual(mix.itemId, "artist-1:2")
        XCTAssertNil(MusicChoice.parse("liked:1"))
        XCTAssertNil(MusicChoice.parse("song:1"))
        XCTAssertNil(MusicChoice.parse("playlist:"))
    }

    func testSearchTakesEveryWordWithoutAccents() {
        XCTAssertTrue(ActionText.matches("Beyoncé Mix", "mix beyonce"))
        XCTAssertFalse(ActionText.matches("Beyoncé Mix", "mix adele"))
    }

    func testDevicesListThisIPhoneFirstThenOpenOnes() {
        func device(_ id: String, online: Bool, canPlay: Bool = true) -> Device {
            Device(id: id, name: id.uppercased(), kind: "desktop", online: online, canPlay: canPlay, playing: false)
        }
        let all = [device("off", online: false), device("me", online: true), device("pc", online: true), device("tab", online: true, canPlay: false)]
        XCTAssertEqual(DeviceChoice.list(all, me: "me").map(\.id), ["here", "pc", "off"])
        XCTAssertEqual(DeviceChoice.list([], me: nil).map(\.id), ["here"])
    }

    func testFoundMusicComesOnceAfterTheLibrarys() {
        let mine = [MusicChoice.liked, MusicChoice(kind: .artist, itemId: "a", name: "A")]
        let found = LibrarySearch(tracks: [], albums: [], artists: [ArtistSummary(id: "a", name: "A"), ArtistSummary(id: "b", name: "B")], playlists: [])
        XCTAssertEqual(MusicChoice.merged(mine, found).map(\.id), ["liked", "artist:a", "artist:b"])
    }

    func testPlaylistsOfTheSameNameSayHowManySongsTheyHave() {
        func playlist(_ id: String, _ name: String, _ songs: Int) -> PlaylistSummary { PlaylistSummary(id: id, name: name, trackCount: songs) }
        let lists = [playlist("1", "Gym", 12), playlist("2", "gym", 1), playlist("3", "Night", 5)]
        let items = MusicChoice.sections(playlists: lists, mixes: [], albums: [], artists: [])[0].items
        XCTAssertEqual(items.map(\.detail), [nil, "Playlist · 12 songs", "Playlist · 1 song", nil])
    }

    @MainActor
    private func demoModel() -> AppModel {
        let model = AppModel()
        model.connect(API(server: URL(string: "https://demo.invalid")!, token: "demo", demo: DemoData()))
        return model
    }

    @MainActor
    func testSignedOutSaysSo() async {
        let model = AppModel()
        guard !model.signedIn else { return }
        do {
            try await model.playPauseByAction(.toggle)
            XCTFail("should fail")
        } catch { XCTAssertEqual(error as? ActionError, .signedOut) }
    }

    @MainActor
    func testPlaysPausesAndSkips() async throws {
        let model = demoModel()
        do {
            _ = try await model.playingByAction()
            XCTFail("nothing plays yet")
        } catch { XCTAssertEqual(error as? ActionError, .nothingPlaying) }

        let playlists = await model.musicChoices().first { $0.title == "Playlists" }
        let choice = try XCTUnwrap(playlists?.items.last)
        XCTAssertEqual(choice.kind, .playlist)
        try await model.playByAction(choice, on: .here, shuffled: false)
        XCTAssertTrue(model.player.isPlaying)
        XCTAssertFalse(model.player.shuffle)
        XCTAssertEqual(model.player.context, choice.context)
        XCTAssertEqual(model.player.contextTitle, choice.name)
        let first = try XCTUnwrap(model.player.current)
        let playing = try await model.playingByAction()
        XCTAssertEqual(playing.song.id, first.id)
        XCTAssertEqual(playing.device, "This iPhone")

        try await model.playPauseByAction(.play)
        XCTAssertTrue(model.player.isPlaying)
        try await model.playPauseByAction(.toggle)
        XCTAssertFalse(model.player.isPlaying)
        try await model.playPauseByAction(.play)
        XCTAssertTrue(model.player.isPlaying)

        try await model.skipByAction(.next)
        XCTAssertEqual(model.player.index, 1)

        try await model.sleepByAction(.minutes, minutes: 20)
        XCTAssertNotNil(model.player.sleepAt)
        try await model.sleepByAction(.endOfSong, minutes: 20)
        XCTAssertTrue(model.player.sleepAtEndOfSong)
        XCTAssertNil(model.player.sleepAt)
        try await model.sleepByAction(.off, minutes: 20)
        XCTAssertFalse(model.player.sleepAtEndOfSong)

        try await model.playByAction(choice, on: .here, shuffled: true)
        XCTAssertTrue(model.player.shuffle)
        model.player.pause()
    }

    @MainActor
    func testSavedChoiceIsFoundAgain() async throws {
        let model = demoModel()
        let sections = await model.musicChoices()
        for section in sections {
            let choice = try XCTUnwrap(section.items.first)
            let again = await model.musicChoice(choice.id)
            XCTAssertEqual(again?.id, choice.id)
        }
        let liked = await model.musicChoice("liked")
        XCTAssertEqual(liked, .liked)
    }
}
