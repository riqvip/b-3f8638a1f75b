import SwiftUI

nonisolated enum Route: Hashable {
    case playlist(String)
    case history
    case stats
    /// One month of the stats: its first day, "2026-12-01".
    case statsMonth(String)
    case deleted
    case downloads
    case local
    case clips
    case manage(String)
    case album(String)
    /// One release of an album, when it isn't its default one.
    case release(album: String, String)
    /// An album at one of its songs, which lights up (reminders).
    case song(album: String, release: String?, track: String)
    case notifications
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

extension AlbumRef {
    /// The album's page, on the release that has the song.
    var route: Route? {
        id.map { id in releaseId.map { .release(album: id, $0) } ?? .album(id) }
    }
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
    /// The one the app shows and Shortcuts actions use, also when iOS starts the app without a screen.
    static let shared = AppModel()

    var api: API?
    let player = Player()
    let devices = Devices()
    let downloads = Downloads()
    let edits = EditLog()
    let queue = QueueStore()
    let connectivity = Connectivity.shared
    /// The song and list playing, for lists and pages.
    let shown = NowShown()
    /// The lock screen while this iPhone controls another device (not in the demo).
    @ObservationIgnored private var remoteNowPlaying: RemoteNowPlaying?
    /// Keeps the Home Screen widgets and Control Center buttons current (not in the demo).
    @ObservationIgnored private(set) var widgets: WidgetFeed?
    /// Keeps the library findable in the iPhone's search (not in the demo).
    @ObservationIgnored private(set) var spotlight: SpotlightFeed?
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
    let preferences = PreferencesSync()
    let dialogs = Dialogs()
    let reminders: Reminders
    let newReleases = NewReleases()
    let notices = Notices()
    var toast: String?
    /// A toast with a button ("Playing on Mac" · Continue here).
    var offer: Offer?
    /// An album's cover shown as wide as the screen.
    var cover: CoverImage?
    /// The Liquid Glass tab bar has shrunk to one button beside the mini player.
    @ObservationIgnored var tabBarSmall = false
    var showDevices = false
    var showSyncNotes = false
    var likedTracks: Set<String> = []
    var likedAlbums: Set<String> = []
    var likedArtists: Set<String> = []
    /// Bumped after an edit so library screens reload.
    var libraryVersion = 0
    /// Bumped when only likes of songs changed: hearts follow `likedTracks` by themselves, so only
    /// Liked Songs has something to load.
    var likesVersion = 0
    /// The server ended this phone's sign-in. Everything on the phone stays; it asks to sign in.
    private(set) var signInEnded = false
    @ObservationIgnored private var signInLater = Date.distantPast

    let isDemo: Bool
    let demoScreen: String?

    struct Offer: Identifiable, Equatable {
        let id = UUID()
        var title: String
        var label: String
        /// "Playing on Mac": gone once this iPhone plays.
        var handoff = false
        var run: () -> Void
        static func == (a: Offer, b: Offer) -> Bool { a.id == b.id }
    }

    init() {
        AppDelegate.downloads = downloads
        // Before anything asks which device is playing: also without a sign-in there is a player.
        devices.player = player
        let args = ProcessInfo.processInfo.arguments
        isDemo = args.contains("--demo")
        reminders = isDemo ? Reminders(file: nil) : Reminders()
        demoScreen = args.firstIndex(of: "--demo-screen").flatMap { args[safe: $0 + 1] }
        reminders.model = self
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
        if !isDemo {
            remoteNowPlaying = RemoteNowPlaying(devices: devices, player: player)
            spotlight = SpotlightFeed()
            if let share = WidgetShare.group { widgets = WidgetFeed(model: self, share: share) }
        }
        shown.follow(self)
    }

    var signedIn: Bool { api != nil }

    func connect(_ api: API) {
        self.api = api
        api.onSignedOut = { [weak self, weak api] in
            guard let self, let api, api === self.api else { return }
            self.signedOutByServer()
        }
        player.api = api
        player.outbox.api = api
        player.downloads = downloads
        downloads.api = api
        edits.api = api
        queue.api = api
        devices.api = api
        ImageLoader.shared.api = api
        devices.say = { [weak self] in self?.say($0) }
        player.say = { [weak self] in self?.say($0) }
        if api.demo == nil { player.startedByHand = { [weak self] in self?.tellSiri($0, title: $1) } }
        player.announce = { [weak self] in self?.devices.announce($0) }
        devices.offer = { [weak self] title, label, run in self?.offer = Offer(title: title, label: label, handoff: true, run: run) }
        devices.onLikes = { [weak self] ids, liked in self?.noteLikes(ids, liked) }
        devices.onViews = { [weak self] views in self?.listViews.apply(views) }
        devices.onDownloadsChanged = { [weak self] in Task { await self?.downloads.sync() } }
        devices.onPreferences = { [weak self] values in self?.preferences.applyWs(values) }
        preferences.notices = notices
        devices.onNotices = { [weak self] in Task { if let self, let api = self.api { await self.notices.load(api) } } }
        devices.onNewReleases = { [weak self] in Task { await self?.loadNewReleases() } }
        preferences.reminders = reminders
        preferences.api = api
        preferences.player = player
        preferences.library = library
        preferences.listViews = listViews
        preferences.say = { [weak self] in self?.say($0) }
        player.onAutoplayChange = { [weak self] in self?.preferences.setAutoplay($0) }
        player.onNormalizeChange = { [weak self] in self?.preferences.setNormalize($0) }
        player.onCrossfadeChange = { [weak self] in self?.preferences.setCrossfadeMs($0) }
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
            connectivity.onWifi { [weak self] in Task { await self?.downloads.sync() } }
        }
        Task { await player.outbox.flush() }
        restored = Task { await queue.restore(player) }
        Task { await library.refresh(api) }
        Task { await listViews.load(api) }
        Task { await newReleases.load(api) }
        Task { await notices.load(api) }
        guard api.demo == nil else { return }
        Task { await preferences.load() }
        Task { await warm(api) }
        devices.start()
        Task { await downloads.sync() }
        Task { await edits.replay() }
    }

    @ObservationIgnored private var wired = false
    /// Done once the last queue is back after a start.
    @ObservationIgnored private(set) var restored: Task<Void, Never>?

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
        Task { await preferences.load() }
        Task { await edits.replay() }
        Task { await downloads.sync() }
        Task { await player.outbox.flush() }
        Task { await refreshLikes() }
        Task { await library.refresh(api) }
        Task { await listViews.load(api) }
        Task { await newReleases.load(api) }
        Task { await notices.load(api) }
    }

    private func loadNewReleases() async {
        if let api { await newReleases.load(api) }
    }

    /// The app came to the foreground. A paused app's websocket dies while suspended, so
    /// reconnecting with a fresh socket brings this phone back as an active device cleanly.
    func becameActive() {
        reminders.cameForward()
        guard let api, api.demo == nil else { return }
        let away = backgroundedAt.map { Date().timeIntervalSince($0) } ?? 0
        backgroundedAt = nil
        devices.wake(reconnect: wasBackgrounded)
        wasBackgrounded = false
        // Changes made elsewhere are announced on the connection, which the app didn't have.
        if away > 60 {
            Task {
                await refreshLikes()
                await library.refresh(api)
                await listViews.load(api)
                await newReleases.load(api)
                await notices.load(api)
                libraryVersion += 1
            }
        }
        downloads.cameForward()
        widgets?.cameForward()
        Task { await preferences.load() }
        Task { await downloads.sync() }
        Task { await edits.replay() }
    }

    func wentToBackground() {
        wasBackgrounded = true
        backgroundedAt = Date()
        queue.tick(player, force: true)
        let hold = BackgroundHold("download index")
        Task {
            await downloads.saveNow()
            hold.end()
        }
        downloads.scheduleBackgroundRefresh()
    }

    @ObservationIgnored private var wasBackgrounded = false
    @ObservationIgnored private var backgroundedAt: Date?

    var offline: Bool { !connectivity.online }

    func didSignIn(server: URL, token: String) {
        UserDefaults.standard.set(server.absoluteString, forKey: "server")
        Keychain.save(token, account: server.absoluteString)
        let again = api != nil
        signInEnded = false
        signInLater = .distantPast
        connect(API(server: server, token: token))
        // The connection for the devices still has the old sign-in.
        if again { devices.wake(reconnect: true) }
        Task { await refreshLikes() }
    }

    /// The password was changed or this phone was removed on another device. Downloads, the queue
    /// and everything waiting to sync stay where they are; only the sign-in is asked for.
    private func signedOutByServer() {
        guard !isDemo, !signInEnded, Date() > signInLater else { return }
        sheet = nil
        showNowPlaying = false
        showDevices = false
        showProfile = false
        showCreate = false
        signInEnded = true
    }

    /// Listens on with what is on the phone; asked again in a while.
    func signInAgainLater() {
        signInLater = Date().addingTimeInterval(3600)
        signInEnded = false
    }

    /// Signing out deletes every download, so it asks first.
    func askToSignOut() async {
        let songs = downloads.stored.count
        let waiting = edits.pending.count
        var message = "You can sign in again at any time."
        if songs > 0 {
            message = "\(Format.songs(songs)) downloaded to this iPhone will be deleted. They would have to be downloaded again."
        }
        if waiting > 0 { message += " \(waiting == 1 ? "1 change hasn’t" : "\(waiting) changes haven’t") synced yet." }
        guard await dialogs.confirm(title: "Sign out?", message: message, confirmLabel: "Sign out", danger: true) else { return }
        await signOut()
    }

    func signOut() async {
        player.yieldToAnotherDevice()
        devices.goodbye()
        devices.stop()
        preferences.resetOnSignOut()
        downloads.wipe()
        queue.clear()
        ResponseCache.shared.clear()
        if let api {
            await api.logout()
            Keychain.delete(account: api.server.absoluteString)
        }
        api = nil
        widgets?.clear()
        spotlight?.clear()
        reminders.wipe()
        newReleases.clear()
        notices.clear()
        signInEnded = false
        homePath = NavigationPath(); searchPath = NavigationPath(); libraryPath = NavigationPath()
    }

    func refreshLikes() async {
        guard let api, let ids = try? await api.likedIds() else { return }
        // The same again changes nothing, and nothing has to be drawn again.
        let (tracks, albums, artists) = (Set(ids.tracks), Set(ids.albums), Set(ids.artists))
        if tracks != likedTracks { likedTracks = tracks }
        if albums != likedAlbums { likedAlbums = albums }
        if artists != likedArtists { likedArtists = artists }
    }

    // MARK: Navigation

    func open(_ route: Route) {
        Haptics.tap()
        if tab == .search && searchPath.isEmpty {
            switch route {
            case .album(let id), .release(let id, _), .song(let id, _, _): rememberSearch("album", id)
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
        // A long sentence ("Skipped …" and why) needs longer to read.
        let seconds = min(6, max(2.2, Double(message.count) / 18))
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            if toast == message { toast = nil }
        }
    }

    // MARK: Likes

    func isLiked(_ track: Track) -> Bool { likedTracks.contains(track.id) }

    func toggleLike(_ track: Track) {
        let liked = !likedTracks.contains(track.id)
        if liked { likedTracks.insert(track.id); Haptics.success() } else { likedTracks.remove(track.id); Haptics.tap() }
        let edit = Edits.like("track", track.id, liked, label: "\(liked ? "Liked" : "Unliked") “\(track.title)”")
        perform(edit, done: liked ? "Added to Liked Songs" : "Removed from Liked Songs", likes: true) { [weak self] in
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
    /// `likes`: only songs' hearts changed, so pages have nothing to load.
    func perform(_ edit: Edit, done: String?, likes: Bool = false, undo: (() -> Void)? = nil, then: ((ActedEnvelope?) -> Void)? = nil) {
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
            if likes { likesVersion += 1 } else { libraryVersion += 1 }
        }
    }

    /// Likes changed on another device.
    func noteLikes(_ ids: [String], _ liked: Bool) {
        if liked { likedTracks.formUnion(ids) } else { likedTracks.subtract(ids) }
        likesVersion += 1
    }

    // MARK: Playing search results

    func play(song: SearchSong) {
        guard let api else { return }
        let started = player.starts
        pickedSearch += 1
        let picked = pickedSearch
        Task {
            do {
                let track = try await api.resolve(videoId: song.videoId)
                rememberSearch("track", track.id)
                // Something else was started or picked while this one was looked up.
                guard player.starts == started, pickedSearch == picked else { return }
                player.play([track], at: 0, context: PlayContext(type: "search"), title: nil)
            } catch {
                say("Couldn't play: \(error.localizedDescription)")
            }
        }
    }

    /// Continue from here on a search result: the song on its own, then autoplay, as a tap plays it.
    func continueAlone(_ track: Track, query: String) {
        player.continueFrom([track], at: 0, context: PlayContext(type: "search", id: query), title: nil)
    }

    /// Swiped right in a list.
    func queueSwiped(_ track: Track) {
        player.addToQueue([track])
        say("Added to queue")
    }

    /// Swiped right on a search result that isn't in the catalog yet.
    func queueSwiped(_ song: SearchSong) {
        attempt("find the song") {
            guard let api = self.api else { return }
            self.queueSwiped(try await api.resolve(videoId: song.videoId))
        }
    }

    /// Counts what was picked in search, so a slow answer doesn't come after a later pick.
    @ObservationIgnored private var pickedSearch = 0

    /// Opens what was picked in search once it is in the library, if this is still the place it was
    /// picked in.
    private func openPicked(_ what: String, _ find: @escaping () async throws -> Route) {
        pickedSearch += 1
        let picked = pickedSearch
        let (tab, depth) = (tab, searchPath.count)
        Task {
            do {
                let route = try await find()
                guard pickedSearch == picked, self.tab == tab, searchPath.count == depth else { return }
                open(route)
            } catch {
                if pickedSearch == picked { say("Couldn't open the \(what)") }
            }
        }
    }

    func open(searchAlbum: SearchAlbum) {
        guard let api else { return }
        openPicked("album") { .album(try await api.resolveAlbum(browseId: searchAlbum.browseId)) }
    }

    func open(searchArtist: SearchArtist) {
        if let id = searchArtist.id { return open(.artist(id)) }
        guard let api else { return }
        openPicked("artist") { .artist(try await api.resolveArtist(browseId: searchArtist.browseId)) }
    }
}
