import BackgroundTasks
import Foundation
import OSLog

nonisolated let downloadLog = Logger(subsystem: "com.riqvip.resonance", category: "downloads")
nonisolated let downloadRefreshTaskId = "com.riqvip.resonance.downloads.refresh"

// On-device downloads (docs/api.md §9, ADR 0052). The server keeps the list of what this phone
// wants (collections expanded to songs); the phone fetches what it lacks as real files with a
// background URLSession, deletes what is no longer wanted and reports what it holds.

nonisolated struct DownloadTrack: Codable, Hashable, Sendable {
    var trackId: String
    var audioFileId: String?
    var codec: String
    var bytes: Int?
    var ready: Bool
    var stored: Bool
    var streamUrl: String
}

nonisolated struct DownloadCollection: Codable, Hashable, Sendable, Identifiable {
    var kind: String
    var id: String?
    var title: String
    var artworkUrl: String?
    var trackCount: Int
    var readyCount: Int
    var storedCount: Int
    var bytes: Int

    var key: String { "\(kind):\(id ?? "")" }
}

nonisolated struct DownloadDevice: Codable, Hashable, Sendable {
    var id: String
    var name: String
    var platform: String?
    var downloadCodec: String
}

nonisolated struct DownloadManifest: Codable, Hashable, Sendable {
    var device: DownloadDevice
    var version: String
    var collections: [DownloadCollection]
    var tracks: [DownloadTrack]
    var unplayable: [String]
}

/// A song kept on the phone.
nonisolated struct StoredSong: Codable, Hashable, Sendable {
    var trackId: String
    var audioFileId: String
    var bytes: Int
    var file: String
    var lufs: Double?
    var track: Track?
}

nonisolated struct DownloadFailure: Hashable, Sendable, Identifiable {
    var trackId: String
    var message: String
    var title: String?
    var id: String { trackId }
}

@Observable
final class Downloads {
    private(set) var manifest: DownloadManifest?
    private(set) var stored: [String: StoredSong] = [:]
    /// Songs being fetched: share received, 0…1.
    private(set) var progress: [String: Double] = [:]
    /// Songs whose last transfer failed, with what went wrong.
    private(set) var failed: [String: DownloadFailure] = [:]
    private(set) var lastError: String?

    @ObservationIgnored var api: API?
    @ObservationIgnored var backgroundDone: (() -> Void)?
    @ObservationIgnored private let dir: URL
    @ObservationIgnored private let staging: URL
    @ObservationIgnored private let indexFile: URL
    @ObservationIgnored private let manifestFile: URL
    @ObservationIgnored private var etag: String?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var again = false
    @ObservationIgnored private var syncWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var pollDelay = 3.0
    @ObservationIgnored private var reportTask: Task<Void, Never>?
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let delegate: DownloadSessionDelegate

    static let sessionId = "com.riqvip.resonance.downloads"

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("Downloads", isDirectory: true)
        staging = base.appendingPathComponent("Downloads-staging", isDirectory: true)
        indexFile = dir.appendingPathComponent("index.json")
        manifestFile = dir.appendingPathComponent("manifest.json")
        for d in [dir, staging] {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var url = d
            try? url.setResourceValues(values)
        }
        delegate = DownloadSessionDelegate(staging: staging)
        session = Self.makeSession(delegate)
        if let data = try? Data(contentsOf: indexFile), let saved = try? JSONDecoder().decode([String: StoredSong].self, from: data) {
            // Keep only entries whose file is still there.
            stored = saved.filter { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0.value.file).path) }
        }
        if let data = try? Data(contentsOf: manifestFile) { manifest = try? JSONDecoder().decode(DownloadManifest.self, from: data) }
        delegate.onFinish = { [weak self] desc, file, error in Task { @MainActor in self?.finished(desc, file, error) } }
        delegate.onProgress = { [weak self] desc, share in Task { @MainActor in self?.progressed(desc, share) } }
        delegate.onEventsDone = { [weak self] in Task { @MainActor in self?.backgroundDone?(); self?.backgroundDone = nil } }
    }

    private static func makeSession(_ delegate: DownloadSessionDelegate) -> URLSession {
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionId)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.httpMaximumConnectionsPerHost = 3
        config.httpShouldSetCookies = false
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    // MARK: Reading

    var deviceId: String? { manifest?.device.id }
    var collections: [DownloadCollection] { manifest?.collections ?? [] }
    var failedDownloads: [DownloadFailure] {
        failed.values.sorted {
            let a = $0.title ?? $0.trackId
            let b = $1.title ?? $1.trackId
            return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }
    }

    private var needsPolling: Bool {
        guard let manifest else { return false }
        return manifest.tracks.contains { t in
            guard failed[t.trackId] == nil else { return false }
            return t.audioFileId == nil || stored[t.trackId]?.audioFileId != t.audioFileId
        }
    }

    func isStored(_ trackId: String) -> Bool { stored[trackId] != nil }

    /// The file and loudness to play a downloaded song from.
    func local(_ trackId: String) -> (url: URL, lufs: Double?)? {
        guard let s = stored[trackId] else { return nil }
        let url = dir.appendingPathComponent(s.file)
        guard FileManager.default.fileExists(atPath: url.path) else {
            stored[trackId] = nil
            persist()
            return nil
        }
        return (url, s.lufs)
    }

    func wants(_ kind: String, _ id: String?) -> Bool {
        collections.contains { $0.kind == kind && $0.id == id }
    }

    /// A collection's state on this phone: how many of its songs are here.
    func state(_ kind: String, _ id: String?) -> (wanted: Bool, stored: Int, total: Int) {
        guard let c = collections.first(where: { $0.kind == kind && $0.id == id }) else { return (false, 0, 0) }
        return (true, min(c.storedCount, c.readyCount), c.trackCount)
    }

    /// Downloaded songs with their details, for the offline library.
    var songs: [Track] { stored.values.compactMap(\.track).sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending } }

    var bytes: Int { stored.values.reduce(0) { $0 + $1.bytes } }
    var wantedCount: Int { manifest?.tracks.count ?? 0 }
    var downloading: Bool { !progress.isEmpty }

    /// How many of the wanted songs are on this phone, while some are still to come (nil once
    /// everything is here). Songs that failed are left out so the banner can finish.
    var overall: (done: Int, total: Int)? {
        guard let manifest else { return nil }
        var done = 0, total = 0
        for t in manifest.tracks where failed[t.trackId] == nil {
            total += 1
            if let file = t.audioFileId, stored[t.trackId]?.audioFileId == file { done += 1 }
        }
        return done < total ? (done, total) : nil
    }

    /// Retries one failed song after the user asked to.
    func retry(_ trackId: String) async {
        failed[trackId] = nil
        lastError = nil
        await sync()
        updatePolling()
    }

    /// Retries every failed song after the user asked to.
    func retryFailed() async {
        failed.removeAll()
        lastError = nil
        await sync()
        updatePolling()
    }

    /// Asks iOS for a background refresh while songs are still waiting on the server or
    /// transferring, so the app can queue the next files even when suspended.
    func scheduleBackgroundRefresh() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: downloadRefreshTaskId)
        guard let api, api.demo == nil, needsPolling else { return }
        let request = BGAppRefreshTaskRequest(identifier: downloadRefreshTaskId)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            downloadLog.error("could not schedule download refresh: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// A downloaded playlist and Liked Songs for screenshots.
    func loadDemo(_ demo: DemoData) {
        let p = demo.playlist("playlist-0")
        let songs = p.tracks
        manifest = DownloadManifest(
            device: DownloadDevice(id: "device-phone", name: "iPhone", platform: "iphone", downloadCodec: "opus_mp4"), version: "demo",
            collections: [
                DownloadCollection(kind: "playlist", id: p.id, title: p.name, artworkUrl: p.artwork, trackCount: songs.count, readyCount: songs.count, storedCount: songs.count, bytes: songs.count * 4_200_000),
                DownloadCollection(kind: "liked", id: nil, title: "Liked Songs", artworkUrl: nil, trackCount: 8, readyCount: 8, storedCount: 5, bytes: 5 * 4_000_000),
            ],
            tracks: songs.map { DownloadTrack(trackId: $0.id, audioFileId: "f-\($0.id)", codec: "opus_mp4", bytes: 4_200_000, ready: true, stored: true, streamUrl: "") },
            unplayable: [])
        for t in songs.prefix(12) {
            stored[t.id] = StoredSong(trackId: t.id, audioFileId: "f-\(t.id)", bytes: 4_200_000, file: "demo", lufs: nil, track: t)
        }
        progress = [songs[12].id: 0.4]
    }

    // MARK: Choosing what to keep

    func toggle(_ kind: String, _ id: String?) async throws -> Bool {
        guard let api, api.demo == nil else { return !wants(kind, id) }
        let device = try await ensureDevice()
        let removing = wants(kind, id)
        struct Key: Encodable { let kind: String; let id: String? }
        try await api.call(removing ? "DELETE" : "PUT", "/api/downloads/\(device)/collections", body: Key(kind: kind, id: id))
        etag = nil
        await sync()
        if !removing { await warmPage(kind, id) }
        return !removing
    }

    /// Keeps one song on this phone or lets it go (web `downloads.setSongs`).
    func setSong(_ trackId: String, _ want: Bool) async throws -> Bool {
        if wants("track", trackId) == want { return want }
        return try await toggle("track", trackId)
    }

    func clear() async throws {
        guard let api, api.demo == nil else { return }
        let device = try await ensureDevice()
        try await api.call("DELETE", "/api/downloads/\(device)")
        etag = nil
        await sync()
    }

    private func ensureDevice() async throws -> String {
        if let id = deviceId { return id }
        await sync()
        guard let id = deviceId else { throw APIError.offline }
        return id
    }

    /// Saves the page of a downloaded collection so it opens offline.
    private func warmPage(_ kind: String, _ id: String?) async {
        guard let api else { return }
        switch (kind, id) {
        case ("playlist", let id?): _ = try? await api.playlist(id)
        case ("album", let id?): _ = try? await api.album(id)
        case ("liked", _): _ = try? await api.likedTracks()
        default: break
        }
    }

    // MARK: Keeping in step with the server

    func sync() async {
        guard let api, api.demo == nil else { return }
        if running {
            again = true
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                syncWaiters.append(continuation)
            }
            return
        }
        running = true
        repeat {
            again = false
            do { try await syncOnce(api) } catch {
                if (error as? APIError)?.code != "offline" { lastError = error.localizedDescription }
            }
        } while again
        running = false
        let waiters = syncWaiters
        syncWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    private func syncOnce(_ api: API) async throws {
        var headers: [String: String] = [:]
        if let etag { headers["If-None-Match"] = etag }
        let (data, http) = try await api.raw("GET", "/api/downloads", headers: headers)
        var fresh = false
        if http.statusCode != 304 {
            let m = try api.decode(DownloadManifest.self, data, "/api/downloads")
            etag = http.value(forHTTPHeaderField: "ETag")
            fresh = m != manifest
            manifest = m
            try? data.write(to: manifestFile, options: .atomic)
            // The server learns this phone takes Opus in MP4 files, a copy of the stored audio made in milliseconds.
            if m.device.platform != "iphone" || m.device.downloadCodec != "opus_mp4" {
                struct Describe: Encodable { let platform: String; let downloadCodec: String }
                try await api.call("PATCH", "/api/devices/\(m.device.id)", body: Describe(platform: "iphone", downloadCodec: "opus_mp4"))
                etag = nil
                again = true
                return
            }
        }
        guard let manifest else { return }
        if fresh { pollDelay = 3 } else { pollDelay = min(pollDelay * 1.5, 15) }
        lastError = nil
        let wanted = Dictionary(manifest.tracks.map { ($0.trackId, $0) }, uniquingKeysWith: { a, _ in a })
        var changed = false
        for (id, song) in stored where wanted[id] == nil {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(song.file))
            stored[id] = nil
            changed = true
        }
        for id in Array(failed.keys) where wanted[id] == nil {
            failed[id] = nil
        }
        if changed { persist() }
        let todo = manifest.tracks.filter { t in
            guard t.ready, let audioFileId = t.audioFileId, failed[t.trackId] == nil else { return false }
            return stored[t.trackId]?.audioFileId != audioFileId
        }
        let active = await session.allTasks.compactMap(\.taskDescription)
        let inFlight = Set(active.map { $0.split(separator: "|").first.map(String.init) ?? "" })
        for t in todo where !inFlight.contains(t.trackId) {
            var req = URLRequest(url: api.url(t.streamUrl))
            if let cookie = api.cookieHeader { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
            let task = session.downloadTask(with: req)
            task.taskDescription = "\(t.trackId)|\(t.audioFileId ?? "")|\(t.bytes ?? 0)"
            progress[t.trackId] = 0
            task.resume()
        }
        if changed || manifest.tracks.contains(where: { $0.stored != (stored[$0.trackId]?.audioFileId == $0.audioFileId) }) {
            scheduleReport()
        }
        if fresh {
            for c in manifest.collections { await warmPage(c.kind, c.id) }
        }
        updatePolling()
    }

    private func updatePolling() {
        guard let api, api.demo == nil else { return }
        if needsPolling {
            guard pollTask == nil else { return }
            pollTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let delay = self?.pollDelay else { return }
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                    guard let self, !Task.isCancelled else { return }
                    if !self.needsPolling {
                        self.pollTask = nil
                        return
                    }
                    await self.sync()
                }
            }
        } else {
            pollTask?.cancel()
            pollTask = nil
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: downloadRefreshTaskId)
        }
    }

    private func progressed(_ desc: String, _ share: Double) {
        guard let id = desc.split(separator: "|").first.map(String.init) else { return }
        progress[id] = share
    }

    private func finished(_ desc: String, _ file: URL?, _ error: String?) {
        let parts = desc.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3 else {
            downloadLog.error("download finished without a task description")
            return
        }
        let (trackId, audioFileId) = (parts[0], parts[1])
        progress[trackId] = nil
        guard manifest?.tracks.contains(where: { $0.trackId == trackId }) == true else {
            if let file { try? FileManager.default.removeItem(at: file) }
            return
        }
        guard let file else {
            fail(trackId, error ?? "The song could not be downloaded.")
            return
        }
        let name = "\(trackId).m4a"
        let dest = dir.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        do { try FileManager.default.moveItem(at: file, to: dest) } catch {
            fail(trackId, error.localizedDescription)
            return
        }
        let size = (try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? Int(parts[2]) ?? 0
        failed[trackId] = nil
        stored[trackId] = StoredSong(trackId: trackId, audioFileId: audioFileId, bytes: size, file: name, lufs: stored[trackId]?.lufs, track: stored[trackId]?.track)
        persist()
        scheduleReport()
        Task { await describe(trackId) }
        updatePolling()
    }

    private func fail(_ trackId: String, _ message: String) {
        failed[trackId] = DownloadFailure(trackId: trackId, message: message, title: stored[trackId]?.track?.title)
        downloadLog.error("download failed for \(trackId, privacy: .public): \(message, privacy: .public)")
        updatePolling()
        Task { await describeFailure(trackId) }
    }

    /// The song's details and loudness, for playing it offline at the right level.
    private func describe(_ trackId: String) async {
        guard let api else { return }
        if stored[trackId]?.track == nil {
            do {
                let tracks = try await api.tracks([trackId])
                if let t = tracks.first { stored[trackId]?.track = t }
            } catch {
                downloadLog.error("could not load details for downloaded song: \(error.localizedDescription, privacy: .public)")
            }
        }
        if stored[trackId]?.lufs == nil {
            do {
                let p = try await api.prepare(trackId)
                stored[trackId]?.lufs = p.loudnessLufs
            } catch {
                downloadLog.error("could not read loudness for downloaded song: \(error.localizedDescription, privacy: .public)")
            }
        }
        persist()
    }

    private func describeFailure(_ trackId: String) async {
        guard let api, failed[trackId] != nil, failed[trackId]?.title == nil else { return }
        do {
            let tracks = try await api.tracks([trackId])
            if let t = tracks.first { failed[trackId]?.title = t.title }
        } catch {
            downloadLog.error("could not load details for failed download: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func scheduleReport(after delay: Double = 2) {
        reportTask?.cancel()
        reportTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard !Task.isCancelled else { return }
            await self?.report()
        }
    }

    private func report() async {
        guard let api, let device = deviceId else { return }
        struct Stored: Encodable { let trackId: String; let audioFileId: String; let bytes: Int }
        struct Report: Encodable { let stored: [Stored]; let removed: [String]; let full: Bool }
        let body = Report(stored: stored.values.map { Stored(trackId: $0.trackId, audioFileId: $0.audioFileId, bytes: $0.bytes) }, removed: [], full: true)
        do {
            try await api.call("POST", "/api/downloads/\(device)/report", body: body)
            etag = nil
            lastError = nil
            await sync()
        } catch {
            downloadLog.error("download report failed: \(error.localizedDescription, privacy: .public)")
            if (error as? APIError)?.code != "offline" {
                lastError = "Couldn't report downloads: \(error.localizedDescription)"
                scheduleReport(after: 10)
            }
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(stored) { try? data.write(to: indexFile, options: .atomic) }
    }

    /// Removes every downloaded file from the phone (sign out).
    func wipe() {
        pollTask?.cancel(); pollTask = nil
        reportTask?.cancel(); reportTask = nil
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: downloadRefreshTaskId)
        session.getAllTasks { tasks in tasks.forEach { $0.cancel() } }
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        stored = [:]
        manifest = nil
        progress = [:]
        failed = [:]
        lastError = nil
        pollDelay = 3
        etag = nil
    }
}

/// URLSession calls this on its own queue; the downloaded file must be moved before the call
/// returns, so that part happens here and the rest hops to the main actor.
nonisolated final class DownloadSessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let staging: URL
    var onFinish: @Sendable (String, URL?, String?) -> Void = { _, _, _ in }
    var onProgress: @Sendable (String, Double) -> Void = { _, _ in }
    var onEventsDone: @Sendable () -> Void = {}

    init(staging: URL) { self.staging = staging }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let desc = downloadTask.taskDescription ?? ""
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            onFinish(desc, nil, "The server answered \(status).")
            return
        }
        let dest = staging.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            onFinish(desc, dest, nil)
        } catch {
            onFinish(desc, nil, error.localizedDescription)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error { onFinish(task.taskDescription ?? "", nil, error.localizedDescription) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(downloadTask.taskDescription ?? "", Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) { onEventsDone() }
}
