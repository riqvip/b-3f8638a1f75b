import OSLog
import SwiftUI
import UIKit

private nonisolated let homeLog = Logger(subsystem: "com.riqvip.resonance", category: "home")

/// Spotify's Home measurements (kept here so the shared design files stay untouched).
nonisolated enum HomeStyle {
    static let background = Theme.surface
    /// Spotify's shortcut tile fill: #252525 on #121212.
    static let tile = dynamic("#252525", "#e8e8e8")
    static let headerSpacing: CGFloat = 16
    static let sectionSpacing: CGFloat = 28
    static let cardWidth: CGFloat = 150
    static let cardGap: CGFloat = 20
    static let cardRadius: CGFloat = 4
    static let tileHeight: CGFloat = 48
    static let tileGap: CGFloat = 8
    static let tileRadius: CGFloat = 4
    static let topBarHeight: CGFloat = 50
    static let headline = Font.system(size: 20, weight: .bold)
    static let cardTitle = Font.system(size: 14, weight: .bold)
    static let cardSubtitle = Font.system(size: 13, weight: .regular)
    static let tileTitle = Font.system(size: 13, weight: .bold)
    static let showAll = Font.system(size: 13, weight: .semibold)

    private static func dynamic(_ dark: String, _ light: String) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .light ? UIColor(Color(hex: light)) : UIColor(Color(hex: dark)) })
    }
}

/// Home, as the web's: the grid of things you played lately (built from Your Library), Made for
/// you, Charts, Recently played songs, then the server's shelves, then Your playlists / artists /
/// Saved albums when the server didn't send those. Laid out like Spotify's Home.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var greeting: GreetingMessage?
    @State private var sections: [HomeSection]?
    @State private var recent: [Track] = []
    @State private var charts: SongCharts?
    @State private var scrollPosition = ScrollPosition(idType: String.self)
    /// Follows the text size, up to what one line of the bar holds.
    @ScaledMetric(relativeTo: .title3) private var scaledGreetingSize: CGFloat = 20
    private var greetingSize: CGFloat { min(scaledGreetingSize, 30) }

    var body: some View {
        // The bar sits above the scroll view rather than floating over it, so nothing ever
        // scrolls behind the profile picture.
        VStack(spacing: 0) {
            topBar
            ScrollView {
                LazyVStack(alignment: .leading, spacing: HomeStyle.sectionSpacing) {
                    let tiles = shortcuts
                    if tiles.isEmpty && recent.isEmpty && model.library.tree == nil {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: HomeStyle.tileGap), GridItem(.flexible(), spacing: HomeStyle.tileGap)], spacing: HomeStyle.tileGap) {
                            ForEach(0..<8, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: HomeStyle.tileRadius, style: .continuous)
                                    .fill(HomeStyle.tile)
                                    .frame(height: HomeStyle.tileHeight)
                            }
                        }
                        .padding(.horizontal, Theme.pagePadding)
                    } else if tiles.isEmpty && recent.isEmpty {
                        emptyState
                    } else {
                        ShortcutGrid(tiles: tiles)
                    }
                    ForEach(shelves.filter { $0.id == "mixes" }) { s in shelf(s) }
                    chartsShelf
                    if !recent.isEmpty { recentlyPlayed }
                    ForEach(shelves.filter { $0.id != "mixes" }) { s in shelf(s) }
                    // Only once Home has answered: before that every shelf would look missing.
                    if sections != nil { fallbacks }
                }
                .padding(.top, 4)
                .padding(.bottom, 32)
            }
            .background(HomeStyle.background)
            .scrollPosition($scrollPosition)
            // No system blur band under the bar: the bar is solid, as in Spotify.
            .scrollEdgeEffectHidden(true, for: .top)
        }
        .background(HomeStyle.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task(id: model.libraryVersion) { await load() }
        // Again when the app comes back, and when the next part of the day starts while open.
        .task(id: phase == .active) { if phase == .active { await followGreeting() } }
        .refreshable { await load() }
        .onChange(of: model.homeScrollTop) { _, _ in
            withAnimation(.easeInOut(duration: 0.25)) { scrollPosition.scrollTo(edge: .top) }
        }
        .accessibilityIdentifier("home")
    }

    /// The server's line, or the saved one while it asks, and again at each new part of the day.
    private func followGreeting() async {
        guard let api = model.api else { return }
        if greeting == nil { greeting = api.cached("/api/greeting") }
        while !Task.isCancelled {
            do {
                let next: GreetingMessage = try await api.send("GET", "/api/greeting")
                withAnimation(.easeInOut(duration: 0.2)) { greeting = next }
            } catch {
                // Offline or an older server: the plain greeting stands in.
                homeLog.info("no greeting: \(error.localizedDescription, privacy: .public)")
            }
            try? await Task.sleep(for: .seconds(GreetingText.wait(greeting, now: Date())))
        }
    }

    /// Spotify's pinned top bar: the round profile picture and the greeting on the page colour.
    private var topBar: some View {
        HStack(spacing: 0) {
            Button { model.showProfile = true } label: {
                Image(systemName: "person.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                    .frame(width: 32, height: 32).background(Circle().fill(Theme.surface2))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Profile and settings")
            .accessibilityIdentifier("profileButton")
            // One line of one height, whatever arrives: nothing below moves.
            TimelineView(.everyMinute) { time in
                Text(GreetingText.shown(greeting, now: time.date))
                    .font(.system(size: greetingSize, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.opacity)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("greeting")
            }
            .padding(.leading, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .frame(height: HomeStyle.topBarHeight)
        .background(HomeStyle.background.ignoresSafeArea(edges: .top))
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "magnifyingglass").font(.system(size: 40)).foregroundStyle(Theme.text2)
            Text("Find something to play").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text)
            Text("Search for any song. The first play takes about 10 seconds while your server gets it from YouTube. After that it starts instantly.")
                .font(.system(size: 14)).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
            Button {
                Haptics.tap()
                model.tab = .search
            } label: {
                Text("Search").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.accentInk)
                    .padding(.horizontal, 28).frame(height: 48)
                    .background(Capsule().fill(Theme.accent))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity).padding(Theme.pagePadding).padding(.top, 48)
    }

    private func load() async {
        guard let api = model.api else { return }
        async let h = try? api.home()
        async let r = try? api.send("GET", "/api/recent?limit=30", as: RecentTracks.self)
        async let c = try? api.charts()
        if let home = await h { sections = home.sections } else if sections == nil { sections = [] }
        if let rt = await r { recent = rt.tracks.filter { !$0.isUnavailable } }
        else if let demo = api.demo { recent = Array(demo.tracks.prefix(6)) }
        if let ch = await c { charts = ch }
    }

    /// Server shelves shown as card rows (the top grid and recent songs are built here).
    private var shelves: [HomeSection] { (sections ?? []).filter { $0.id != "shortcuts" && $0.id != "recent" && !$0.items.items.isEmpty } }
    private func has(_ id: String) -> Bool { shelves.contains { $0.id == id } }

    /// Spotify's top grid: what you played most recently (Liked Songs, playlists, albums, artists).
    private var shortcuts: [ShortcutTile] {
        let lib = model.library
        func time(_ s: String?) -> Double { s.flatMap { Format.iso.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }?.timeIntervalSince1970 ?? 0 }
        var all: [(ShortcutTile, Double)] = []
        if !model.likedTracks.isEmpty {
            all.append((ShortcutTile(key: "liked", title: "Liked Songs", artwork: nil, liked: true, target: .liked, route: .liked,
                                     context: PlayContext(type: "liked")), max(time(lib.tree?.liked?.lastPlayedAt), 1)))
        }
        for p in lib.playlists where (p.trackCount ?? 0) > 0 {
            all.append((ShortcutTile(key: "p:\(p.id)", title: p.name, artwork: p.artwork, target: .playlist(p), route: .playlist(p.id),
                                     context: PlayContext(type: "playlist", id: p.id)),
                        time(p.lastPlayedAt) > 0 ? time(p.lastPlayedAt) : time(p.updatedAt) / 10))
        }
        for a in lib.albums {
            all.append((ShortcutTile(key: "l:\(a.album.id)", title: a.album.title, artwork: a.album.artworkUrl, target: .album(a.album),
                                     route: .album(a.album.id), context: PlayContext(type: "album", id: a.album.id)), time(a.lastPlayedAt)))
        }
        for a in lib.artists {
            all.append((ShortcutTile(key: "a:\(a.artist.id)", title: a.artist.name, artwork: a.artist.artworkUrl, round: true,
                                     target: .artist(id: a.artist.id, name: a.artist.name, artwork: a.artist.artworkUrl), route: .artist(a.artist.id),
                                     context: PlayContext(type: "artist", id: a.artist.id)), time(a.lastPlayedAt)))
        }
        if all.isEmpty, let demo = model.api?.demo {
            return demo.playlists.prefix(8).map { ShortcutTile(key: $0.id, title: $0.name, artwork: $0.artwork, target: .playlist($0), route: .playlist($0.id), context: PlayContext(type: "playlist", id: $0.id)) }
        }
        return all.sorted { $0.1 > $1.1 }.prefix(8).map(\.0)
    }

    private func shelf(_ s: HomeSection) -> some View {
        HomeShelf(title: s.title, subtitle: s.subtitle) {
            ForEach(s.items.items) { item in HomeCard(item: item) }
        }
    }

    @ViewBuilder private var chartsShelf: some View {
        if let charts, !charts.charts.isEmpty {
            VStack(alignment: .leading, spacing: HomeStyle.headerSpacing) {
                HomeSectionHeader(title: "Charts", showAll: { model.open(.charts) })
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: HomeStyle.cardGap) {
                        ForEach(charts.charts.prefix(8)) { chart in
                            let songs = chart.tracks.filter { !$0.isUnavailable }
                            HomeArtworkCard(title: chart.title, subtitle: charts.countryName, artwork: chart.tracks.first?.artworkUrl) {
                                model.open(.chart(chart.id))
                            }
                            .holdMenu(.chart(songs), title: chart.title, songs: songs)
                        }
                    }
                    .padding(.horizontal, Theme.pagePadding)
                }
            }
        }
    }

    private var recentlyPlayed: some View {
        let six = Array(recent.prefix(6))
        return VStack(alignment: .leading, spacing: 8) {
            HomeSectionHeader(title: "Recently played", showAll: { model.open(.history) })
            ForEach(Array(six.enumerated()), id: \.offset) { i, t in
                TrackRow(track: t, trailing: AnyView(
                    Text(Format.time(t.duration)).font(.system(size: 13)).monospacedDigit().foregroundStyle(Theme.text2)
                )) {
                    model.player.play(six, at: i, context: PlayContext(type: "home"), title: nil)
                }
            }
        }
    }

    @ViewBuilder private var fallbacks: some View {
        let lib = model.library
        let playlists = lib.playlists.filter { ($0.trackCount ?? 0) > 0 }.prefix(12)
        if !has("your_playlists") && !playlists.isEmpty {
            HomeShelf(title: "Your playlists") {
                ForEach(Array(playlists)) { p in HomeCard(item: .playlist(p)) }
            }
        }
        if !has("top_artists") && !lib.artists.isEmpty {
            HomeShelf(title: "Your artists") {
                ForEach(lib.artists.prefix(12), id: \.artist.id) { a in HomeCard(item: .artist(a.artist, reason: nil)) }
            }
        }
        if !has("saved_albums") && !lib.albums.isEmpty {
            HomeShelf(title: "Saved albums") {
                ForEach(lib.albums.prefix(12), id: \.album.id) { a in HomeCard(item: .album(a.album)) }
            }
        }
    }
}

nonisolated struct RecentTracks: Codable, Sendable { var tracks: [Track] }

extension SongCharts {
    var countryName: String { Locale.current.localizedString(forRegionCode: country) ?? country }
}

struct ShortcutTile: Identifiable {
    var key: String
    var title: String
    var artwork: String?
    var round = false
    var liked = false
    var target: CollectionTarget
    var route: Route
    var context: PlayContext
    var id: String { key }
}

/// Spotify's section heading: a bold title and an optional "Show all" on the right, centered.
private struct HomeSectionHeader: View {
    let title: String
    var showAll: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title).font(HomeStyle.headline).foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let showAll {
                Button {
                    Haptics.tap()
                    showAll()
                } label: {
                    Text("Show all").font(HomeStyle.showAll).foregroundStyle(Theme.text2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Theme.pagePadding)
    }
}

/// A shelf of Spotify cards: a heading above a horizontal row of 150 pt covers.
private struct HomeShelf<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: HomeStyle.headerSpacing) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(HomeStyle.headline).foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(HomeStyle.cardSubtitle).foregroundStyle(Theme.text2).lineLimit(1)
                }
            }
            .padding(.horizontal, Theme.pagePadding)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: HomeStyle.cardGap) { content }
                    .padding(.horizontal, Theme.pagePadding)
            }
            .scrollIndicators(.hidden)
        }
    }
}

/// The two-column grid of quick picks at the top of Home, each with its collection menu.
private struct ShortcutGrid: View {
    @Environment(AppModel.self) private var model
    let tiles: [ShortcutTile]

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: HomeStyle.tileGap), GridItem(.flexible(), spacing: HomeStyle.tileGap)], spacing: HomeStyle.tileGap) {
            ForEach(tiles) { sc in
                let now = Playback(model: model)
                let current = now.context == sc.context && now.track != nil
                Button { Haptics.tap(); model.open(sc.route) } label: {
                    HStack(spacing: 8) {
                        ArtworkView(path: sc.liked ? "liked:" : sc.artwork, size: HomeStyle.tileHeight,
                                    shape: sc.round ? .circle : .square, symbol: sc.round ? "person.fill" : "music.note")
                        Text(sc.title)
                            .font(HomeStyle.tileTitle)
                            .foregroundStyle(Theme.text)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if current {
                            PlayingBars(playing: now.isPlaying)
                        }
                    }
                    .padding(.trailing, 10)
                    .frame(height: HomeStyle.tileHeight)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(HomeStyle.tile)
                    .clipShape(RoundedRectangle(cornerRadius: HomeStyle.tileRadius, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: HomeStyle.tileRadius, style: .continuous))
                }
                .buttonStyle(.holdable)
                .holdMenu(sc.target, title: sc.title, play: {
                    MenuItem(current && now.isPlaying ? "Pause" : "Play", icon: current && now.isPlaying ? "pause" : "play") {
                        if current { now.toggle() } else { model.playCollection(sc.target, context: sc.context, title: sc.title) }
                    }
                })
            }
        }
        .padding(.horizontal, Theme.pagePadding)
    }
}

/// Spotify's now-playing indicator in a shortcut tile: three bottom-aligned bars in the accent.
private struct PlayingBars: View {
    let playing: Bool
    @State private var tall = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            bar(tall ? 8 : 5)
            bar(tall ? 5 : 10)
            bar(tall ? 10 : 6)
        }
        .frame(width: 10, height: 10, alignment: .bottom)
        .onAppear { animate() }
        .onChange(of: playing) { _, _ in animate() }
        .accessibilityHidden(true)
    }

    private func bar(_ height: CGFloat) -> some View {
        Capsule().fill(Theme.accent).frame(width: 2, height: height)
    }

    private func animate() {
        if playing {
            withAnimation(.easeInOut(duration: 0.45).repeatForever(autoreverses: true)) { tall = true }
        } else {
            withAnimation(.easeOut(duration: 0.2)) { tall = false }
        }
    }
}

/// Spotify's shelf card: a 150 pt cover with 4 pt corners (or a circle for artists), a bold
/// one-line title and a grey one-line subtitle underneath.
struct HomeArtworkCard: View {
    let title: String
    var subtitle: String?
    let artwork: String?
    var round = false
    var action: () -> Void

    var body: some View {
        Button(action: { Haptics.tap(); action() }) {
            VStack(alignment: .leading, spacing: 8) {
                if round {
                    ArtworkView(path: artwork, size: HomeStyle.cardWidth, shape: .circle, symbol: "person.fill")
                } else {
                    ArtworkView(path: artwork, size: HomeStyle.cardWidth, shape: .square)
                        .clipShape(RoundedRectangle(cornerRadius: HomeStyle.cardRadius, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(HomeStyle.cardTitle).foregroundStyle(Theme.text).lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(HomeStyle.cardSubtitle).foregroundStyle(Theme.text2).lineLimit(1)
                    }
                }
            }
            .frame(width: HomeStyle.cardWidth, alignment: .leading)
        }
        .buttonStyle(.holdable)
        .accessibilityLabel([title, subtitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

struct HomeCard: View {
    @Environment(AppModel.self) private var model
    let item: HomeItem

    var body: some View {
        HomeArtworkCard(title: Self.title(item), subtitle: Self.subtitle(item), artwork: Self.artwork(item), round: item.isArtist) {
            Self.open(item, model)
        }
        .holdMenu(ActionSheetHeader(artwork: Self.artwork(item), title: Self.title(item), subtitle: Self.subtitle(item))) { menu }
    }

    private var menu: [MenuItem] {
        switch item {
        case .playlist(let p): model.collectionMenu(.playlist(p), title: p.name)
        case .album(let a): model.collectionMenu(.album(a), title: a.title)
        case .artist(let a, _): model.collectionMenu(.artist(id: a.id, name: a.name), title: a.name)
        case .liked: model.collectionMenu(.liked, title: "Liked Songs")
        case .mix(let m): model.collectionMenu(.mix(m), title: m.title)
        case .track(let t): model.songMenu(t)
        }
    }

    static func title(_ item: HomeItem) -> String {
        switch item {
        case .playlist(let p): p.name
        case .album(let a): a.title
        case .artist(let a, _): a.name
        case .liked: "Liked Songs"
        case .mix(let m): m.title
        case .track(let t): t.title
        }
    }

    static func subtitle(_ item: HomeItem) -> String? {
        switch item {
        case .playlist(let p): p.trackCount.map(Format.songs)
        case .album(let a): [[a.year.map(String.init), a.kindLabel].compactMap { $0 }.joined(separator: " • "), a.artistLine].joined(separator: " · ")
        case .artist(_, let reason): reason ?? "Artist"
        case .liked(let n): Format.songs(n)
        case .mix(let m): m.subtitle
        case .track(let t): t.artistLine
        }
    }

    static func artwork(_ item: HomeItem) -> String? {
        switch item {
        case .playlist(let p): p.artwork
        case .album(let a): a.artworkUrl
        case .artist(let a, _): a.artworkUrl
        case .liked: "liked:"
        case .mix(let m): m.artworkUrls.first
        case .track(let t): t.artworkUrl
        }
    }

    static func open(_ item: HomeItem, _ model: AppModel) {
        switch item {
        case .playlist(let p): model.open(.playlist(p.id))
        case .album(let a): model.open(.album(a.id))
        case .artist(let a, _): model.open(.artist(a.id))
        case .liked: model.open(.liked)
        case .mix(let m): model.open(.mix(m.id))
        case .track(let t): model.player.play([t], at: 0, context: PlayContext(type: "home"), title: nil)
        }
    }
}

extension HomeItem {
    var isArtist: Bool { if case .artist = self { true } else { false } }
}
