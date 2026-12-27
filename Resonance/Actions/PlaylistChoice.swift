import AppIntents
import Foundation

/// A playlist songs can be added to.
nonisolated struct PlaylistChoice: AppEntity, Hashable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Playlist"
    static let defaultQuery = PlaylistChoiceQuery()

    var id: String
    var name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: "music.note.list"))
    }
}

nonisolated struct PlaylistChoiceQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [PlaylistChoice] {
        let known = await AppModel.shared.editablePlaylists()
        return identifiers.compactMap { id in known.first { $0.id == id } }
    }

    @MainActor
    func entities(matching string: String) async throws -> [PlaylistChoice] {
        await AppModel.shared.editablePlaylists().filter { ActionText.matches($0.name, string) }
    }

    @MainActor
    func suggestedEntities() async throws -> [PlaylistChoice] { await AppModel.shared.editablePlaylists() }
}

nonisolated enum ActionText {
    /// Every word of the search somewhere in the name, accents and capitals aside.
    static func matches(_ name: String, _ search: String) -> Bool {
        let name = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return TrackSorting.words(search).allSatisfy { name.contains($0) }
    }
}
