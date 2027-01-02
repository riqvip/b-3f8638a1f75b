import CoreSpotlight
import Foundation
import OSLog
import UIKit
import UniformTypeIdentifiers

private nonisolated let spotlightLog = Logger(subsystem: "com.riqvip.resonance", category: "spotlight")

/// One line in the iPhone's search. Its ID is `MusicChoice`'s.
nonisolated struct SpotlightItem: Sendable, Equatable {
    var id: String
    var name: String
    var detail: String
    var otherNames: [String]
    var cover: Data?

    /// iOS finds no name without a letter in it ("<3", "🔥"), whatever its other names are.
    var title: String {
        guard !name.contains(where: \.isLetter), let said = otherNames.first else { return name }
        return "\(name) (\(said))"
    }
}

/// Where the lines go: iOS's index of this app.
nonisolated struct SpotlightIndex: Sendable {
    var add: @Sendable ([SpotlightItem]) async throws -> Void
    var remove: @Sendable ([String]) async throws -> Void
    var clear: @Sendable () async throws -> Void

    private static let name = "library"

    static let phone = SpotlightIndex(add: { items in
        try await done { CSSearchableIndex(name: name).indexSearchableItems(items.map(searchable), completionHandler: $0) }
    }, remove: { ids in
        try await done { CSSearchableIndex(name: name).deleteSearchableItems(withIdentifiers: ids, completionHandler: $0) }
    }, clear: {
        try await done { CSSearchableIndex(name: name).deleteAllSearchableItems(completionHandler: $0) }
    })

    private static func done(_ run: (@escaping @Sendable ((any Error)?) -> Void) -> Void) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
            run { error in if let error { c.resume(throwing: error) } else { c.resume() } }
        }
    }

    private static func searchable(_ item: SpotlightItem) -> CSSearchableItem {
        let about = CSSearchableItemAttributeSet(contentType: .content)
        about.title = item.title
        about.displayName = item.title
        about.contentDescription = item.detail
        about.keywords = item.otherNames
        about.alternateNames = item.otherNames
        about.thumbnailData = item.cover
        let found = CSSearchableItem(uniqueIdentifier: item.id, domainIdentifier: "library", attributeSet: about)
        found.expirationDate = .distantFuture
        return found
    }
}

/// Playlists, mixes, albums and artists of the library in the iPhone's own search (swipe down on the
/// Home Screen). Only what changed is written, so opening the app stays cheap.
final class SpotlightFeed {
    private let index: SpotlightIndex
    private let file: URL
    private let cover: @MainActor (String) async -> Data?
    /// ID to what was written for it.
    private var written: [String: String]
    private var waiting: [MusicChoice]?
    private var running: Task<Void, Never>?

    init(index: SpotlightIndex = .phone, file: URL = URL.applicationSupportDirectory.appending(path: "spotlight.json"),
         cover: @escaping @MainActor (String) async -> Data? = SpotlightFeed.cover) {
        self.index = index
        self.file = file
        self.cover = cover
        written = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))) ?? [:]
    }

    func update(_ library: [MusicChoice]) {
        waiting = library
        guard running == nil else { return }
        running = Task {
            while !Task.isCancelled, let next = waiting {
                waiting = nil
                await write(next)
            }
            if !Task.isCancelled { running = nil }
        }
    }

    /// For the tests.
    func finished() async { await running?.value }

    /// Signed out: nothing of the library stays findable.
    func clear() {
        let before = running
        before?.cancel()
        waiting = nil
        written = [:]
        try? FileManager.default.removeItem(at: file)
        running = Task {
            await before?.value
            written = [:]
            do { try await index.clear() } catch { spotlightLog.error("could not empty the search: \(error.localizedDescription, privacy: .public)") }
            running = nil
            if let waiting { update(waiting) }
        }
    }

    private func write(_ library: [MusicChoice]) async {
        var wanted: [String: MusicChoice] = [:]
        for choice in library { wanted[choice.id] = choice }
        // An empty library is one that didn't load.
        guard !wanted.isEmpty else { return }
        do {
            let gone = written.keys.filter { wanted[$0] == nil }
            if !gone.isEmpty {
                try await index.remove(gone)
                guard !Task.isCancelled else { return }
                for id in gone { written[id] = nil }
                save()
            }
            let changed = await Self.changed(Array(wanted.values), written)
            guard !Task.isCancelled else { return }
            for start in stride(from: 0, to: changed.count, by: 20) {
                var items: [SpotlightItem] = []
                var marks: [String: String] = [:]
                for choice in changed[start..<min(start + 20, changed.count)] {
                    let picture = if let path = choice.artwork { await cover(path) } else { nil as Data? }
                    guard !Task.isCancelled else { return }
                    let mark = Self.mark(choice, covered: choice.artwork == nil || picture != nil)
                    // Still without its cover, as on cellular: nothing new to write.
                    guard written[choice.id] != mark else { continue }
                    marks[choice.id] = mark
                    items.append(SpotlightItem(id: choice.id, name: choice.name, detail: choice.detail ?? choice.kind.label,
                                               otherNames: SpokenMusic.otherNames(choice.name), cover: picture))
                }
                guard !items.isEmpty else { continue }
                try await index.add(items)
                guard !Task.isCancelled else { return }
                written.merge(marks) { _, new in new }
                save()
            }
        } catch {
            // The next change of the library tries again.
            spotlightLog.error("could not write the search: \(error.localizedDescription, privacy: .public)")
        }
    }

    @concurrent private nonisolated static func changed(_ library: [MusicChoice], _ written: [String: String]) async -> [MusicChoice] {
        library.filter { written[$0.id] != mark($0, covered: true) }.sorted { $0.id < $1.id }
    }

    private nonisolated static func mark(_ choice: MusicChoice, covered: Bool) -> String {
        [choice.name, SpokenMusic.otherNames(choice.name).first ?? "", choice.detail ?? "", choice.artwork ?? "", covered ? "covered" : ""].joined(separator: "\n")
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(written).write(to: file, options: .atomic)
        } catch { spotlightLog.error("could not note what is written: \(error.localizedDescription, privacy: .public)") }
    }

    static func cover(_ path: String) async -> Data? {
        guard Downloads.allowCellular() || !Connectivity.shared.onCellular,
              let data = await ImageLoader.shared.data(path, pixels: 240) else { return nil }
        return await Task.detached(priority: .utility) { UIImage(data: data)?.jpegData(compressionQuality: 0.8) }.value
    }
}

extension AppModel {
    /// A line of the iPhone's search was tapped.
    func open(found id: String) {
        guard signedIn, let (kind, itemId) = MusicChoice.parse(id) else { return }
        let page: Route = switch kind {
        case .liked: .liked
        case .playlist: .playlist(itemId)
        case .mix: .mix(itemId)
        case .album: .album(itemId)
        case .artist: .artist(itemId)
        }
        // In Library, where it belongs; from Search it would count as searched for.
        tab = .library
        openFromSheet(page)
    }
}
