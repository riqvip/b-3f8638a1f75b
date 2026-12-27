import AppIntents

// The actions behind the buttons of the widgets and Control Center, which have this file too. As
// `AudioPlaybackIntent`s they always run in the app, also when it is closed.

struct PlayMusicAction: AudioPlaybackIntent, PredictableIntent {
    static let title: LocalizedStringResource = "Play Music"
    static let description = IntentDescription("Plays a playlist, mix, album or artist on this iPhone or on another device.",
                                               searchKeywords: ["playlist", "album", "artist", "mix", "shuffle"])

    @Parameter(title: "Music", requestValueDialog: "What do you want to play?") var music: MusicChoice
    @Parameter(title: "Device", description: "Where it plays.") var device: DeviceChoice
    @Parameter(title: "Shuffle", default: false) var shuffle: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$music) on \(\.$device)") { \.$shuffle }
    }

    /// How the Siri Suggestions widget offers it.
    static var predictionConfiguration: some IntentPredictionConfiguration {
        IntentPrediction(parameters: (\Self.$music)) { music in
            DisplayRepresentation(title: "Play \(music.name)")
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await AppModel.shared.playByAction(music, on: device, shuffled: shuffle)
        return .result()
    }
}

nonisolated enum PlayPauseChoice: String, AppEnum {
    case toggle, play, pause
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Play or Pause"
    static let caseDisplayRepresentations: [PlayPauseChoice: DisplayRepresentation] = [
        .toggle: "Play or Pause", .play: "Play", .pause: "Pause",
    ]
}

struct PlayPauseAction: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play or Pause"
    static let description = IntentDescription("Plays or pauses what is in the player, also when that is another device.",
                                               searchKeywords: ["resume", "stop"])

    @Parameter(title: "Action", default: .toggle) var what: PlayPauseChoice

    static var parameterSummary: some ParameterSummary { Summary("\(\.$what) the music") }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await AppModel.shared.playPauseByAction(what)
        return .result()
    }
}

nonisolated enum SkipChoice: String, AppEnum {
    case next, previous
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Song"
    static let caseDisplayRepresentations: [SkipChoice: DisplayRepresentation] = [.next: "Next", .previous: "Previous"]
}

struct SkipSongAction: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Skip Song"
    static let description = IntentDescription("Goes to the next or the previous song.", searchKeywords: ["next", "previous"])

    @Parameter(title: "Song", default: .next) var direction: SkipChoice

    static var parameterSummary: some ParameterSummary { Summary("Skip to the \(\.$direction) song") }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await AppModel.shared.skipByAction(direction)
        return .result()
    }
}

nonisolated enum LikeChoice: String, AppEnum {
    case like, unlike, toggle
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Like or Unlike"
    static let caseDisplayRepresentations: [LikeChoice: DisplayRepresentation] = [
        .like: "Like", .unlike: "Unlike", .toggle: "Like or Unlike",
    ]
}

struct LikeSongAction: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Like Playing Song"
    static let description = IntentDescription("Saves the playing song where your save button does: Liked Songs or the playlist you chose.",
                                               searchKeywords: ["save", "heart", "favorite"])

    @Parameter(title: "Action", default: .like) var what: LikeChoice

    static var parameterSummary: some ParameterSummary { Summary("\(\.$what) the playing song") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let done = try await AppModel.shared.likeByAction(what)
        return .result(dialog: "\(done)")
    }
}

/// What the Play or Pause switch of Control Center sets: on is playing.
struct PlayingSwitchAction: SetValueIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play or Pause"
    static let isDiscoverable = false

    @Parameter(title: "Playing") var value: Bool

    @MainActor
    func perform() async throws -> some IntentResult {
        try await AppModel.shared.playPauseByAction(value ? .play : .pause)
        return .result()
    }
}

extension PlayMusicAction {
    init(_ music: MusicChoice) {
        self.init()
        self.music = music
        device = .here
        shuffle = false
    }
}

extension PlayPauseAction {
    init(_ what: PlayPauseChoice) {
        self.init()
        self.what = what
    }
}

extension SkipSongAction {
    init(_ direction: SkipChoice) {
        self.init()
        self.direction = direction
    }
}

extension LikeSongAction {
    init(_ what: LikeChoice) {
        self.init()
        self.what = what
    }
}
