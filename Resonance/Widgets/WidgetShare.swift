import CryptoKit
import Foundation

/// What the Now playing widget shows. The app writes it, the widget only reads it.
nonisolated struct WidgetSong: Codable, Hashable, Sendable {
    var id: String
    var title: String
    var artist: String
    /// The cover's colour, dark enough for white text.
    var color: String?
    /// Its file in the shared folder.
    var cover: String?
    var playing: Bool
    /// The other device that plays it; nil for this iPhone.
    var device: String?
    var saved: Bool
    /// When the song is over. The app says what comes next; when it doesn't, it isn't running any more.
    var endsAt: Date?

    /// The same thing to look at, so the widget needn't be drawn again.
    func looksLike(_ other: WidgetSong) -> Bool {
        var a = self, b = other
        a.endsAt = nil
        b.endsAt = nil
        guard a == b else { return false }
        switch (endsAt, other.endsAt) {
        case (nil, nil): return true
        case let (x?, y?): return abs(x.timeIntervalSince(y)) < 5
        default: return false
        }
    }

    /// From then on the widget no longer claims that it plays.
    var playingUntil: Date? { playing ? endsAt?.addingTimeInterval(60) : nil }

    func at(_ date: Date) -> WidgetSong {
        guard let until = playingUntil, date >= until else { return self }
        var stopped = self
        stopped.playing = false
        stopped.endsAt = nil
        return stopped
    }
}

/// One thing the Playlists widget and the Play button of Control Center offer.
nonisolated struct WidgetMusic: Codable, Hashable, Sendable {
    /// As `MusicChoice.id`.
    var id: String
    var name: String
    var detail: String?
    /// Its heading in the list ("Playlists").
    var section: String
    /// Its cover's file in the shared folder, once it is there.
    var cover: String?
}

/// The folder the app shares with its widgets: they run on their own, without the app's sign-in,
/// so all they show has to be here.
nonisolated struct WidgetShare: Sendable {
    enum Kind {
        static let nowPlaying = "com.riqvip.resonance.nowplaying"
        static let playlists = "com.riqvip.resonance.playlists"
        static let playPause = "com.riqvip.resonance.control.playpause"
        static let next = "com.riqvip.resonance.control.next"
        static let like = "com.riqvip.resonance.control.like"
        static let play = "com.riqvip.resonance.control.play"
    }

    let folder: URL

    static let group: WidgetShare? = {
        #if targetEnvironment(macCatalyst)
        return nil // The unit tests; asking for the folder there shows a prompt.
        #else
        let bundle = Bundle.main
        let given = bundle.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        for name in names(bundle: bundle.bundleIdentifier ?? "", given: given) {
            if let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: name) { return WidgetShare(folder: folder) }
        }
        return nil
        #endif
    }()

    /// The group's name isn't known when the app is built: whatever signs the app on the iPhone adds
    /// the team to its ID, and siboot names the group after that ID. SideStore writes it into the app.
    static func names(bundle: String, given: [String]) -> [String] {
        let app = bundle.hasSuffix(".widgets") ? String(bundle.dropLast(".widgets".count)) : bundle
        return given + ["group.\(app)"]
    }

    // MARK: Reading and writing

    func song() -> WidgetSong? { read("song.json") }
    func music() -> [WidgetMusic] { read("music.json") ?? [] }

    func write(_ song: WidgetSong?) throws { try write(song, "song.json") }
    func write(_ music: [WidgetMusic]) throws { try write(music, "music.json") }

    func coverURL(_ file: String) -> URL { covers.appendingPathComponent(file) }
    func hasCover(_ file: String) -> Bool { FileManager.default.fileExists(atPath: coverURL(file).path) }

    func write(cover: Data, _ file: String) throws {
        try FileManager.default.createDirectory(at: covers, withIntermediateDirectories: true)
        try cover.write(to: coverURL(file), options: .atomic)
    }

    /// Removes covers nothing shows any more, except new ones: a widget may be drawing one right now.
    func prune(keeping files: Set<String>, olderThan age: TimeInterval = 3600) {
        let found = (try? FileManager.default.contentsOfDirectory(at: covers, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in found where !files.contains(file.lastPathComponent) {
            let made = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if Date().timeIntervalSince(made) >= age { try? FileManager.default.removeItem(at: file) }
        }
    }

    func clear() {
        for name in ["song.json", "music.json", "covers"] { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
    }

    /// The file for a cover's address on the server; a changed cover has another address.
    static func file(_ path: String) -> String {
        SHA256.hash(data: Data(path.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    private var covers: URL { folder.appendingPathComponent("covers", isDirectory: true) }

    private func read<T: Decodable>(_ name: String) -> T? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func write<T: Encodable>(_ value: T, _ name: String) throws {
        try JSONEncoder().encode(value).write(to: folder.appendingPathComponent(name), options: .atomic)
    }
}
