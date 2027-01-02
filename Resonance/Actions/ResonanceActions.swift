import AppIntents
import UIKit
import UniformTypeIdentifiers

// Resonance's own actions in the Shortcuts app, for Siri, automations and the Action button. Those
// that change the sound are `AudioPlaybackIntent`s: iOS runs them in the app and lets it start
// playing while it isn't on screen. The ones the widgets have buttons for are in `PlayerActions.swift`.

struct AddPlayingSongAction: AppIntent {
    static let title: LocalizedStringResource = "Add Playing Song to Playlist"
    static let description = IntentDescription("Adds the playing song to one of your playlists. A song that is already in it isn’t added twice.")

    @Parameter(title: "Playlist") var playlist: PlaylistChoice

    static var parameterSummary: some ParameterSummary { Summary("Add the playing song to \(\.$playlist)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let done = try await AppModel.shared.addPlayingByAction(to: playlist)
        return .result(dialog: "\(done)")
    }
}

nonisolated enum SleepChoice: String, AppEnum {
    case minutes, endOfSong, off
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Sleep Timer"
    static let caseDisplayRepresentations: [SleepChoice: DisplayRepresentation] = [
        .minutes: "After", .endOfSong: "At the end of the song", .off: "Never (timer off)",
    ]
}

struct SleepTimerAction: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Set Sleep Timer"
    static let description = IntentDescription("Stops the music after some minutes or at the end of the song.")

    @Parameter(title: "Stop", default: .minutes) var what: SleepChoice
    @Parameter(title: "Minutes", default: 30, inclusiveRange: (1, 720)) var minutes: Int

    static var parameterSummary: some ParameterSummary {
        When(\.$what, .equalTo, .minutes) {
            Summary("Stop the music \(\.$what) \(\.$minutes) minutes")
        } otherwise: {
            Summary("Stop the music \(\.$what)")
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await AppModel.shared.sleepByAction(what, minutes: minutes)
        return .result()
    }
}

struct MoveMusicAction: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Move Music to Device"
    static let description = IntentDescription("Moves what is playing, with its place and queue, to this iPhone or another device.",
                                               searchKeywords: ["transfer", "connect", "device"])

    @Parameter(title: "Device") var device: DeviceChoice

    static var parameterSummary: some ParameterSummary { Summary("Move the music to \(\.$device)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await AppModel.shared.moveByAction(to: device)
        return .result()
    }
}

/// What a shortcut gets to know about the playing song.
struct PlayingSong: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Playing Song"

    @Property(title: "Title") var title: String
    @Property(title: "Artist") var artist: String
    @Property(title: "Album") var album: String?
    @Property(title: "Cover") var cover: IntentFile?
    @Property(title: "Link") var link: URL?
    @Property(title: "Is Playing") var isPlaying: Bool
    @Property(title: "Device") var device: String

    init() {}

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "\(artist)") }
}

struct WhatIsPlayingAction: AppIntent {
    static let title: LocalizedStringResource = "Get Playing Song"
    static let description = IntentDescription("Gives the playing song’s title, artist, album, cover and a link to share.",
                                               searchKeywords: ["now playing", "current song"], resultValueName: "Playing Song")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<PlayingSong> & ProvidesDialog {
        let model = AppModel.shared
        let now = try await model.playingByAction()
        let link = Task { await model.actionLink(now.song) }
        let cover = if let path = now.song.artworkUrl { await ImageLoader.shared.load(path, pixels: 1024) } else { nil as UIImage? }
        let song = PlayingSong()
        song.title = now.song.title
        song.artist = now.song.artistLine
        song.album = now.song.album?.title
        song.isPlaying = now.playing
        song.device = now.device
        song.link = await link.value
        song.cover = cover?.jpegData(compressionQuality: 0.9).map { IntentFile(data: $0, filename: "Cover.jpg", type: .jpeg) }
        return .result(value: song, dialog: "\(now.song.title) by \(now.song.artistLine)")
    }
}

struct OpenMusicLinkAction: AppIntent {
    static let title: LocalizedStringResource = "Open Music Link"
    static let description = IntentDescription("Finds a song, album, artist or playlist link from Spotify, YouTube Music, Apple Music or Deezer in Resonance.",
                                               searchKeywords: ["Spotify", "YouTube", "URL"])
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Link") var link: URL

    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$link) in Resonance") }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard AppLink.opening(link) != nil else { throw ActionError("This isn’t a web link.") }
        AppModel.shared.searchFor(link.absoluteString)
        return .result()
    }
}

/// The ones Shortcuts shows by themselves under Resonance and Siri knows by name.
nonisolated struct ResonanceShortcuts: AppShortcutsProvider {
    static let shortcutTileColor: ShortcutTileColor = .grayGreen

    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PlayMusicAction(), phrases: ["Play \(\.$music) on \(.applicationName)", "Play music on \(.applicationName)"],
                    shortTitle: "Play Music", systemImageName: "play.fill")
        AppShortcut(intent: PlayPauseAction(), phrases: ["Play or pause \(.applicationName)"],
                    shortTitle: "Play or Pause", systemImageName: "playpause.fill")
        AppShortcut(intent: SkipSongAction(), phrases: ["Next song on \(.applicationName)", "Skip this song on \(.applicationName)"],
                    shortTitle: "Next Song", systemImageName: "forward.fill")
        AppShortcut(intent: LikeSongAction(), phrases: ["Like this song on \(.applicationName)", "Save this song on \(.applicationName)"],
                    shortTitle: "Like Song", systemImageName: "heart.fill")
        AppShortcut(intent: AddPlayingSongAction(), phrases: ["Add this song to a playlist on \(.applicationName)"],
                    shortTitle: "Add to Playlist", systemImageName: "text.badge.plus")
        AppShortcut(intent: WhatIsPlayingAction(), phrases: ["What's playing on \(.applicationName)"],
                    shortTitle: "What’s Playing", systemImageName: "music.note")
        AppShortcut(intent: MoveMusicAction(), phrases: ["Move my \(.applicationName) music"],
                    shortTitle: "Move Music", systemImageName: "hifispeaker.2.fill")
        AppShortcut(intent: SleepTimerAction(), phrases: ["Set a sleep timer on \(.applicationName)"],
                    shortTitle: "Sleep Timer", systemImageName: "moon.zzz.fill")
        AppShortcut(intent: RemindAction(), phrases: ["Remind me about this song on \(.applicationName)", "Remind me of this song on \(.applicationName)",
                                                      "Set a reminder for this song on \(.applicationName)"],
                    shortTitle: "Remind Me", systemImageName: "bell.fill")
    }
}
