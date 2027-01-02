import AppIntents
import Foundation

nonisolated enum RemindWhat: String, AppEnum {
    case playing, music
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Reminder About"
    static let caseDisplayRepresentations: [RemindWhat: DisplayRepresentation] = [.playing: "the playing song", .music: "music I pick"]
}

nonisolated enum RemindWhen: String, AppEnum {
    case time, minutes, open
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Reminder Time"
    static let caseDisplayRepresentations: [RemindWhen: DisplayRepresentation] = [
        .time: "at a time", .minutes: "in some minutes", .open: "the next time I open Resonance",
    ]
}

/// "Remind me about this song on Resonance": Siri asks for the time. Without the app's name Apple's
/// Reminders takes the sentence.
struct RemindAction: AppIntent {
    static let title: LocalizedStringResource = "Remind Me About Music"
    static let description = IntentDescription("Reminds you on this iPhone about the playing song, or an album, artist, playlist or mix.",
                                               searchKeywords: ["reminder", "notification", "later"])

    @Parameter(title: "About", default: .playing) var what: RemindWhat
    @Parameter(title: "Music") var music: MusicChoice?
    @Parameter(title: "When", default: .time) var when: RemindWhen
    @Parameter(title: "Time") var time: Date?
    @Parameter(title: "Minutes", default: 60, inclusiveRange: (1, 43_200)) var minutes: Int
    @Parameter(title: "Note") var note: String?

    static var parameterSummary: some ParameterSummary {
        Switch(\.$when) {
            Case(.time) {
                When(\.$what, .equalTo, .music) {
                    Summary("Remind me about \(\.$what) \(\.$music) \(\.$when) \(\.$time)") { \.$note }
                } otherwise: {
                    Summary("Remind me about \(\.$what) \(\.$when) \(\.$time)") { \.$note }
                }
            }
            Case(.minutes) {
                When(\.$what, .equalTo, .music) {
                    Summary("Remind me about \(\.$what) \(\.$music) \(\.$when) \(\.$minutes)") { \.$note }
                } otherwise: {
                    Summary("Remind me about \(\.$what) \(\.$when) \(\.$minutes)") { \.$note }
                }
            }
            DefaultCase {
                When(\.$what, .equalTo, .music) {
                    Summary("Remind me about \(\.$what) \(\.$music) \(\.$when)") { \.$note }
                } otherwise: {
                    Summary("Remind me about \(\.$what) \(\.$when)") { \.$note }
                }
            }
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = AppModel.shared
        let target: ReminderTarget
        switch what {
        case .playing: target = ReminderTarget(try await model.playingByAction().song)
        case .music:
            let picked = if let music { music } else { try await $music.requestValue("What should I remind you about?") }
            target = picked.reminder
        }
        let at: Date?
        switch when {
        case .time:
            let picked = if let time { time } else { try await $time.requestValue("When should I remind you?") }
            at = picked
        case .minutes: at = Date().addingTimeInterval(Double(minutes) * 60)
        case .open: at = nil
        }
        return .result(dialog: "\(try await model.remindByAction(target, at: at, note: note ?? ""))")
    }
}

extension MusicChoice {
    var reminder: ReminderTarget {
        let kind: ReminderTarget.Kind = switch self.kind {
        case .liked: .liked
        case .playlist: .playlist
        case .mix: .mix
        case .album: .album
        case .artist: .artist
        }
        return ReminderTarget(kind: kind, id: itemId, title: name, subtitle: detail ?? self.kind.label, artwork: artwork)
    }
}

extension AppModel {
    /// Says when it will be.
    func remindByAction(_ target: ReminderTarget, at: Date?, note: String) async throws -> String {
        guard signedIn else { throw ActionError.signedOut }
        if let at, at <= Date() { throw ActionError("That time has already passed.") }
        try await reminders.addByAction(target, at: at, note: note)
        guard let at else { return "I’ll remind you about \(target.title) the next time you open Resonance." }
        return "I’ll remind you about \(target.title): \(ReminderText.moment(at))."
    }
}
