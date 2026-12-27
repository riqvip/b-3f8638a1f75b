import Foundation

/// The actions and lists shared with the app ask `AppModel` for everything. In the widgets this one
/// answers: lists come from the shared folder, and actions never run here (iOS runs them in the app).
final class AppModel {
    static let shared = AppModel()

    private var known: [WidgetMusic] { WidgetShare.group?.music() ?? [] }

    func musicChoices() async -> [(title: String, items: [MusicChoice])] {
        var titles: [String] = []
        for music in known where !titles.contains(music.section) { titles.append(music.section) }
        return titles.map { title in (title, known.filter { $0.section == title }.compactMap(MusicChoice.init)) }
    }

    func musicChoices(matching search: String) async -> [MusicChoice] {
        let words = search.split(separator: " ")
        return known.filter { music in words.allSatisfy { "\(music.name) \(music.detail ?? "")".localizedStandardContains($0) } }
            .compactMap(MusicChoice.init)
    }

    /// Nil only for an ID no version of the app made: something that left the library stays picked.
    func musicChoice(_ id: String) async -> MusicChoice? {
        if let music = known.first(where: { $0.id == id }) { return MusicChoice(music) }
        return MusicChoice.parse(id).map { MusicChoice(kind: $0.kind, itemId: $0.itemId, name: $0.kind == .liked ? MusicChoice.liked.name : $0.kind.label) }
    }

    func deviceChoices() async -> [DeviceChoice] { [.here] }

    private let elsewhere = ActionError("Open Resonance and try again.")

    func playByAction(_ choice: MusicChoice, on device: DeviceChoice, shuffled: Bool) async throws { throw elsewhere }
    func playPauseByAction(_ what: PlayPauseChoice) async throws { throw elsewhere }
    func skipByAction(_ direction: SkipChoice) async throws { throw elsewhere }
    func likeByAction(_ what: LikeChoice) async throws -> String { throw elsewhere }
}

nonisolated extension MusicChoice {
    init?(_ music: WidgetMusic) {
        guard let (kind, itemId) = MusicChoice.parse(music.id) else { return nil }
        self.init(kind: kind, itemId: itemId, name: music.name, detail: music.detail)
    }
}
