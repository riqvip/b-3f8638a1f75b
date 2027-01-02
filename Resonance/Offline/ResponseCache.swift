import CryptoKit
import Foundation

/// The last answer to every GET the app made, on disk, so the screens you opened still open
/// offline. Capped; the least recently used answers go first. Never holds audio or artwork
/// (covers have their own cache, downloads their own folder).
///
/// A big playlist's answer is megabytes: it is written on a queue of its own, and read wherever it
/// is asked for. Until it is on disk, whoever asks gets it from memory.
nonisolated final class ResponseCache: @unchecked Sendable {
    static let shared = ResponseCache()
    static let limit = 200 * 1024 * 1024

    private let dir: URL
    private let queue = DispatchQueue(label: "resonance.answers", qos: .utility)
    private let lock = NSLock()
    /// Answers on their way to the disk, and which write is the latest for each.
    private var waiting: [String: (turn: Int, data: Data)] = [:]
    private var turn = 0
    /// Only used on `queue`.
    private var writesSinceTrim = 0

    init(folder: URL? = nil) {
        let base = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("api-cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var d = dir
        try? d.setResourceValues(values)
    }

    private func file(_ key: String) -> URL {
        dir.appendingPathComponent(Hex.text(SHA256.hash(data: Data(key.utf8))) + ".json")
    }

    func store(_ data: Data, for key: String) {
        let mine = lock.withLock {
            turn += 1
            waiting[key] = (turn, data)
            return turn
        }
        queue.async { [self] in
            // A newer answer came meanwhile, or everything was cleared.
            guard lock.withLock({ waiting[key]?.turn == mine }) else { return }
            try? data.write(to: file(key), options: .atomic)
            lock.withLock { if waiting[key]?.turn == mine { waiting[key] = nil } }
            writesSinceTrim += 1
            if writesSinceTrim > 50 { writesSinceTrim = 0; trim() }
        }
    }

    func load(_ key: String) -> Data? {
        if let data = lock.withLock({ waiting[key]?.data }) { return data }
        let url = file(key)
        guard let data = try? Data(contentsOf: url) else { return nil }
        queue.async { try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path) }
        return data
    }

    /// The same, off the main thread.
    @concurrent func read(_ key: String) async -> Data? { load(key) }

    var usage: Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    private func trim() {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys) else { return }
        var entries = files.compactMap { url -> (URL, Int, Date)? in
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return (url, v.fileSize ?? 0, v.contentModificationDate ?? .distantPast)
        }
        var total = entries.reduce(0) { $0 + $1.1 }
        guard total > Self.limit else { return }
        entries.sort { $0.2 < $1.2 }
        for (url, size, _) in entries where total > Self.limit * 8 / 10 {
            try? FileManager.default.removeItem(at: url)
            total -= size
        }
    }

    /// Waits for a write that is under way, so nothing of the old sign-in comes after it.
    func clear() {
        lock.withLock { waiting = [:] }
        queue.sync {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }
}
