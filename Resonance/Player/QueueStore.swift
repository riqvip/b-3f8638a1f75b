import Foundation

/// Keeps the queue across launches: the whole list on the phone (songs and all, so it opens
/// offline), and the song IDs on the server for this device (`/api/player/state`), which a
/// transfer reads to move the whole queue and a fresh install restores from. A list of 3,000
/// songs is 3 MB: it is only written when it changed. Where in it the music is goes by itself.
final class QueueStore {
    nonisolated struct SavedEntry: Codable, Sendable {
        var uid: String
        var track: Track
        var seq: Double
        var queued: Bool
        var autoplay: Bool?
    }

    nonisolated struct Saved: Codable, Sendable {
        var entries: [SavedEntry]
        var index: Int
        var position: Double
        var context: PlayContext?
        var title: String?
        var shuffle: Bool
        var `repeat`: String
    }

    /// The song playing and the place in it.
    nonisolated struct Place: Codable, Equatable, Sendable {
        var uid: String
        var position: Double
    }

    /// What the server takes at most.
    nonisolated static let serverLimit = 5000

    var api: API?
    private let file: URL
    private let defaults: UserDefaults
    private var revision = -1
    /// What the saved list was made of, and what the server has.
    private var savedList: Int?
    private var sentList: Int?
    private var savedPlace: Place?
    private var serverVersion: Int?
    private var serverTask: Task<Void, Never>?
    private var writing: Task<Void, Never>?

    init(folder: URL? = nil, defaults: UserDefaults = .standard) {
        let dir = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        file = dir.appendingPathComponent("queue.json")
        self.defaults = defaults
    }

    private static let placeKey = "queue.place"

    private func loadPlace() -> Place? {
        defaults.data(forKey: Self.placeKey).flatMap { try? JSONDecoder().decode(Place.self, from: $0) }
    }

    private func savePlace(_ place: Place) {
        guard place != savedPlace else { return }
        savedPlace = place
        defaults.set(try? JSONEncoder().encode(place), forKey: Self.placeKey)
    }

    /// Puts the last queue back, paused where it was. The phone's copy first; the server's
    /// when the phone has none (a fresh install).
    func restore(_ player: Player) async {
        // Demo mode starts fresh every time (screenshots must not depend on the last run).
        guard player.current == nil, let api, api.demo == nil else { return }
        if var s = await Self.read(file), !s.entries.isEmpty {
            // Something was started while it was read.
            guard player.current == nil else { return }
            // The place is saved more often than the list.
            if let place = loadPlace(), let at = s.entries.firstIndex(where: { $0.uid == place.uid }) {
                s.index = at
                s.position = place.position
            }
            load(s, into: player)
            savedList = Self.list(player)
            return
        }
        guard let saved = try? await api.savedQueue(), let state = saved.state, !state.queue.isEmpty else { return }
        serverVersion = saved.version
        guard let byId = try? await api.tracksByAskedId(state.queue.map(\.trackId)), player.current == nil else { return }
        let order = state.originalOrder.map { Dictionary($0.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a }) }
        let entries = state.queue.enumerated().compactMap { i, q in
            byId[q.trackId].map { SavedEntry(uid: q.uid, track: $0, seq: Double(order?[q.uid] ?? i), queued: q.queued ?? false, autoplay: q.autoplay) }
        }
        guard !entries.isEmpty else { return }
        let index = entries.firstIndex { $0.uid == state.currentUid } ?? 0
        load(Saved(entries: entries, index: index, position: Double(state.positionMs) / 1000, context: state.context, title: nil,
                   shuffle: state.shuffle, repeat: state.repeat), into: player)
    }

    @concurrent nonisolated private static func read(_ file: URL) async -> Saved? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
    }

    private func load(_ s: Saved, into player: Player) {
        player.applyingRemote = true
        defer { player.applyingRemote = false }
        player.loadQueue(s.entries.map(\.track), uids: s.entries.map(\.uid), index: s.index, context: s.context, title: s.title,
                         position: s.position, play: false, queued: s.entries.map(\.queued), order: s.entries.map(\.seq),
                         autoplay: s.entries.map { $0.autoplay ?? false })
        player.adoptShuffle(s.shuffle)
        player.setRepeat(RepeatMode(rawValue: s.repeat) ?? .off)
        revision = player.revision
    }

    /// Everything the saved list holds except the place in it, as one number.
    private static func list(_ player: Player) -> Int {
        var h = Hasher()
        for e in player.entries {
            h.combine(e.uid)
            h.combine(e.queued)
        }
        h.combine(player.shuffle)
        h.combine(player.repeatMode.rawValue)
        h.combine(player.context)
        return h.finalize()
    }

    /// Called every few seconds: saves the list when it changed, and the place now and then.
    func tick(_ player: Player, force: Bool = false) {
        guard let api, api.demo == nil else { return }
        guard let uid = player.currentEntry?.uid else {
            if savedList != nil { clear() }
            return
        }
        let place = Place(uid: uid, position: player.position)
        let moved = savedPlace?.uid != uid || abs(place.position - (savedPlace?.position ?? -1)) > 10
        if player.revision != revision || force {
            revision = player.revision
            let list = Self.list(player)
            if list != savedList {
                savedList = list
                saveLocal(player)
            }
            savePlace(place)
            saveServer(player, list, api)
        } else if moved {
            savePlace(place)
        }
    }

    /// Writes the list off the main thread, one after another.
    private func saveLocal(_ player: Player) {
        let s = Saved(entries: player.entries.map { SavedEntry(uid: $0.uid, track: $0.track, seq: $0.seq, queued: $0.queued, autoplay: $0.autoplay ? true : nil) },
                      index: player.index, position: player.position, context: player.context, title: player.contextTitle,
                      shuffle: player.shuffle, repeat: player.repeatMode.rawValue)
        let file = file
        let before = writing
        writing = Task.detached(priority: .utility) {
            await before?.value
            if let data = try? JSONEncoder().encode(s) { try? data.write(to: file, options: .atomic) }
        }
    }

    /// Which part of a longer queue the server gets: a little before the song playing, the most
    /// after it (`queueWindow` on the web).
    nonisolated static func window(_ count: Int, at index: Int) -> Range<Int> {
        let from = max(0, min(index - 200, count - serverLimit))
        return from..<min(count, from + serverLimit)
    }

    /// The server copy, a couple of seconds after the last change: the whole list when it
    /// changed, else only where in it the music is.
    private func saveServer(_ player: Player, _ list: Int, _ api: API) {
        let uid = player.currentEntry?.uid
        let position = max(0, Int(player.position * 1000))
        serverTask?.cancel()
        if list == sentList, let uid, let version = serverVersion {
            serverTask = Task {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                do { serverVersion = try await api.saveQueuePlace(uid, positionMs: position, expected: version) } catch {
                    // The next save sends the whole list again.
                    serverVersion = nil
                    sentList = nil
                }
            }
            return
        }
        let entries = Array(player.entries[Self.window(player.entries.count, at: player.index)])
        let body = PlayerStateBody(
            queue: entries.map { QueueRef(uid: $0.uid, trackId: $0.track.id, queued: $0.queued ? true : nil, autoplay: $0.autoplay ? true : nil) },
            currentUid: uid, positionMs: position,
            shuffle: player.shuffle, repeat: player.repeatMode.rawValue,
            originalOrder: player.shuffle ? entries.sorted { $0.seq < $1.seq }.map(\.uid) : nil,
            context: player.context)
        serverTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            do {
                serverVersion = try await api.saveQueue(body, expected: serverVersion)
                sentList = list
            } catch {
                // A conflict or a failure: the next save starts over without a version check.
                serverVersion = nil
                sentList = nil
            }
        }
    }

    func clear() {
        writing?.cancel()
        let file = file
        let before = writing
        writing = Task.detached(priority: .utility) {
            await before?.value
            try? FileManager.default.removeItem(at: file)
        }
        defaults.removeObject(forKey: Self.placeKey)
        savedPlace = nil
        savedList = nil
        sentList = nil
        revision = -1
        serverVersion = nil
    }
}
