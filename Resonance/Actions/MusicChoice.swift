import AppIntents
import Foundation

// Also part of the widgets (`ResonanceWidgets/`), where `AppStandIn.swift` answers instead of the app.

/// Something an action can play. Its ID as Shortcuts keeps it: "playlist:<id>", or "liked".
nonisolated struct MusicChoice: AppEntity, Hashable {
    enum Kind: String, CaseIterable, Sendable {
        case liked, playlist, mix, album, artist

        var label: String {
            switch self {
            case .liked: "Playlist"
            case .playlist: "Playlist"
            case .mix: "Mix"
            case .album: "Album"
            case .artist: "Artist"
            }
        }

        var symbol: String {
            switch self {
            case .liked: "heart.fill"
            case .playlist: "music.note.list"
            case .mix: "sparkles"
            case .album: "square.stack"
            case .artist: "music.microphone"
            }
        }
    }

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Music"
    static let defaultQuery = MusicChoiceQuery()

    var kind: Kind
    var itemId: String
    var name: String
    var detail: String?
    /// Its cover on the server, for the widgets.
    var artwork: String?

    var id: String { kind == .liked ? "liked" : "\(kind.rawValue):\(itemId)" }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(detail ?? kind.label)", image: .init(systemName: kind.symbol))
    }

    static let liked = MusicChoice(kind: .liked, itemId: "", name: "Liked Songs")

    static func parse(_ id: String) -> (kind: Kind, itemId: String)? {
        if id == "liked" { return (.liked, "") }
        let parts = id.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let kind = Kind(rawValue: String(parts[0])), kind != .liked else { return nil }
        return (kind, String(parts[1]))
    }
}

nonisolated struct MusicChoiceQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [MusicChoice] {
        let model = AppModel.shared
        var out: [MusicChoice] = []
        for id in identifiers { if let choice = await model.musicChoice(id) { out.append(choice) } }
        return out
    }

    @MainActor
    func entities(matching string: String) async throws -> IntentItemCollection<MusicChoice> {
        let found = await AppModel.shared.musicChoices(matching: string)
        return IntentItemCollection(items: found)
    }

    @MainActor
    func suggestedEntities() async throws -> IntentItemCollection<MusicChoice> {
        let sections = await AppModel.shared.musicChoices()
        return IntentItemCollection(sections: sections.map { section in
            IntentItemSection(LocalizedStringResource(stringLiteral: section.title), items: section.items.map { IntentItem($0) })
        })
    }
}

/// Where an action plays: this iPhone or one of the other devices.
nonisolated struct DeviceChoice: AppEntity, Hashable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Device"
    static let defaultQuery = DeviceChoiceQuery()

    var id: String
    var name: String
    var symbol = "hifispeaker"

    var isHere: Bool { id == "here" }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: symbol))
    }

    /// The same in every shortcut, whatever ID the server gave this iPhone.
    static let here = DeviceChoice(id: "here", name: "This iPhone", symbol: "iphone")
}

nonisolated struct DeviceChoiceQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [DeviceChoice] {
        if identifiers == ["here"] { return [.here] }
        let known = await AppModel.shared.deviceChoices()
        // A device that isn't listed right now stays in the shortcut: running it says that it isn't open.
        return identifiers.map { id in known.first { $0.id == id } ?? DeviceChoice(id: id, name: "Another device") }
    }

    @MainActor
    func suggestedEntities() async throws -> [DeviceChoice] { await AppModel.shared.deviceChoices() }

    func defaultResult() async -> DeviceChoice? { .here }
}
