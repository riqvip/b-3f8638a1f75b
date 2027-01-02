import Foundation

/// The words of downloaded songs and who sings them, so Now playing looks the same in airplane mode.
/// Comes in batches once a song is here, and again after a while: words and photos get better.
/// The artist's photo is kept with the covers.
final class OfflineExtras {
    static let shared = OfflineExtras()
    nonisolated static let batch = 200
    nonisolated static let freshDays = 30.0

    /// What was asked for each song, so that one without words isn't asked about every time.
    nonisolated struct Entry: Codable, Sendable { var at: Date }

    nonisolated struct Card: Codable, Sendable {
        var id: String
        var name: String
        var playCount: Int
        var liked: Bool
        var description: String?
        var artworkUrl: String?
        var bannerUrl: String?
        var aboutUrl: String?

        /// The card's artist; the page itself needs the server.
        var artist: Artist {
            Artist(id: id, name: name, artworkUrl: artworkUrl, bannerUrl: bannerUrl, liked: liked, description: description,
                   playCount: playCount, topTracks: [], albums: [], singles: [], aboutUrl: aboutUrl)
        }
    }

    nonisolated struct Answer: Codable, Sendable {
        nonisolated struct Words: Codable, Sendable { var trackId: String; var lyrics: Lyrics }
        var lyrics: [Words]
        var artists: [Card]
    }

    private let dir: URL
    private var asked: [String: Entry]
    private var photos: [String: String]
    private var running = false

    private nonisolated struct Index: Codable { var songs: [String: Entry]; var photos: [String: String] }

    init(folder: URL? = nil) {
        let base = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("Downloads-extras", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = dir
        try? url.setResourceValues(values)
        // Unreadable: everything is asked for again, nothing is lost.
        let index = (try? Data(contentsOf: dir.appendingPathComponent("index.json"))).flatMap { try? JSONDecoder().decode(Index.self, from: $0) }
        (asked, photos) = (index?.songs ?? [:], index?.photos ?? [:])
    }

    private nonisolated static func file(_ dir: URL, _ kind: String, _ id: String) -> URL {
        // IDs are UUIDs; anything else must not name another folder.
        dir.appendingPathComponent("\(kind)-\(id.filter { $0.isLetter || $0.isNumber || $0 == "-" }).json")
    }

    private func read<T: Decodable>(_ kind: String, _ id: String) -> T? {
        (try? Data(contentsOf: Self.file(dir, kind, id))).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    func lyrics(_ trackId: String) -> Lyrics? { read("lyrics", trackId) }
    func artist(_ id: String) -> Artist? { (read("artist", id) as Card?)?.artist }

    /// The kept artists' photos, which stay with the covers.
    var photoPaths: Set<String> { Set(photos.values) }

    nonisolated static func due(_ songs: [String], asked: [String: Entry], now: Date = Date()) -> [String] {
        songs.filter { id in asked[id].map { now.timeIntervalSince($0.at) > freshDays * 86_400 } ?? true }.sorted()
    }

    /// Asks for what is missing or old. Stops when the server can't be reached; the next sync carries
    /// on. True when nothing is missing.
    @discardableResult
    func keep(_ songs: [String], _ api: API) async -> Bool {
        guard !running, api.demo == nil else { return false }
        if !Downloads.allowCellular() && Connectivity.shared.onCellular { return false }
        running = true
        defer { running = false }
        prune(keeping: Set(songs))
        let todo = Self.due(songs, asked: asked)
        for start in stride(from: 0, to: todo.count, by: Self.batch) {
            guard !Task.isCancelled else { return false }
            let ids = Array(todo[start..<min(start + Self.batch, todo.count)])
            struct Body: Encodable { let trackIds: [String] }
            do {
                let answer: Answer = try await api.sendOffMain("POST", "/api/downloads/extras", body: Body(trackIds: ids))
                await store(answer, for: ids)
            } catch {
                downloadLog.error("could not keep words and artists for offline: \(error.localizedDescription, privacy: .public)")
                return false
            }
        }
        return await OfflineCovers.shared.keep(Array(photoPaths))
    }

    func store(_ answer: Answer, for ids: [String], now: Date = Date()) async {
        let dir = dir
        await Task.detached(priority: .utility) {
            let encoder = JSONEncoder()
            for words in answer.lyrics { try? encoder.encode(words.lyrics).write(to: Self.file(dir, "lyrics", words.trackId), options: .atomic) }
            for card in answer.artists { try? encoder.encode(card).write(to: Self.file(dir, "artist", card.id), options: .atomic) }
        }.value
        for card in answer.artists { photos[card.id] = card.artist.cardPhoto }
        for id in ids { asked[id] = Entry(at: now) }
        saveIndex()
    }

    private func saveIndex() {
        try? JSONEncoder().encode(Index(songs: asked, photos: photos)).write(to: dir.appendingPathComponent("index.json"), options: .atomic)
    }

    /// The words of songs that aren't downloaded any more go. An artist's few lines stay until sign-out.
    private func prune(keeping songs: Set<String>) {
        let gone = asked.keys.filter { !songs.contains($0) }
        guard !gone.isEmpty else { return }
        for id in gone {
            asked[id] = nil
            try? FileManager.default.removeItem(at: Self.file(dir, "lyrics", id))
        }
        saveIndex()
    }

    /// Sign out: nothing of the library stays on the phone.
    func wipe() {
        (asked, photos) = ([:], [:])
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
}
