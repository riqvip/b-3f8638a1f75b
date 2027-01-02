import CryptoKit
import Foundation
import OSLog

/// Covers of downloaded songs, playlists and albums, kept with the downloads so they show in
/// airplane mode too. The picture cache (`ImageLoader`) is capped and only holds what was shown
/// before, at the size it was shown; these are fetched once at 1024 px when a download is here
/// and removed when no download uses them any more.
final class OfflineCovers {
    static let shared = OfflineCovers()
    /// Big enough for Now playing on a phone; the rows scale it down.
    static let pixels = 1024

    private let dir: URL
    private var fetching: Set<String> = []
    private let session: URLSession

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("Downloads-covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = dir
        try? url.setResourceValues(values)
        let config = URLSessionConfiguration.default
        config.httpShouldSetCookies = false
        config.urlCache = nil
        session = URLSession(configuration: config)
    }

    /// A cover's address without its size, so every size of one cover finds the same file.
    nonisolated static func key(_ path: String) -> String {
        let parts = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count > 1 else { return path }
        let query = parts[1].split(separator: "&").filter { $0 != "s" && !$0.hasPrefix("s=") }
        return query.isEmpty ? String(parts[0]) : "\(parts[0])?\(query.joined(separator: "&"))"
    }

    nonisolated static func name(_ path: String) -> String { Hex.text(SHA256.hash(data: Data(key(path).utf8))) }

    /// Where a cover is kept, for showing it offline.
    func file(_ path: String) -> URL { dir.appendingPathComponent(Self.name(path)) }

    /// The covers of `paths` that aren't kept yet, and the kept ones nothing in `paths` needs any
    /// more, which go. Off the main thread: a library has thousands.
    @concurrent nonisolated private static func compare(_ dir: URL, _ paths: [String], removing: Bool) async -> [String] {
        let there = Set((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
        var wanted = Set<String>()
        var missing: [String] = []
        for path in Set(paths) where wanted.insert(name(path)).inserted && !there.contains(name(path)) { missing.append(path) }
        if removing {
            for file in there.subtracting(wanted) {
                let place = dir.appendingPathComponent(file)
                // One that only just came may belong to a song that came after `paths` was made.
                let changed = try? place.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                if let changed, Date().timeIntervalSince(changed) < 600 { continue }
                try? FileManager.default.removeItem(at: place)
            }
        }
        return missing
    }

    /// Takes away the covers no download uses any more, and says which of `paths` are missing.
    func tidy(keeping paths: [String]) async -> [String] { await Self.compare(dir, paths, removing: true) }

    /// Builds a cover fetch request respecting the same cellular/expensive-network policy as song downloads.
    nonisolated static func coverRequest(url: URL, cookie: String?, allowCellular: Bool) -> URLRequest {
        var request = URLRequest(url: url)
        if let cookie { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
        request.setValue("image/webp,image/jpeg", forHTTPHeaderField: "Accept")
        request.allowsCellularAccess = allowCellular
        request.allowsExpensiveNetworkAccess = allowCellular
        return request
    }

    /// Fetches the covers not kept yet, four at a time (a big playlist has thousands). Only server
    /// covers: drawn ones (Liked Songs, demo) have nothing to fetch. Stops when the server can't
    /// be reached or when on cellular with Wi-Fi-only enabled; the next sync carries on. True when
    /// every one was asked for.
    @discardableResult
    func keep(_ paths: [String]) async -> Bool {
        if !Downloads.allowCellular() && Connectivity.shared.onCellular { return paths.isEmpty }
        var todo = await Self.compare(dir, paths.filter { $0.hasPrefix("/") }, removing: false)
            .filter { !fetching.contains(Self.key($0)) }
        let keys = todo.map(Self.key)
        fetching.formUnion(keys)
        defer { fetching.subtract(keys) }
        var reachable = true
        while reachable && !todo.isEmpty && !Task.isCancelled {
            if !Downloads.allowCellular() && Connectivity.shared.onCellular { return false }
            let batch = Array(todo.prefix(4))
            todo.removeFirst(batch.count)
            reachable = await withTaskGroup(of: Bool.self) { group in
                for path in batch { group.addTask { await self.fetch(path) } }
                var ok = true
                for await reached in group { ok = ok && reached }
                return ok
            }
        }
        return reachable && todo.isEmpty
    }

    /// One cover; false when the server couldn't be reached or cellular is disallowed.
    private func fetch(_ path: String) async -> Bool {
        guard let url = ImageLoader.shared.url(path, pixels: Self.pixels) else { return false }
        let request = Self.coverRequest(
            url: url,
            cookie: ImageLoader.shared.api?.cookieHeader,
            allowCellular: Downloads.allowCellular()
        )
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 200 && !data.isEmpty {
                let place = file(path)
                try await Task.detached(priority: .utility) { try data.write(to: place, options: .atomic) }.value
            } else {
                // A cover the server doesn't have: skip it, the others still come.
                downloadLog.error("no cover to keep for offline (\(status, privacy: .public))")
            }
            return true
        } catch {
            downloadLog.error("could not keep a cover for offline: \(error.localizedDescription, privacy: .public)")
            return !(error is URLError)
        }
    }

    /// Space the kept covers take.
    var bytes: Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    /// Sign out: nothing of the library stays on the phone.
    func wipe() {
        for f in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(f))
        }
    }
}
