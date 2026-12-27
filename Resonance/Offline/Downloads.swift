import AVFoundation
import BackgroundTasks
import Foundation
import OSLog

nonisolated let downloadLog = Logger(subsystem: "com.riqvip.resonance", category: "downloads")
nonisolated let downloadRefreshTaskId = "com.riqvip.resonance.downloads.refresh"

// On-device downloads (docs/api.md §9, ADR 0052). The server keeps the list of what this phone
// wants (collections expanded to songs); the phone fetches what it lacks as real files with a
// background URLSession, deletes what is no longer wanted and reports what it holds.
//
// Songs the server is still preparing can't be queued yet. While some are, the session also
// holds one waiting manifest request (`GET /api/downloads?wait`): the server answers it when
// songs become ready, iOS wakes the suspended app for the answer, and the app queues their
// files before it goes back to sleep. So a download finishes without the app being opened.

/// The waiting manifest request's task description starts with this, then `|` and the time it
/// started (song tasks use `trackId|fileId|bytes`).
nonisolated let downloadWaitTask = "wait"
/// How long the server holds the waiting request when nothing changes.
nonisolated let downloadWaitSeconds = 600

nonisolated struct DownloadTrack: Codable, Hashable, Sendable {
    var trackId: String
    var audioFileId: String?
    var codec: String
    var bytes: Int?
    var ready: Bool
    var stored: Bool
    var streamUrl: String
    /// Songs combined into this one lately: this phone may still have it under their ID.
    var previousIds: [String]?
}

nonisolated struct DownloadCollection: Codable, Hashable, Sendable, Identifiable {
    var kind: String
    var id: String?
    var title: String
    var artworkUrl: String?
    var trackCount: Int
    /// Songs with nothing to play from, which can't be downloaded (counted in `trackCount`).
    /// Absent from servers before 0.42.
    var unplayableCount: Int?
    var readyCount: Int
    var storedCount: Int
    var bytes: Int

    var key: String { "\(kind):\(id ?? "")" }
    /// The songs that can be downloaded: a collection is done when all of these are here.
    var downloadable: Int { max(0, trackCount - (unplayableCount ?? 0)) }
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

nonisolated extension StoredSong {
    /// The song's details may have a shape this build doesn't know (written by a newer one): then
    /// they are read again from the server. Its file must not be forgotten for that.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trackId = try c.decode(String.self, forKey: .trackId)
        audioFileId = try c.decode(String.self, forKey: .audioFileId)
        bytes = try c.decode(Int.self, forKey: .bytes)
        file = try c.decode(String.self, forKey: .file)
        lufs = try? c.decodeIfPresent(Double.self, forKey: .lufs)
        track = try? c.decodeIfPresent(Track.self, forKey: .track)
    }
}

nonisolated struct DownloadFailure: Hashable, Sendable, Identifiable {
    var trackId: String
    var message: String
    var title: String?
    /// The file that failed: another one (a new source, a trim) starts fresh.
    var audioFileId: String?
    /// The server was busy or away too often in a row; opening the app tries again.
    var temporary = false
    var id: String { trackId }
}

/// Why a transfer didn't work.
nonisolated struct DownloadProblem: Sendable {
    var message: String
    /// Trying again later can help: the server restarts, is busy, or the file just changed.
    var temporary: Bool

    static func answered(_ status: Int) -> DownloadProblem {
        DownloadProblem(message: "The server answered \(status).",
                        temporary: status == 0 || status >= 500 || [401, 408, 409, 425, 429].contains(status))
    }

    static func failed(_ error: any Error) -> DownloadProblem {
        let network: [URLError.Code] = API.offlineCodes + [.resourceUnavailable, .badServerResponse, .callIsActive]
        let temporary = (error as? URLError).map { network.contains($0.code) } ?? false
        return DownloadProblem(message: error.localizedDescription, temporary: temporary)
    }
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

    @ObservationIgnored var api: API? {
        didSet { if api != nil { accepting = true } }
    }
    /// False after signing out: a file that was still on its way isn't kept.
    @ObservationIgnored private var accepting = true
    /// The index has been read. Until it has, nothing is fetched, removed or written over it.
    @ObservationIgnored private var loaded = false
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
    @ObservationIgnored private var coverTask: Task<Void, Never>?
    /// Waiting requests that failed in a row; after three the app waits until it's opened again.
    @ObservationIgnored private var waitFailures = 0
    /// Songs whose transfer failed for now: how often, and when the next try may start.
    @ObservationIgnored private var retries: [String: (count: Int, after: Date)] = [:]
    /// Goes up with every change of what is stored, to tell whether the server has heard of it.
    @ObservationIgnored private var storeVersion = 0
    @ObservationIgnored private var reported: (version: Int, at: Date)?
    /// Something was removed on this phone: the big removal that follows is meant.
    @ObservationIgnored private var removalAsked = Date.distantPast
    /// The new device that got this phone's old list after signing in again.
    @ObservationIgnored private var carriedTo: String?
    @ObservationIgnored private let defaults: UserDefaults
    /// iOS asked the app to finish its background session events before the handler arrived.
    @ObservationIgnored private var eventsDoneEarly = false
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let delegate: DownloadSessionDelegate

    static let sessionId = "com.riqvip.resonance.downloads"
    /// Per-device setting (default off = Wi-Fi only; on = Wi-Fi and cellular).
    nonisolated static let cellularKey = "downloadOverCellular"

    nonisolated static func allowCellular(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: cellularKey)
    }

    /// Builds a download request with the cellular/expensive-network policy applied per task.
    /// Background URLSessions keep `allowsCellularAccess = true` on the session configuration so
    /// individual tasks enforce the current choice without recreating the background session.
    nonisolated static func downloadRequest(url: URL, cookie: String?, allowCellular: Bool) -> URLRequest {
        var req = URLRequest(url: url)
        if let cookie { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
        req.allowsCellularAccess = allowCellular
        req.allowsExpensiveNetworkAccess = allowCellular
        return req
    }

    /// `folder` and `configuration` are for tests; the app uses its own folder and session.
    init(folder: URL? = nil, configuration: URLSessionConfiguration? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let base = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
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
        // What was left here never made it into the index.
        for name in (try? FileManager.default.contentsOfDirectory(atPath: staging.path)) ?? [] {
            try? FileManager.default.removeItem(at: staging.appendingPathComponent(name))
        }
        delegate = DownloadSessionDelegate(staging: staging)
        session = Self.makeSession(delegate, configuration)
        loadSaved()
        delegate.onFinish = { [weak self] desc, file, problem in Task { @MainActor in self?.finished(desc, file, problem) } }
        delegate.onCancel = { [weak self] desc in Task { @MainActor in self?.cancelled(desc) } }
        delegate.onProgress = { [weak self] desc, share in Task { @MainActor in self?.progressed(desc, share) } }
        delegate.onWaitDone = { [weak self] ok in Task { @MainActor in await self?.waitDone(ok) } }
        delegate.onEventsDone = { [weak self] in Task { @MainActor in await self?.eventsDone() } }
    }

    /// Reads what this phone has. False while iOS doesn't let the app read its files (started in
    /// the background before the first unlock after a restart): taking that for "nothing is
    /// stored" would download everything again.
    @discardableResult
    private func loadSaved() -> Bool {
        if loaded { return true }
        let files = FileManager.default
        var saved: [String: StoredSong] = [:]
        if files.fileExists(atPath: indexFile.path) {
            guard let data = try? Data(contentsOf: indexFile) else {
                downloadLog.error("the download index can't be read yet")
                return false
            }
            if let read = Self.readIndex(data) {
                saved = read
            } else {
                downloadLog.error("the download index is damaged; rebuilding it from the files")
                let kept = dir.appendingPathComponent("index-damaged.json")
                try? files.removeItem(at: kept)
                try? files.copyItem(at: indexFile, to: kept)
            }
        }
        if let data = try? Data(contentsOf: manifestFile) { manifest = try? APIJSON.decode(DownloadManifest.self, data) }
        // Keep only entries whose file is still there.
        stored = saved.filter { files.fileExists(atPath: dir.appendingPathComponent($0.value.file).path) }
        loaded = true
        adoptFiles()
        return true
    }

    /// One entry this build can't read doesn't lose the others.
    nonisolated static func readIndex(_ data: Data) -> [String: StoredSong]? {
        guard let entries = try? JSONDecoder().decode([String: Loose<StoredSong>].self, from: data) else { return nil }
        return entries.compactMapValues(\.value)
    }

    /// Files without an entry (a damaged index, or the app was ended between the two) count as
    /// stored when the last list says which version of the song they are.
    private func adoptFiles() {
        guard let manifest else { return }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        let loose = Set(names.filter { $0.hasSuffix(".m4a") }.map { String($0.dropLast(4)) })
            .subtracting(stored.keys).subtracting(stored.values.map { String($0.file.dropLast(4)) })
        guard !loose.isEmpty else { return }
        var adopted = 0
        for t in manifest.tracks where loose.contains(t.trackId) {
            guard let fileId = t.audioFileId else { continue }
            let name = "\(t.trackId).m4a"
            let size = (try? dir.appendingPathComponent(name).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size > 0, t.stored || t.bytes == size else { continue }
            stored[t.trackId] = StoredSong(trackId: t.trackId, audioFileId: fileId, bytes: size, file: name, lufs: nil, track: nil)
            adopted += 1
        }
        guard adopted > 0 else { return }
        downloadLog.notice("\(adopted, privacy: .public) downloaded files are back in the index")
        persist()
    }

    /// iOS woke the app for its download session: queue what became ready, then let iOS
    /// suspend it again (calling the handler before queueing would lose the next files).
    private func eventsDone() async {
        await sync()
        await saveNow()
        if let done = backgroundDone {
            backgroundDone = nil
            done()
        } else {
            eventsDoneEarly = true
        }
    }

    /// The handler iOS gave for this wake-up; called at once if the events are already handled.
    func setBackgroundDone(_ done: @escaping () -> Void) {
        if eventsDoneEarly {
            eventsDoneEarly = false
            done()
        } else {
            backgroundDone = done
        }
    }

    /// The app is open again: waiting requests that failed get another go.
    /// So do songs the server was too busy for.
    func cameForward() {
        waitFailures = 0
        retries = [:]
        failed = failed.filter { !$0.value.temporary }
    }

    private func waitDone(_ ok: Bool) async {
        waitFailures = ok ? 0 : waitFailures + 1
        if !ok { downloadLog.error("waiting download request failed (\(self.waitFailures, privacy: .public) in a row)") }
        await sync()
    }

    private static func makeSession(_ delegate: DownloadSessionDelegate, _ configuration: URLSessionConfiguration?) -> URLSession {
        if let configuration { return URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil) }
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionId)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        // One connection is the waiting manifest request; three stay for song files.
        config.httpMaximumConnectionsPerHost = 4
        // The waiting request sends nothing until the server answers (up to 10 minutes).
        config.timeoutIntervalForRequest = TimeInterval(downloadWaitSeconds + 120)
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

    /// Songs the server is still preparing: only the waiting request can catch them in the background.
    private var waitingOnServer: Bool {
        guard let manifest else { return false }
        return manifest.tracks.contains { $0.audioFileId == nil && failed[$0.trackId] == nil }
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
        return (true, min(c.storedCount, c.readyCount), c.downloadable)
    }

    /// Downloaded songs with their details, for the offline library.
    var songs: [Track] { stored.values.compactMap(\.track).sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending } }

    var bytes: Int { stored.values.reduce(0) { $0 + $1.bytes } }
    var wantedCount: Int { manifest?.tracks.count ?? 0 }
    var downloading: Bool { !progress.isEmpty }
    /// Songs are queued, Download over cellular is off, and the phone is currently on cellular.
    var waitingForWifi: Bool {
        overall != nil && !Self.allowCellular() && Connectivity.shared.online && Connectivity.shared.onCellular
    }

    /// Re-queues pending (not yet completed) download tasks with the new cellular policy without
    /// touching any already-downloaded files or the local download index.
    func cellularSettingChanged() async {
        let allow = Self.allowCellular()
        coverTask?.cancel()
        coverTask = nil
        let tasks = await session.allTasks
        for task in tasks {
            if task.originalRequest?.allowsCellularAccess != allow
                || task.originalRequest?.allowsExpensiveNetworkAccess != allow {
                task.cancel()
            }
        }
        await sync()
    }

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
        retries[trackId] = nil
        lastError = nil
        await sync()
        updatePolling()
    }

    /// Retries every failed song after the user asked to.
    func retryFailed() async {
        failed.removeAll()
        retries.removeAll()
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
        if removing { removalAsked = Date() }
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
        removalAsked = Date()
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
        case ("playlist", let id?): if let p = try? await api.playlist(id) { refreshDetails(p.items.compactMap(\.track)) }
        case ("album", let id?): if let a = try? await api.album(id) { refreshDetails(a.tracks.compactMap(\.track)) }
        case ("liked", _): if let l = try? await api.likedTracks() { refreshDetails(l.map(\.track)) }
        default: break
        }
    }

    /// A title, artist or cover changed since the song was downloaded.
    private func refreshDetails(_ tracks: [Track]) {
        var changed = false
        for t in tracks {
            guard let old = stored[t.id]?.track, old.title != t.title || old.artists != t.artists || old.album != t.album
                || old.artworkUrl != t.artworkUrl || old.artworkColor != t.artworkColor else { continue }
            stored[t.id]?.track = t
            changed = true
        }
        if changed { persist() }
    }

    /// What a download lacks because a request after it failed (iOS put the app to sleep).
    private func fillDetails(_ api: API) async {
        let bare = stored.values.filter { $0.track == nil }.map(\.trackId)
        if !bare.isEmpty, let tracks = try? await api.tracks(bare) {
            for t in tracks where stored[t.id] != nil && stored[t.id]?.track == nil { stored[t.id]?.track = t }
            persist()
        }
        // A few at a time: each is a request of its own.
        for id in stored.values.filter({ $0.lufs == nil }).map(\.trackId).prefix(20) {
            guard let p = try? await api.prepare(id), let lufs = p.loudnessLufs else { continue }
            stored[id]?.lufs = lufs
            changedLoudness = true
        }
        if changedLoudness { changedLoudness = false; persist() }
    }
    @ObservationIgnored private var changedLoudness = false

    // MARK: Keeping in step with the server

    func sync() async {
        guard let api, api.demo == nil, accepting, loadSaved() else { return }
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
        var warm: [DownloadCollection] = []
        if http.statusCode != 304 {
            let m = try api.decode(DownloadManifest.self, data, "/api/downloads")
            // Signed in again, this phone is a new device with an empty list: it keeps what the
            // old one had. Nothing may be removed because of a list that was never its own.
            if let old = manifest, old.device.id != m.device.id, carriedTo != m.device.id, !old.collections.isEmpty {
                try await carryOver(old, to: m, api)
                carriedTo = m.device.id
                etag = nil
                again = true
                return
            }
            etag = http.value(forHTTPHeaderField: "ETag")
            fresh = m != manifest
            // Lists that are new or have other songs than before; not all of them for every like.
            let known = Dictionary((manifest?.collections ?? []).map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
            warm = m.collections.filter { c in
                guard let old = known[c.key] else { return true }
                return old.trackCount != c.trackCount || old.title != c.title || old.artworkUrl != c.artworkUrl
            }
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
        // Still in a downloaded list, but YouTube doesn't give it out any more, or not right now:
        // the copy here may be the last one.
        let kept = Set(manifest.unplayable)
        if keepCombined(manifest.tracks) { changed = true }
        let unwanted = stored.filter { wanted[$0.key] == nil && !kept.contains($0.key) }
        if mayRemove(unwanted.count) {
            for (id, song) in unwanted {
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(song.file))
                stored[id] = nil
                changed = true
            }
        }
        for (id, failure) in failed where wanted[id] == nil || wanted[id]?.audioFileId != failure.audioFileId {
            failed[id] = nil
            retries[id] = nil
        }
        if changed { persist() }
        keepCovers(manifest)
        let todo = manifest.tracks.filter { t in
            guard t.ready, let audioFileId = t.audioFileId, failed[t.trackId] == nil else { return false }
            return stored[t.trackId]?.audioFileId != audioFileId
        }
        let active = await session.allTasks.compactMap(\.taskDescription)
        let inFlight = Set(active.map { $0.split(separator: "|").first.map(String.init) ?? "" })
        let allowCellular = Self.allowCellular()
        for t in todo where !inFlight.contains(t.trackId) {
            let req = Self.downloadRequest(url: api.url(t.streamUrl), cookie: api.cookieHeader, allowCellular: allowCellular)
            let task = session.downloadTask(with: req)
            task.taskDescription = "\(t.trackId)|\(t.audioFileId ?? "")|\(t.bytes ?? 0)"
            // After a failure iOS waits, also while the app is asleep.
            if let retry = retries[t.trackId], retry.after > Date() { task.earliestBeginDate = retry.after }
            progress[t.trackId] = 0
            task.resume()
        }
        // The server doesn't know what is here. (A song it has no file for yet can't be here.) What
        // it was just told isn't told again.
        let unknown = manifest.tracks.contains { t in
            t.stored != (t.audioFileId != nil && stored[t.trackId]?.audioFileId == t.audioFileId)
        }
        let told = reported.map { $0.version == storeVersion && Date().timeIntervalSince($0.at) < 600 } ?? false
        if changed || (unknown && !told) { scheduleReport() }
        if fresh {
            for c in warm { await warmPage(c.kind, c.id) }
            await fillDetails(api)
        }
        let waiting = await session.allTasks.filter { $0.taskDescription?.hasPrefix(downloadWaitTask + "|") == true }
        if waitingOnServer {
            if waiting.isEmpty && waitFailures < 3, let etag {
                var req = Self.downloadRequest(
                    url: api.url("/api/downloads?wait=\(downloadWaitSeconds)"),
                    cookie: api.cookieHeader,
                    allowCellular: allowCellular
                )
                req.setValue(etag, forHTTPHeaderField: "If-None-Match")
                let task = session.downloadTask(with: req)
                task.taskDescription = "\(downloadWaitTask)|\(Date().timeIntervalSince1970)"
                task.resume()
            }
        } else {
            waiting.forEach { $0.cancel() }
        }
        updatePolling()
    }

    /// Puts the collections of this phone's old list on the device it is now.
    private func carryOver(_ old: DownloadManifest, to m: DownloadManifest, _ api: API) async throws {
        struct Key: Encodable { let kind: String; let id: String? }
        let there = Set(m.collections.map(\.key))
        for c in old.collections where !there.contains(c.key) {
            do {
                try await api.call("PUT", "/api/downloads/\(m.device.id)/collections", body: Key(kind: c.kind, id: c.id))
            } catch let error as APIError where error.status == 404 || error.status == 422 {
                // Deleted meanwhile: its songs go with the next sync.
                downloadLog.error("a downloaded collection is gone: \(error.message, privacy: .public)")
            }
        }
    }

    /// Two songs were combined: the file downloaded for the one that is gone is the other one's now,
    /// when it is the same audio. The file itself stays where it is; it may be playing.
    private func keepCombined(_ tracks: [DownloadTrack]) -> Bool {
        var changed = false
        for t in tracks where stored[t.trackId] == nil {
            guard let old = t.previousIds?.first(where: { stored[$0] != nil && stored[$0]?.audioFileId == t.audioFileId }),
                  var song = stored[old] else { continue }
            song.trackId = t.trackId
            // Its details are the kept song's: read again.
            song.track = nil
            stored[t.trackId] = song
            stored[old] = nil
            changed = true
        }
        return changed
    }

    /// A list that suddenly lacks a hundred songs or more may be the server's mistake (a restored
    /// backup). Unless something was removed on this phone, they only go when the list still says
    /// so an hour later.
    private func mayRemove(_ count: Int) -> Bool {
        let key = "downloads.bigRemovalSince"
        guard count >= 100, Date().timeIntervalSince(removalAsked) > 600 else {
            defaults.removeObject(forKey: key)
            return true
        }
        guard let since = defaults.object(forKey: key) as? Date else {
            defaults.set(Date(), forKey: key)
            downloadLog.notice("\(count, privacy: .public) downloads aren't wanted any more; removing them in an hour")
            return false
        }
        guard Date().timeIntervalSince(since) >= 3600 else { return false }
        defaults.removeObject(forKey: key)
        return true
    }

    /// Covers of what's downloaded go with it: kept for offline, removed once unused. Songs
    /// downloaded before 0.42 get theirs here too.
    private func keepCovers(_ manifest: DownloadManifest) {
        let songs = stored.values.compactMap { $0.track?.artworkUrl }
        let collections = manifest.collections.compactMap(\.artworkUrl)
        let covers = OfflineCovers.shared
        covers.prune(keeping: Set(songs + collections))
        let missing = (collections + songs).filter { !covers.has($0) }
        guard !missing.isEmpty, coverTask == nil else { return }
        coverTask = Task { [weak self] in
            await covers.keep(missing)
            self?.coverTask = nil
        }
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

    private func cancelled(_ desc: String) {
        guard let id = desc.split(separator: "|").first.map(String.init) else { return }
        progress[id] = nil
    }

    func finished(_ desc: String, _ file: URL?, _ problem: DownloadProblem?) {
        let parts = desc.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3 else {
            downloadLog.error("download finished without a task description")
            return
        }
        let (trackId, audioFileId) = (parts[0], parts[1])
        progress[trackId] = nil
        // Without a list (none was saved yet) the file is kept; the next sync knows if it's wanted.
        guard accepting, loadSaved(), manifest?.tracks.contains(where: { $0.trackId == trackId }) ?? true else {
            if let file { try? FileManager.default.removeItem(at: file) }
            return
        }
        guard let file else {
            fail(trackId, audioFileId, problem ?? DownloadProblem(message: "The song could not be downloaded.", temporary: true))
            return
        }
        // Cut short on the way: fetched again, a few times at most.
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if let expected = Int(parts[2]), expected > 0, size < expected, (retries[trackId]?.count ?? 0) < 3 {
            try? FileManager.default.removeItem(at: file)
            fail(trackId, audioFileId, DownloadProblem(message: "Only \(size) of \(expected) bytes arrived.", temporary: true))
            return
        }
        // The usual name may still hold a combined song's file (`keepCombined`).
        let usual = "\(trackId).m4a"
        let taken = stored.values.contains { $0.file == usual && $0.trackId != trackId }
        let name = taken ? "\(trackId)-\(audioFileId.prefix(8)).m4a" : usual
        let dest = dir.appendingPathComponent(name)
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                _ = try FileManager.default.replaceItemAt(dest, withItemAt: file)
            } else {
                try FileManager.default.moveItem(at: file, to: dest)
            }
        } catch {
            try? FileManager.default.removeItem(at: file)
            fail(trackId, audioFileId, .failed(error))
            return
        }
        failed[trackId] = nil
        retries[trackId] = nil
        let old = stored[trackId]
        if let old, old.file != name { try? FileManager.default.removeItem(at: dir.appendingPathComponent(old.file)) }
        // Another file has another loudness.
        stored[trackId] = StoredSong(trackId: trackId, audioFileId: audioFileId, bytes: size, file: name,
                                     lufs: old?.audioFileId == audioFileId ? old?.lufs : nil, track: old?.track)
        persist()
        scheduleReport()
        Task { await describe(trackId) }
        updatePolling()
    }

    private func fail(_ trackId: String, _ audioFileId: String, _ problem: DownloadProblem) {
        downloadLog.error("download failed for \(trackId, privacy: .public): \(problem.message, privacy: .public)")
        let tries = (retries[trackId]?.count ?? 0) + 1
        if problem.temporary && tries <= 6 {
            // 15 s, 30 s, 1 min … 8 min. iOS starts it then, whether or not the app is open.
            retries[trackId] = (tries, Date().addingTimeInterval(15 * pow(2, Double(tries - 1))))
            Task { await sync() }
            return
        }
        failed[trackId] = DownloadFailure(trackId: trackId, message: problem.message, title: stored[trackId]?.track?.title,
                                          audioFileId: audioFileId, temporary: problem.temporary)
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
        if let cover = stored[trackId]?.track?.artworkUrl { await OfflineCovers.shared.keep([cover]) }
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
            let version = storeVersion
            try await api.call("POST", "/api/downloads/\(device)/report", body: body)
            reported = (version, Date())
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
        // Never over an index that hasn't been read.
        guard loaded else { return }
        storeVersion += 1
        // With the details of 3,000 songs the index is 3 MB: written every few seconds at most,
        // not twice per song. A file that isn't in it yet is found again at the next start.
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await self?.saveNow()
        }
    }

    /// Writes the index now (the app goes to the background).
    func saveNow() async {
        saveTask?.cancel()
        saveTask = nil
        guard loaded, savedVersion != storeVersion else { return }
        savedVersion = storeVersion
        let (songs, file) = (stored, indexFile)
        let before = writing
        let task = Task.detached(priority: .utility) {
            await before?.value
            do { try JSONEncoder().encode(songs).write(to: file, options: .atomic) } catch {
                downloadLog.error("could not save the download index: \(error.localizedDescription, privacy: .public)")
            }
        }
        writing = task
        await task.value
    }

    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var writing: Task<Void, Never>?
    @ObservationIgnored private var savedVersion = 0

    /// Whether a stored file can't be played at all, asked when the player gave up on it. Only an
    /// answer about the file itself counts: iOS's audio service can fail for a moment too.
    func isDamaged(_ trackId: String) async -> Bool {
        guard let url = local(trackId)?.url else { return false }
        do {
            return try await !AVURLAsset(url: url).load(.isPlayable)
        } catch {
            let broken: [AVError.Code] = [.fileFormatNotRecognized, .fileFailedToParse, .invalidSourceMedia, .decodeFailed]
            return (error as? AVError).map { broken.contains($0.code) } ?? false
        }
    }

    /// Throws one damaged file away; the next sync fetches it again.
    func discard(_ trackId: String) {
        guard let song = stored[trackId] else { return }
        downloadLog.error("a downloaded file can't be played: \(trackId, privacy: .public)")
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(song.file))
        stored[trackId] = nil
        persist()
        Task { await sync() }
    }

    /// Removes every downloaded file from the phone (sign out).
    func wipe() {
        waitFailures = 0
        coverTask?.cancel(); coverTask = nil
        OfflineCovers.shared.wipe()
        pollTask?.cancel(); pollTask = nil
        reportTask?.cancel(); reportTask = nil
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: downloadRefreshTaskId)
        session.getAllTasks { tasks in tasks.forEach { $0.cancel() } }
        saveTask?.cancel(); saveTask = nil
        savedVersion = storeVersion
        for folder in [dir, staging] {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        accepting = false
        loaded = true
        stored = [:]
        manifest = nil
        progress = [:]
        failed = [:]
        retries = [:]
        reported = nil
        carriedTo = nil
        defaults.removeObject(forKey: "downloads.bigRemovalSince")
        lastError = nil
        pollDelay = 3
        etag = nil
    }
}

/// URLSession calls this on its own queue; the downloaded file must be moved before the call
/// returns, so that part happens here and the rest hops to the main actor.
nonisolated final class DownloadSessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let staging: URL
    var onFinish: @Sendable (String, URL?, DownloadProblem?) -> Void = { _, _, _ in }
    var onCancel: @Sendable (String) -> Void = { _ in }
    var onProgress: @Sendable (String, Double) -> Void = { _, _ in }
    /// The waiting manifest request ended: true for an answer (changed or not), false for an error.
    var onWaitDone: @Sendable (Bool) -> Void = { _ in }
    var onEventsDone: @Sendable () -> Void = {}

    init(staging: URL) { self.staging = staging }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let desc = downloadTask.taskDescription ?? ""
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        if desc.hasPrefix(downloadWaitTask + "|") {
            // The answer itself isn't needed: the app reads the manifest again.
            try? FileManager.default.removeItem(at: location)
            // A server before 0.42 ignores `wait` and says "not modified" at once: count that as a
            // failure, so the app stops asking instead of asking again and again.
            let started = Double(desc.split(separator: "|").last ?? "") ?? 0
            let held = Date().timeIntervalSince1970 - started
            onWaitDone(status == 200 || (status == 304 && held > 20))
            return
        }
        guard (200..<300).contains(status) else {
            onFinish(desc, nil, .answered(status))
            return
        }
        let dest = staging.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            onFinish(desc, dest, nil)
        } catch {
            onFinish(desc, nil, .failed(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let error else { return }
        if task.taskDescription?.hasPrefix(downloadWaitTask + "|") == true {
            // Cancelled on purpose once nothing is left to wait for, or when cellular policy changed.
            if (error as? URLError)?.code != .cancelled { onWaitDone(false) }
            return
        }
        if (error as? URLError)?.code == .cancelled {
            // Re-queued because cellular policy changed or wiped: don't record as a download failure.
            onCancel(task.taskDescription ?? "")
            return
        }
        onFinish(task.taskDescription ?? "", nil, .failed(error))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(downloadTask.taskDescription ?? "", Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) { onEventsDone() }
}
