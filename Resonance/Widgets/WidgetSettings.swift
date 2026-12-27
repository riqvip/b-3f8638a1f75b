import AppIntents
import WidgetKit

// Also part of the app, which reads what was picked to have its covers ready.

/// Edit Widget on the Playlists widget. The small size plays the first one.
struct PlaylistsWidgetSettings: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Playlists"
    static let description = IntentDescription("Plays a playlist, mix, album or artist on this iPhone.")

    @Parameter(title: "First") var first: MusicChoice?
    @Parameter(title: "Second") var second: MusicChoice?
    @Parameter(title: "Third") var third: MusicChoice?
    @Parameter(title: "Fourth") var fourth: MusicChoice?

    static var parameterSummary: some ParameterSummary {
        When(widgetFamily: .equalTo, .systemSmall) {
            Summary { \.$first }
        } otherwise: {
            Summary {
                \.$first
                \.$second
                \.$third
                \.$fourth
            }
        }
    }

    var picked: [MusicChoice?] { [first, second, third, fourth] }
}

/// The Play button of Control Center: what it plays.
struct PlayControlSettings: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Play"
    static let description = IntentDescription("Plays a playlist, mix, album or artist on this iPhone.")

    @Parameter(title: "Music") var music: MusicChoice?
}
