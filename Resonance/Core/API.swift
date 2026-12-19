import Foundation

/// Set while a screen asks for what it showed last time, before the network answers.
nonisolated enum CacheMode {
    @TaskLocal static var only = false
}

nonisolated struct APIError: LocalizedError, Sendable {
    var status: Int
    var code: String
    var message: String
    /// The songs already in the playlist, on `409 duplicate`.
    var duplicateTrackIds: [String]?
    var errorDescription: String? { message }

    static let offline = APIError(status: 0, code: "offline", message: "You're offline.")
}

/// JSON decoding kept off the main actor for big responses (playlists, liked songs, albums).
/// Each call makes its own decoder because JSONDecoder isn't safe to share across threads.
nonisolated enum APIJSON {
    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }

    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        try decoder().decode(T.self, from: data)
    }
}

nonisolated struct APIResolveAnswer: Decodable, Sendable { let id: String }
nonisolated struct APIRadioAnswer: Decodable, Sendable { let tracks: [Track] }
nonisolated struct APIBatchTracksAnswer: Decodable, Sendable { let tracks: Lenient<Track> }
nonisolated struct APIVersionAnswer: Decodable, Sendable { let version: Int }
nonisolated struct APIDevicesAnswer: Decodable, Sendable { let devices: [Device] }

/// Talks to one Resonance server with the session cookie. Every request sends the server's origin,
/// which the server's CSRF check requires on writes.
final class API {
    let server: URL
    private(set) var token: String?
    let demo: DemoData?
    private let session: URLSession
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }()

    init(server: URL, token: String?, demo: DemoData? = nil) {
        self.server = server
        self.token = token
        self.demo = demo
        let config = URLSessionConfiguration.default
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        // Long enough for a slow first search; offline is noticed at once (no network path) or
        // after this (a server that doesn't answer), and screens then fall back to what's cached.
        config.timeoutIntervalForRequest = 30
        config.waitsForConnectivity = false
        session = URLSession(configuration: config)
    }

    /// The session cookie for things that load URLs themselves (the player, image loading).
    var cookieHeader: String? { token.map { "resonance_session=\($0)" } }

    func url(_ path: String) -> URL {
        if path.hasPrefix("http://") || path.hasPrefix("https://"), let url = URL(string: path) { return url }
        return URL(string: server.absoluteString + path) ?? server
    }

    func request(_ method: String, _ path: String, body: Data? = nil, contentType: String = "application/json") -> URLRequest {
        var r = URLRequest(url: url(path))
        r.httpMethod = method
        r.setValue(server.absoluteString, forHTTPHeaderField: "Origin")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let cookieHeader { r.setValue(cookieHeader, forHTTPHeaderField: "Cookie") }
        if let body {
            r.httpBody = body
            r.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        return r
    }

    func raw(_ method: String, _ path: String, body: Data? = nil, headers: [String: String] = [:]) async throws -> (Data, HTTPURLResponse) {
        var req = request(method, path, body: body)
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        return try await perform(req)
    }

    func perform(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        // No network path at all: don't wait for a timeout.
        if demo == nil && !Connectivity.shared.network { throw APIError.offline }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch let error as URLError where Self.offlineCodes.contains(error.code) {
            if demo == nil { Connectivity.shared.unreachable() }
            throw APIError.offline
        }
        guard let http = response as? HTTPURLResponse else { throw APIError(status: 0, code: "bad_response", message: "The server sent something unexpected.") }
        if demo == nil { Connectivity.shared.reached() }
        guard (200..<300).contains(http.statusCode) || http.statusCode == 304 else { throw Self.error(http, data) }
        return (data, http)
    }

    static let offlineCodes: [URLError.Code] = [.notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost, .timedOut, .cannotFindHost, .dataNotAllowed, .internationalRoamingOff, .secureConnectionFailed]

    /// The cache key for a GET: the server and the path, so two servers never mix.
    func cacheKey(_ path: String) -> String { server.absoluteString + path }

    func send<T: Decodable>(_ method: String = "GET", _ path: String, body: (any Encodable)? = nil, as: T.Type = T.self) async throws -> T {
        if let demo {
            guard let data = demo.json(method, path) else { throw APIError.offline }
            return try decode(T.self, data, path)
        }
        let cacheable = method == "GET" && demo == nil
        if cacheable && CacheMode.only {
            guard let saved = ResponseCache.shared.load(cacheKey(path)) else { throw APIError.offline }
            return try decode(T.self, saved, path)
        }
        let data: Data
        do {
            (data, _) = try await raw(method, path, body: try body.map { try encoder.encode($0) })
            if cacheable { ResponseCache.shared.store(data, for: cacheKey(path)) }
        } catch let error as APIError where error.code == "offline" && cacheable {
            // Offline: the last answer this phone saw, if any.
            guard let saved = ResponseCache.shared.load(cacheKey(path)), let value = try? APIJSON.decode(T.self, saved) else { throw error }
            return value
        }
        return try decode(T.self, data, path)
    }

    /// Like `send`, but JSON decoding runs on a background task so big lists never stall the
    /// main actor. Used by the model methods below; `send` stays for tiny settings shapes.
    func sendOffMain<T: Decodable & Sendable>(_ method: String = "GET", _ path: String, body: (any Encodable)? = nil, as: T.Type = T.self) async throws -> T {
        if let demo {
            guard let data = demo.json(method, path) else { throw APIError.offline }
            return try await decodeOffMain(T.self, data, path)
        }
        let cacheable = method == "GET"
        if cacheable && CacheMode.only {
            guard let saved = ResponseCache.shared.load(cacheKey(path)) else { throw APIError.offline }
            return try await decodeOffMain(T.self, saved, path)
        }
        let data: Data
        do {
            (data, _) = try await raw(method, path, body: try body.map { try encoder.encode($0) })
            if cacheable { ResponseCache.shared.store(data, for: cacheKey(path)) }
        } catch let error as APIError where error.code == "offline" && cacheable {
            guard let saved = ResponseCache.shared.load(cacheKey(path)), let value = try? await decodeOffMain(T.self, saved, path) else { throw error }
            return value
        }
        return try await decodeOffMain(T.self, data, path)
    }

    private func decodeOffMain<T: Decodable & Sendable>(_ type: T.Type, _ data: Data, _ path: String) async throws -> T {
        try await Task.detached(priority: .userInitiated) {
            do { return try APIJSON.decode(T.self, data) } catch {
                throw APIError(status: 0, code: "decode", message: "Couldn't read the server's answer for \(path): \(error)")
            }
        }.value
    }

    /// The last saved answer for a GET, without asking the server (screens show it at once).
    func cached<T: Decodable>(_ path: String, as: T.Type = T.self) -> T? {
        guard demo == nil, let data = ResponseCache.shared.load(cacheKey(path)) else { return nil }
        return try? APIJSON.decode(T.self, data)
    }

    /// The cached GET decoded off the main actor, so opening a big cached page stays instant.
    func cachedAsync<T: Decodable & Sendable>(_ path: String, as: T.Type = T.self) async -> T? {
        guard demo == nil, let data = ResponseCache.shared.load(cacheKey(path)) else { return nil }
        return try? await decodeOffMain(T.self, data, path)
    }

    func decode<T: Decodable>(_ type: T.Type, _ data: Data, _ path: String) throws -> T {
        do { return try APIJSON.decode(T.self, data) } catch {
            throw APIError(status: 0, code: "decode", message: "Couldn't read the server's answer for \(path): \(error)")
        }
    }

    func encode(_ value: any Encodable) throws -> Data { try encoder.encode(value) }

    func call(_ method: String, _ path: String, body: (any Encodable)? = nil) async throws {
        if demo != nil { return }
        _ = try await raw(method, path, body: try body.map { try encoder.encode($0) })
    }

    private static func error(_ http: HTTPURLResponse, _ data: Data) -> APIError {
        struct Envelope: Decodable {
            struct Body: Decodable { let code: String; let message: String? }
            let error: Body
            let duplicate_track_ids: [String]?
        }
        if let e = try? JSONDecoder().decode(Envelope.self, from: data) {
            return APIError(status: http.statusCode, code: e.error.code, message: e.error.message ?? e.error.code,
                            duplicateTrackIds: e.duplicate_track_ids)
        }
        return APIError(status: http.statusCode, code: "http_\(http.statusCode)", message: "The server answered \(http.statusCode).")
    }

    // MARK: Sign-in

    func status() async throws -> AuthStatus {
        if demo != nil { return AuthStatus(authenticated: true, passkeyLoginAvailable: true, setupRequired: false) }
        return try await send("GET", "/api/auth/status")
    }

    /// Password login. The session token comes back as a cookie, which this app keeps in the Keychain.
    func login(password: String) async throws -> String {
        struct Body: Encodable { let password: String; let deviceName: String }
        let (_, http) = try await raw("POST", "/api/auth/login", body: try encoder.encode(Body(password: password, deviceName: "Resonance on iPhone")))
        return try sessionToken(http)
    }

    /// Trades the one-time code the web sign-in page handed over for this app's own session.
    func redeem(code: String) async throws -> String {
        struct Body: Encodable { let code: String; let deviceName: String }
        let (_, http) = try await raw("POST", "/api/auth/app-code/redeem", body: try encoder.encode(Body(code: code, deviceName: "Resonance on iPhone")))
        return try sessionToken(http)
    }

    private func sessionToken(_ http: HTTPURLResponse) throws -> String {
        let headers = http.allHeaderFields.reduce(into: [String: String]()) { out, pair in
            if let k = pair.key as? String, let v = pair.value as? String { out[k] = v }
        }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: headers, for: server)
        guard let value = cookies.first(where: { $0.name == "resonance_session" })?.value else {
            throw APIError(status: http.statusCode, code: "no_session", message: "The server didn't start a session.")
        }
        token = value
        return value
    }

    func logout() async {
        if demo == nil { try? await call("POST", "/api/auth/logout") }
        token = nil
    }

    // MARK: Reading

    /// The last cached answer for Liked Songs, following the same cursor pages `likedTracks`
    /// requested, so the page can show everything saved before the network answers.
    func cachedLikedTracks() async -> [LikedTrack]? {
        if let demo { return demo.likedTracks }
        var out: [LikedTrack] = []
        var cursor: String?
        var found = false
        repeat {
            let path = "/api/likes/tracks?limit=500" + (cursor.map { "&cursor=\($0.queryEscaped)" } ?? "")
            guard let page: LikedTracks = await cachedAsync(path) else { return found ? out : nil }
            found = true
            out += page.items
            cursor = page.nextCursor
        } while cursor != nil
        return out
    }

    func home() async throws -> Home {
        if let demo { return demo.home }
        return try await sendOffMain("GET", "/api/home")
    }

    func search(_ q: String) async throws -> SearchResults {
        if let demo { return demo.search(q) }
        return try await sendOffMain("GET", "/api/search?q=\(q.queryEscaped)&limit=20")
    }

    func librarySearch(_ q: String) async throws -> LibrarySearch {
        if let demo { return demo.librarySearch(q) }
        return try await sendOffMain("GET", "/api/library/search?q=\(q.queryEscaped)&limit=12")
    }

    func library() async throws -> LibraryTree {
        if let demo { return demo.library }
        return try await sendOffMain("GET", "/api/library")
    }

    func likedAlbums() async throws -> [LikedAlbum] {
        if let demo { return demo.likedAlbums }
        return try await sendOffMain("GET", "/api/likes/albums", as: LikedAlbums.self).items
    }

    func likedArtists() async throws -> [LikedArtist] {
        if let demo { return demo.likedArtists }
        return try await sendOffMain("GET", "/api/likes/artists", as: LikedArtists.self).items
    }

    func likedIds() async throws -> LikedIds {
        if let demo { return demo.likedIds }
        return try await sendOffMain("GET", "/api/likes/ids")
    }

    func likedTracks() async throws -> [LikedTrack] {
        if let demo { return demo.likedTracks }
        var out: [LikedTrack] = []
        var cursor: String?
        repeat {
            let page: LikedTracks = try await sendOffMain("GET", "/api/likes/tracks?limit=500" + (cursor.map { "&cursor=\($0.queryEscaped)" } ?? ""))
            out += page.items
            cursor = page.nextCursor
        } while cursor != nil
        return out
    }

    func playlist(_ id: String) async throws -> Playlist {
        if let demo { return demo.playlist(id) }
        return try await sendOffMain("GET", "/api/playlists/\(id)")
    }

    func album(_ id: String) async throws -> Album {
        if let demo { return demo.album(id) }
        return try await sendOffMain("GET", "/api/albums/\(id)")
    }

    func artist(_ id: String) async throws -> Artist {
        if let demo { return demo.artist(id) }
        return try await sendOffMain("GET", "/api/artists/\(id)")
    }

    func mix(_ id: String) async throws -> MixDetails {
        if let demo { return demo.mixDetails(id) }
        return try await sendOffMain("GET", "/api/mixes/\(id)")
    }

    func charts() async throws -> SongCharts {
        if let demo { return demo.charts }
        return try await sendOffMain("GET", "/api/charts")
    }

    func ytPlaylist(_ id: String) async throws -> YtPlaylist {
        try await sendOffMain("GET", "/api/yt/playlists/\(id.queryEscaped)")
    }

    func lyrics(_ trackId: String) async throws -> Lyrics {
        if let demo { return demo.lyrics }
        return try await sendOffMain("GET", "/api/tracks/\(trackId)/lyrics")
    }

    /// A search result's catalog song, created on the server the first time.
    func resolve(videoId: String) async throws -> Track {
        if let demo { return demo.tracks.first! }
        struct Body: Encodable { let videoId: String }
        return try await sendOffMain("POST", "/api/tracks/resolve", body: Body(videoId: videoId))
    }

    /// The catalog id of a YouTube Music album or artist from search.
    func resolveAlbum(browseId: String) async throws -> String {
        if let demo { return demo.albums.first!.id }
        struct Body: Encodable { let browseId: String }
        return try await sendOffMain("POST", "/api/albums/resolve", body: Body(browseId: browseId), as: APIResolveAnswer.self).id
    }

    func resolveArtist(browseId: String) async throws -> String {
        if let demo { return demo.artists.first!.id }
        struct Body: Encodable { let browseId: String }
        return try await sendOffMain("POST", "/api/artists/resolve", body: Body(browseId: browseId), as: APIResolveAnswer.self).id
    }

    func radio(seedTrack: String, exclude: [String]) async throws -> [Track] {
        try await radio(type: "track", id: seedTrack, exclude: exclude)
    }

    /// Song, artist or album radio (`/api/radio`).
    func radio(type: String, id: String, exclude: [String] = []) async throws -> [Track] {
        if let demo { return Array(demo.tracks.shuffled().prefix(10)) }
        struct Seed: Encodable { let type: String; let id: String }
        struct Body: Encodable { let seed: Seed; let exclude: [String]; let limit: Int }
        return try await sendOffMain("POST", "/api/radio", body: Body(seed: Seed(type: type, id: id), exclude: exclude, limit: 30), as: APIRadioAnswer.self).tracks
    }

    // MARK: Playback

    func prepare(_ trackId: String) async throws -> PrepareResult {
        if demo != nil { return PrepareResult(status: "ready", streamUrl: "", format: "opus_mp4", sourceId: nil, loudnessLufs: -12, durationMs: nil) }
        struct Body: Encodable { let format: String }
        return try await sendOffMain("POST", "/api/tracks/\(trackId)/prepare", body: Body(format: "opus_mp4"))
    }

    func sendEvents(_ events: [PlaybackEvent]) async throws {
        if demo != nil { return }
        struct Body: Encodable { let events: [PlaybackEvent] }
        try await call("POST", "/api/events", body: Body(events: events))
    }

    // MARK: Files

    nonisolated struct Part: Sendable {
        var name: String
        var fileName: String?
        var mimeType: String?
        var data: Data
    }

    /// A multipart/form-data POST (uploads, Spotify exports).
    func multipart<T: Decodable>(_ path: String, _ parts: [Part], as: T.Type = T.self) async throws -> T {
        let boundary = "resonance-\(UUID().uuidString)"
        var body = Data()
        for p in parts {
            body.append(Data("--\(boundary)\r\n".utf8))
            var disposition = "Content-Disposition: form-data; name=\"\(p.name)\""
            if let f = p.fileName { disposition += "; filename=\"\(f.replacingOccurrences(of: "\"", with: "'"))\"" }
            body.append(Data("\(disposition)\r\n".utf8))
            if let m = p.mimeType { body.append(Data("Content-Type: \(m)\r\n".utf8)) }
            body.append(Data("\r\n".utf8))
            body.append(p.data)
            body.append(Data("\r\n".utf8))
        }
        body.append(Data("--\(boundary)--\r\n".utf8))
        var req = request("POST", path, body: body, contentType: "multipart/form-data; boundary=\(boundary)")
        req.timeoutInterval = 600
        let (data, _) = try await perform(req)
        return try decode(T.self, data, path)
    }

    // MARK: Queue and devices

    /// Songs by ID, in order (unknown ones skipped), 500 at a time.
    func tracks(_ ids: [String]) async throws -> [Track] {
        if let demo { return ids.compactMap { id in demo.tracks.first { $0.id == id } } }
        struct Body: Encodable { let ids: [String] }
        var out: [Track] = []
        for start in stride(from: 0, to: ids.count, by: 500) {
            let piece = Array(ids[start..<min(ids.count, start + 500)])
            out += try await sendOffMain("POST", "/api/tracks/batch", body: Body(ids: piece), as: APIBatchTracksAnswer.self).tracks.items
        }
        return out
    }

    func savedQueue() async throws -> SavedPlayerState {
        if demo != nil { return SavedPlayerState(state: nil, version: 0) }
        return try await sendOffMain("GET", "/api/player/state")
    }

    /// Saves the queue for this device (a transfer reads it to move the whole queue).
    func saveQueue(_ state: PlayerStateBody, expected: Int?) async throws -> Int {
        if demo != nil { return 0 }
        struct Body: Encodable { let state: PlayerStateBody; let expectedVersion: Int? }
        return try await sendOffMain("PUT", "/api/player/state", body: Body(state: state, expectedVersion: expected), as: APIVersionAnswer.self).version
    }

    func devices() async throws -> [Device] {
        if let demo { return demo.devices }
        return try await sendOffMain("GET", "/api/devices", as: APIDevicesAnswer.self).devices
    }

    func renameDevice(_ id: String, name: String) async throws -> Device {
        struct Body: Encodable { let name: String }
        return try await sendOffMain("PATCH", "/api/devices/\(id)", body: Body(name: name))
    }
}

extension String {
    var queryEscaped: String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        return addingPercentEncoding(withAllowedCharacters: allowed) ?? self
    }
}
