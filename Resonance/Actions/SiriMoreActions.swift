import AppIntents
import Foundation
import MediaPlayer

// What Siri can do besides "play …", in the shapes Apple gives (`.audio` schemas). "This song" is
// whatever `SiriSong.nowPlaying` named in the iPhone's player. Only for Siri: the Shortcuts app has
// Resonance's own actions for the same.

/// "Add this song to my gym playlist."
@AppIntent(schema: .audio.addToPlaylist)
struct SiriAddToPlaylistAction {
    static let isAssistantOnly = true

    var audioEntity: SiriMusic
    var playlist: SiriPlaylist

    @MainActor
    func perform() async throws -> some IntentResult {
        try await AppModel.shared.addForSiri(audioEntity, to: playlist)
        return .result()
    }
}

/// "Add this song to my library."
@AppIntent(schema: .audio.addToLibrary)
struct SiriSaveAction {
    static let isAssistantOnly = true

    var audioEntity: SiriMusic

    @MainActor
    func perform() async throws -> some IntentResult {
        try await AppModel.shared.saveForSiri(audioEntity, true)
        return .result()
    }
}

@AppEnum(schema: .audio.affinityState)
enum SiriLiking: String {
    case like
    case dislike
    case unset

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.like: "Like", .dislike: "Dislike", .unset: "Unset"]
}

/// "I like this song", "unlike this song". Resonance has no dislike, and taking a song out of its
/// playlist for it would lose its place and date there.
@AppIntent(schema: .audio.updateAudioAffinity)
struct SiriLikeAction {
    static let isAssistantOnly = true

    var affinityState: SiriLiking
    var target: SiriMusic

    @MainActor
    func perform() async throws -> some IntentResult {
        guard affinityState != .dislike else {
            throw ActionError("Resonance has no dislike. To take the song out of your likes, say “unlike this song”.")
        }
        try await AppModel.shared.saveForSiri(target, affinityState == .like)
        return .result()
    }
}

/// "Play more like this."
@AppIntent(schema: .audio.createStation)
struct SiriStationAction: AudioStartingIntent {
    static let isAssistantOnly = true

    @MainActor
    func perform() async throws -> some IntentResult {
        try await AppModel.shared.stationForSiri()
        return .result()
    }
}

extension SiriSong {
    /// Goes with the song into the iPhone's player, so Siri knows what "this song" is.
    static func nowPlaying(_ trackId: String) -> [MPAppEntityIdentifier] {
        [MPAppEntityIdentifier(entityIdentifier: EntityIdentifier(for: SiriSong.self, identifier: "song:\(trackId)"))].compactMap(\.self)
    }
}
