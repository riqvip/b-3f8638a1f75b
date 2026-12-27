import AppIntents
import SwiftUI
import WidgetKit

/// Control Center, the Lock Screen's two corners and the Action button.
struct PlayPauseControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WidgetShare.Kind.playPause, provider: PlayingProvider()) { playing in
            ControlWidgetToggle("Resonance", isOn: playing, action: PlayingSwitchAction()) { on in
                Label(on ? "Playing" : "Paused", systemImage: on ? "pause.fill" : "play.fill")
            }
            .tint(.white)
        }
        .displayName("Play or Pause")
        .description("Plays or pauses Resonance, also on another device.")
    }
}

nonisolated struct PlayingProvider: ControlValueProvider {
    var previewValue: Bool { true }
    func currentValue() async throws -> Bool { WidgetShare.group?.song()?.at(.now).playing ?? false }
}

struct NextSongControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WidgetShare.Kind.next) {
            ControlWidgetButton(action: SkipSongAction(.next)) { Label("Next Song", systemImage: "forward.end.fill") }
        }
        .displayName("Next Song")
        .description("Skips to the next song in Resonance.")
    }
}

struct LikeSongControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WidgetShare.Kind.like) {
            ControlWidgetButton(action: LikeSongAction(.like)) { Label("Like Song", systemImage: "heart.fill") }
        }
        .displayName("Like Song")
        .description("Saves the playing song where your save button does.")
    }
}

struct PlayMusicControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: WidgetShare.Kind.play, intent: PlayControlSettings.self) { settings in
            let music = settings.music ?? .liked
            ControlWidgetButton(action: PlayMusicAction(music)) { Label("Play \(music.name)", systemImage: "music.note.list") }
        }
        .displayName("Play Music")
        .description("Plays a playlist, mix, album or artist you pick.")
        .promptsForUserConfiguration()
    }
}
