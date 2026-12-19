import Foundation

/// Keeps the queue across launches: the whole list on the phone (songs and all, so it opens
/// offline), and the song IDs on the server for this device (`/api/player/state`), which a
/// transfer reads to move the whole queue and a fresh install restores from.
final class QueueStore {
    nonisolated struct SavedEntry: Codable, Sendable {
        var uid: String
        var track: Track
        var seq: Int
        var queued: Bool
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

    var api: API?
    private let file: URL
    private var revision = -1
    private var savedPosition: Double = -1
    private var serverVersion: Int?
    private var serverTask: Task<Void, Never>?

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        file = dir.appendingPathComponent("queue.json")
    }

    /// Puts the last queue back, paused where it was. The phone's copy first; the server's
    /// when the phone has none (a fresh install).
    func restore(_ player: Player) async {
        // Demo mode starts fresh every time (screenshots must not depend on the last run).
        guard player.current == nil, let api, api.demo == nil else { return }
        if let data = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Saved.self, from: data), !s.entries.isEmpty {
            load(s, into: player)
            return
        }
        guard let saved = try? await api.savedQueue(), let state = saved.state, !state.queue.isEmpty else { return }
        serverVersion = saved.version
        guard let tracks = try? await api.tracks(state.queue.map(\.trackId)), player.current == nil else { return }
        let byId = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let order = state.originalOrder.map { Dictionary($0.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a }) }
        let entries = state.queue.enumerated().compactMap { i, q in
            byId[q.trackId].map { SavedEntry(uid: q.uid, track: $0, seq: order?[q.uid] ?? i, queued: q.queued ?? false) }
        }
        guard !entries.isEmpty else { return }
        let index = entries.firstIndex { $0.uid == state.currentUid } ?? 0
        load(Saved(entries: entries, index: index, position: Double(state.positionMs) / 1000, context: state.context, title: nil,
                   shuffle: state.shuffle, repeat: state.repeat), into: player)
    }

    private func load(_ s: Saved, into player: Player) {
        player.applyingRemote = true
        defer { player.applyingRemote = false }
        player.loadQueue(s.entries.map(\.track), uids: s.entries.map(\.uid), index: s.index, context: s.context, title: s.title,
                         position: s.position, play: false, queued: s.entries.map(\.queued), order: s.entries.map(\.seq))
        player.adoptShuffle(s.shuffle)
        player.setRepeat(RepeatMode(rawValue: s.repeat) ?? .off)
        revision = player.revision
    }

    /// Called every few seconds: saves when the queue changed, and the position now and then.
    func tick(_ player: Player, force: Bool = false) {
        guard let api, api.demo == nil else { return }
        let queueChanged = player.revision != revision
        let moved = abs(player.position - savedPosition) > 10
        guard force || queueChanged || moved else { return }
        revision = player.revision
        savedPosition = player.position
        saveLocal(player)
        if queueChanged || force { saveServer(player) }
    }

    private func saveLocal(_ player: Player) {
        guard player.current != nil else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        let s = Saved(entries: player.entries.map { SavedEntry(uid: $0.uid, track: $0.track, seq: $0.seq, queued: $0.queued) },
                      index: player.index, position: player.position, context: player.context, title: player.contextTitle,
                      shuffle: player.shuffle, repeat: player.repeatMode.rawValue)
        if let data = try? JSONEncoder().encode(s) { try? data.write(to: file, options: .atomic) }
    }

    /// The server copy, a couple of seconds after the last change.
    private func saveServer(_ player: Player) {
        guard let api, api.demo == nil, player.current != nil else { return }
        let entries = Array(player.entries.prefix(5000))
        let body = PlayerStateBody(
            queue: entries.map { QueueRef(uid: $0.uid, trackId: $0.track.id, queued: $0.queued ? true : nil) },
            currentUid: player.currentEntry?.uid, positionMs: Int(player.position * 1000),
            shuffle: player.shuffle, repeat: player.repeatMode.rawValue,
            originalOrder: player.shuffle ? entries.sorted { $0.seq < $1.seq }.map(\.uid) : nil,
            context: player.context)
        serverTask?.cancel()
        serverTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            do { serverVersion = try await api.saveQueue(body, expected: serverVersion) } catch {
                // A conflict or a failure: the next save starts over without a version check.
                serverVersion = nil
            }
        }
    }

    func clear() {
        try? FileManager.default.removeItem(at: file)
        revision = -1
        serverVersion = nil
    }
}
