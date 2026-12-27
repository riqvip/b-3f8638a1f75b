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

    private func name(_ path: String) -> String {
        SHA256.hash(data: Data(Self.key(path).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func file(_ path: String) -> URL { dir.appendingPathComponent(name(path)) }

    func has(_ path: String) -> Bool { FileManager.default.fileExists(atPath: file(path).path) }

    /// The kept cover's bytes, for showing it offline.
    func data(_ path: String) -> Data? { try? Data(contentsOf: file(path)) }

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
    /// be reached or when on cellular with Wi-Fi-only enabled; the next sync carries on.
    func keep(_ paths: [String]) async {
        if !Downloads.allowCellular() && Connectivity.shared.onCellular { return }
        var todo = Array(Set(paths.filter { $0.hasPrefix("/") && !has($0) && !fetching.contains(Self.key($0)) }))
        let keys = todo.map(Self.key)
        fetching.formUnion(keys)
        defer { fetching.subtract(keys) }
        var reachable = true
        while reachable && !todo.isEmpty && !Task.isCancelled {
            if !Downloads.allowCellular() && Connectivity.shared.onCellular { return }
            let batch = Array(todo.prefix(4))
            todo.removeFirst(batch.count)
            reachable = await withTaskGroup(of: Bool.self) { group in
                for path in batch { group.addTask { await self.fetch(path) } }
                var ok = true
                for await reached in group { ok = ok && reached }
                return ok
            }
        }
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
                try data.write(to: file(path), options: .atomic)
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

    /// Removes the covers no download uses any more.
    func prune(keeping paths: Set<String>) {
        let wanted = Set(paths.map(name))
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        for f in files where !wanted.contains(f) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(f))
        }
    }

    /// Space the kept covers take.
    var bytes: Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    /// Sign out: nothing of the library stays on the phone.
    func wipe() { prune(keeping: []) }
}
