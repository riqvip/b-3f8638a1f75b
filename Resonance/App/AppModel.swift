import SwiftUI

enum Route: Hashable {
    case playlist(String)
    case history
    case stats
    case deleted
    case downloads
    case local
    case clips
    case manage(String)
    case album(String)
    case artist(String)
    case discography(String)
    case ytPlaylist(String)
    case mix(String)
    case liked
    case chart(String)
    case charts
    case madeForYou
    case folder(String)
    case settings
    case settingsPage(String)
}

enum AppTab: Hashable { case home, search, library }

/// What a song menu was opened on, for its actions.
struct SongMenuTarget: Identifiable {
    let track: Track
    var playlistId: String?
    var playlistItemId: String?
    /// The list this row is in plays from this song after the current one.
    var continueFrom: (() -> Void)?
    var id: String { track.id + (playlistItemId ?? "") }
}

@Observable
final class AppModel {
    var api: API?
    let player = Player()
    let devices = Devices()
    let downloads = Downloads()
    let edits = EditLog()
    let queue = QueueStore()
    let connectivity = Connectivity.shared
    var tab: AppTab = .home
    var homePath = NavigationPath()
    var searchPath = NavigationPath()
    var libraryPath = NavigationPath()
    /// Bumped when the current tab is tapped at its root, so the root scrolls to the top.
    var homeScrollTop = 0
    var searchScrollTop = 0
    var libraryScrollTop = 0
    var showNowPlaying = false
    var showCreate = false
    var showProfile = false
    /// The sheet a menu opened (Add to playlist, Edit playlist, About, …).
    var sheet: AppSheet?
    /// Set by "Search for it": the Search tab takes it as its query.
    var searchQuery: String?
    let library = LibraryStore()
    let listViews = ListViews()
    let dialogs = Dialogs()
    var toast: String?
    /// A toast with a button ("Playing on Mac" · Continue here).
    var offer: Offer?
    var showDevices = false
    var showSyncNotes = false
    var likedTracks: Set<String> = []
    var likedAlbums: Set<String> = []
    var likedArtists: Set<String> = []
    /// Bumped after an edit so library screens reload.
    var libraryVersion = 0

    let isDemo: Bool
    let demoScreen: String?

    struct Offer: Identifiable, Equatable {
        let id = UUID()
        var title: String
        var label: String
        var run: () -> Void
        static func == (a: Offer, b: Offer) -> Bool { a.id == b.id }
    }

    init() {
        AppDelegate.downloads = downloads
        let args = ProcessInfo.processInfo.arguments
        isDemo = args.contains("--demo")
        demoScreen = args.firstIndex(of: "--demo-screen").flatMap { args[safe: $0 + 1] }
        if isDemo && demoScreen == "signin" {
            // The sign-in screen itself: stay signed out.
        } else if isDemo {
            let demo = DemoData()
            connect(API(server: URL(string: "https://demo.invalid")!, token: "demo", demo: demo))
            likedTracks = Set(demo.likedIds.tracks)
            likedAlbums = Set(demo.likedIds.albums)
            likedArtists = Set(demo.likedIds.artists)
        } else if let server = UserDefaults.standard.string(forKey: "server").flatMap(URL.init(string:)),
                  let token = Keychain.load(account: server.absoluteString) {
            connect(API(server: server, token: token))
        }
    }

    var signedIn: Bool { api != nil }

    func connect(_ api: API) {
        self.api = api
        player.api = api
        player.outbox.api = api
        player.downloads = downloads
        downloads.api = api
        edits.api = api
        queue.api = api
        devices.api = api
        devices.player = player
        ImageLoader.shared.api = api
        devices.say = { [weak self] in self?.say($0) }
        devices.offer = { [weak self] title, label, run in self?.offer = Offer(title: title, label: label, run: run) }
        devices.onLikes = { [weak self] ids, liked in self?.noteLikes(ids, liked) }
        devices.onDownloadsChanged = { [weak self] in Task { await self?.downloads.sync() } }
        edits.myDevice = { [weak self] in self?.devices.me }
        edits.deviceName = { [weak self] id in id.map { self?.devices.name($0) ?? "another device" } ?? "another device" }
        edits.changed = { [weak self] in
            guard let self else { return }
            self.libraryVersion += 1
            Task { await self.refreshLikes() }
            if !self.edits.notes.isEmpty { self.showSyncNotes = true }
        }
        connectivity.check = { [weak api] in _ = try? await api?.status() }
        if !wired {
            wired = true
            connectivity.onReconnect { [weak self] in self?.reconnected() }
        }
        Task { await player.outbox.flush() }
        Task { await queue.restore(player) }
        Task { await library.refresh(api) }
        Task { await listViews.load(api) }
        guard api.demo == nil else { return }
        Task { await warm(api) }
        devices.start()
        Task { await downloads.sync() }
        Task { await edits.replay() }
    }

    @ObservationIgnored private var wired = false

    /// Saves the screens the app opens to, so they open offline even if they weren't visited.
    private func warm(_ api: API) async {
        async let a = try? api.library()
        async let b = try? api.likedAlbums()
        async let c = try? api.likedArtists()
        async let d = try? api.home()
        _ = await (a, b, c, d)
    }

    /// The server is reachable again: send what waited, catch up on downloads, rejoin devices.
    private func reconnected() {
        guard let api, api.demo == nil else { return }
        devices.wake()
        Task { await edits.replay() }
        Task { await downloads.sync() }
        Task { await player.outbox.flush() }
        Task { await refreshLikes() }
        Task { await library.refresh(api) }
    }

    /// The app came to the foreground. A paused app's websocket dies while suspended, so
    /// reconnecting with a fresh socket brings this phone back as an active device cleanly.
    func becameActive() {
        guard let api, api.demo == nil else { return }
        devices.wake(reconnect: wasBackgrounded)
        wasBackgrounded = false
        Task { await downloads.sync() }
        Task { await edits.replay() }
    }

    func wentToBackground() {
        wasBackgrounded = true
        queue.tick(player, force: true)
        downloads.scheduleBackgroundRefresh()
    }

    @ObservationIgnored private var wasBackgrounded = false

    var offline: Bool { !connectivity.online }

    func didSignIn(server: URL, token: String) {
        UserDefaults.standard.set(server.absoluteString, forKey: "server")
        Keychain.save(token, account: server.absoluteString)
        connect(API(server: server, token: token))
        Task { await refreshLikes() }
    }

    func signOut() async {
        player.yieldToAnotherDevice()
        devices.goodbye()
        devices.stop()
        downloads.wipe()
        queue.clear()
        ResponseCache.shared.clear()
        if let api {
            await api.logout()
            Keychain.delete(account: api.server.absoluteString)
        }
        api = nil
        homePath = NavigationPath(); searchPath = NavigationPath(); libraryPath = NavigationPath()
    }

    func refreshLikes() async {
        guard let api, let ids = try? await api.likedIds() else { return }
        likedTracks = Set(ids.tracks)
        likedAlbums = Set(ids.albums)
        likedArtists = Set(ids.artists)
    }

    // MARK: Navigation

    func open(_ route: Route) {
        Haptics.tap()
        if tab == .search && searchPath.isEmpty {
            switch route {
            case .album(let id): rememberSearch("album", id)
            case .artist(let id): rememberSearch("artist", id)
            case .playlist(let id): rememberSearch("playlist", id)
            default: break
            }
        }
        switch tab {
        case .home: homePath.append(route)
        case .search: searchPath.append(route)
        case .library: libraryPath.append(route)
        }
    }

    /// Tapping the current tab: pop to its root, or scroll the root to the top if already there.
    func reselect(_ tab: AppTab) {
        switch tab {
        case .home:
            if homePath.isEmpty { homeScrollTop += 1 } else { homePath = NavigationPath() }
        case .search:
            if searchPath.isEmpty { searchScrollTop += 1 } else { searchPath = NavigationPath() }
        case .library:
            if libraryPath.isEmpty { libraryScrollTop += 1 } else { libraryPath = NavigationPath() }
        }
    }

    /// Leaves the page on top of the current tab (after deleting what it showed).
    func goBack() {
        switch tab {
        case .home: if !homePath.isEmpty { homePath.removeLast() }
        case .search: if !searchPath.isEmpty { searchPath.removeLast() }
        case .library: if !libraryPath.isEmpty { libraryPath.removeLast() }
        }
    }

    /// Opens a page from Now playing or a menu: closes the sheet first.
    func openFromSheet(_ route: Route) {
        guard showNowPlaying || sheet != nil else { return open(route) }
        showNowPlaying = false
        sheet = nil
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            open(route)
        }
    }

    /// Opens the share sheet with the song's song.link page (it lists every service).
    func share(_ track: Track) {
        guard let api else { return }
        struct Link: Decodable { let service: String; let url: String }
        struct Links: Decodable { let links: [Link] }
        Task {
            let links = api.demo != nil ? [Link(service: "songlink", url: "https://song.link/y/demo")]
                : ((try? await api.send("GET", "/api/share/track/\(track.id)", as: Links.self))?.links ?? [])
            guard let link = links.first(where: { $0.service == "songlink" }) ?? links.first, let url = URL(string: link.url) else {
                return say("Nothing to share for this song")
            }
            try? await Task.sleep(for: .milliseconds(400))
            ShareSheet.present([url, "\(track.title) by \(track.artistLine)"])
        }
    }

    /// What was opened from search, for Recent searches on every device.
    func rememberSearch(_ kind: String, _ id: String) {
        guard let api, api.demo == nil else { return }
        struct Body: Encodable { let kind: String; let id: String }
        Task { try? await api.call("POST", "/api/search/recent", body: Body(kind: kind, id: id)) }
    }

    func say(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            if toast == message { toast = nil }
        }
    }

    // MARK: Likes

    func isLiked(_ track: Track) -> Bool { likedTracks.contains(track.id) }

    func toggleLike(_ track: Track) {
        let liked = !likedTracks.contains(track.id)
        if liked { likedTracks.insert(track.id); Haptics.success() } else { likedTracks.remove(track.id); Haptics.tap() }
        let edit = Edits.like("track", track.id, liked, label: "\(liked ? "Liked" : "Unliked") “\(track.title)”")
        perform(edit, done: liked ? "Added to Liked Songs" : "Removed from Liked Songs") { [weak self] in
            if liked { self?.likedTracks.remove(track.id) } else { self?.likedTracks.insert(track.id) }
        }
    }

    func toggleLike(album id: String, title: String = "the album") {
        let liked = !likedAlbums.contains(id)
        if liked { likedAlbums.insert(id) } else { likedAlbums.remove(id) }
        Haptics.success()
        perform(Edits.like("album", id, liked, label: "\(liked ? "Saved" : "Removed") “\(title)”"),
                done: liked ? "Added to Your Library" : "Removed from Your Library") { [weak self] in
            if liked { self?.likedAlbums.remove(id) } else { self?.likedAlbums.insert(id) }
        }
    }

    func toggleLike(artist id: String, name: String = "the artist") {
        let liked = !likedArtists.contains(id)
        if liked { likedArtists.insert(id) } else { likedArtists.remove(id) }
        Haptics.success()
        perform(Edits.like("artist", id, liked, label: "\(liked ? "Followed" : "Unfollowed") \(name)"),
                done: liked ? "Following" : "Unfollowed") { [weak self] in
            if liked { self?.likedArtists.remove(id) } else { self?.likedArtists.insert(id) }
        }
    }

    /// Runs a library edit: at once when online, kept for later when offline. `undo` puts the
    /// screen back if the server refused it.
    func perform(_ edit: Edit, done: String?, undo: (() -> Void)? = nil, then: ((ActedEnvelope?) -> Void)? = nil) {
        Task {
            do {
                let outcome = try await edits.run(edit)
                if outcome.queued { say("Saved on this iPhone. It syncs when you're back online.") }
                else if let done { say(done) }
                then?(outcome.envelope)
            } catch {
                undo?()
                say("Couldn't save: \(error.localizedDescription)")
            }
            libraryVersion += 1
        }
    }

    /// Likes changed on another device.
    func noteLikes(_ ids: [String], _ liked: Bool) {
        if liked { likedTracks.formUnion(ids) } else { likedTracks.subtract(ids) }
        libraryVersion += 1
    }

    // MARK: Playing search results

    func play(song: SearchSong) {
        guard let api else { return }
        Task {
            do {
                let track = try await api.resolve(videoId: song.videoId)
                rememberSearch("track", track.id)
                player.play([track], at: 0, context: PlayContext(type: "search"), title: nil)
            } catch {
                say("Couldn't play: \(error.localizedDescription)")
            }
        }
    }

    func open(searchAlbum: SearchAlbum) {
        guard let api else { return }
        Task {
            if let id = try? await api.resolveAlbum(browseId: searchAlbum.browseId) { open(.album(id)) }
            else { say("Couldn't open the album") }
        }
    }

    func open(searchArtist: SearchArtist) {
        if let id = searchArtist.id { return open(.artist(id)) }
        guard let api else { return }
        Task {
            if let id = try? await api.resolveArtist(browseId: searchArtist.browseId) { open(.artist(id)) }
            else { say("Couldn't open the artist") }
        }
    }
}
