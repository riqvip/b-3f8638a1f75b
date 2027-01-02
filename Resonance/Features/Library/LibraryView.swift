import SwiftUI

/// Where the library is scrolled to.
@Observable
final class LibraryScroller {
    var progress: CGFloat = 0
    @ObservationIgnored var metrics = LibraryScrollMetrics()
    @ObservationIgnored var phase: ScrollPhase = .idle
}

/// The sorted library, kept until something it is made of changes: the list, its scrubber and every
/// frame of a scroll ask for it.
final class LibraryListCache {
    struct Key: Equatable {
        var data: UUID
        var filter: LibraryView.Filter?
        var owner: String?
        var artists: String?
        var sort: String
        var needle: String
        var liked: Int
        /// Only for the downloaded ones.
        var downloads: [String]
    }

    private typealias Kept = (key: Key, items: [LibraryView.Item])
    /// The whole list and, while searching, what was found.
    private var whole: Kept?
    private var found: Kept?
    /// Where things are in the custom order.
    private(set) var order: [RootEntry: Int] = [:]

    func items(_ key: Key, order: [RootEntry], make: () -> [LibraryView.Item]) -> [LibraryView.Item] {
        let searching = !key.needle.isEmpty
        if let kept = searching ? found : whole, kept.key == key { return kept.items }
        self.order = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let items = make()
        if searching { found = (key, items) } else { whole = (key, items) }
        return items
    }
}

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var filter: Filter?
    @State private var data: LibraryData?
    @State private var error: Error?
    @AppStorage("libraryGrid") private var grid = false
    @AppStorage("librarySort") private var sort = "recents"
    @State private var reordering = false
    @State private var searching = false
    @FocusState private var searchFocused: Bool
    @State private var find = ""
    /// Playlists → By you / Followed, as the web's joined chip (`nil` is all playlists).
    @State private var owner: String?
    /// Artists → Official / Channels, as the web's joined chip (`nil` is all artists).
    @State private var artistScope: String?

    // Library search recents and the Spotify-style transition's state.
    @State private var recentSearches: [LibraryRecent] = []

    // Tab re-tap scroll-to-top and the scrolling date scrubber.
    @State private var scrollPosition = ScrollPosition(idType: String.self)
    /// Read only by the scrubber: held in the view itself, every frame of a scroll built and sorted
    /// the whole library again.
    @State private var scroller = LibraryScroller()
    @State private var lists = LibraryListCache()
    @State private var scrubVisible = false
    @State private var scrubDragging = false
    /// Where the handle was when the finger took it.
    @State private var scrubStart: CGFloat = 0
    @State private var scrubLabel: String?
    @State private var scrubBubble = false
    @State private var scrubHide: Task<Void, Never>?

    enum Filter: String, CaseIterable { case playlists = "Playlists", albums = "Albums", artists = "Artists", downloaded = "Downloaded" }

    struct LibraryData {
        var tree: LibraryTree
        var albums: [LikedAlbum]
        var artists: [LikedArtist]
        var likedCount: Int
        /// Another one with every change.
        let stamp = UUID()

        func same(as other: LibraryData) -> Bool {
            tree == other.tree && albums == other.albums && artists == other.artists && likedCount == other.likedCount
        }
    }

    enum Item: Identifiable {
        case liked(Int)
        case local(Int)
        case clips(Int)
        case playlist(PlaylistSummary)
        case folder(Folder)
        case album(AlbumSummary)
        case artist(ArtistSummary)
        case mix(Mix)

        var id: String {
            switch self {
            case .liked: "liked"
            case .local: "local"
            case .clips: "clips"
            case .playlist(let p): "playlist:\(p.id)"
            case .folder(let f): "folder:\(f.id)"
            case .album(let a): "album:\(a.id)"
            case .artist(let a): "artist:\(a.id)"
            case .mix(let m): "mix:\(m.id)"
            }
        }
    }

    var body: some View {
        ZStack {
            // The library pane stays mounted (and ignores the keyboard) while searching, so
            // Cancel restores the exact scroll position without a rebuild.
            libraryPane
                .opacity(searching ? 0 : 1)
                .allowsHitTesting(!searching)
                .accessibilityHidden(searching)
            // Only there while searching: with two scroll views on the page iOS followed the
            // wrong one, so the Liquid Glass bar never shrank here.
            if searching {
                searchPane.transition(.opacity)
            }
        }
        .background(Theme.surface.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .navigationTitle("Your Library")
        .task(id: model.libraryVersion) { await load() }
        .task { recentSearches = LibraryRecentStore.load() }
        .onDisappear {
            scrubHide?.cancel()
            scrubVisible = false
            scrubBubble = false
            scrubDragging = false
        }
        .onChange(of: model.tab) { _, tab in
            if tab != .library { searchFocused = false }
        }
        .sheet(isPresented: $reordering) {
            if let data {
                ReorderLibrary(items: items(data, applyingFind: false).filter(Self.reorders)) { order in
                    model.perform(Edit(method: "PUT", path: "/api/library/order",
                                       body: ["items": .array(order.map { .object(["kind": .string($0.kind), "id": $0.id.map(JSONValue.string) ?? .null]) })],
                                       label: "Reordered Your Library"), done: "Saved")
                }
            }
        }
        .accessibilityIdentifier("library")
    }

    /// What has a place in the Custom order. A pinned playlist that lives in a folder only shows up
    /// here: saved with the rest, it would leave its folder.
    static func reorders(_ item: Item) -> Bool {
        switch item {
        case .liked, .local, .clips: false
        case .playlist(let p): p.folderId == nil
        default: true
        }
    }

    // MARK: Library pane (pinned header, list and date scrubber)

    private var libraryPane: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 0).id("libraryTop")
                    if model.offline {
                        Label("You're offline. Downloaded songs still play.", systemImage: "wifi.slash")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text2)
                            .padding(.horizontal, Theme.pagePadding).padding(.top, 8)
                            .accessibilityIdentifier("offlineBanner")
                    }
                    sortRow
                        .padding(.top, 8)
                    content(data: data)
                }
                .padding(.bottom, 24)
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .scrollPosition($scrollPosition)
            .scrollIndicators(.hidden)
            // The header brings its own fade.
            .scrollEdgeEffectHidden(true, for: .top)
            .refreshable { await load() }
            .overlay(alignment: .trailing) {
                scrubber(proxy: proxy)
            }
            .onScrollGeometryChange(for: LibraryScrollMetrics.self) { geometry in
                LibraryScrollMetrics(geometry)
            } action: { _, metrics in
                scroller.metrics = metrics
                guard !scrubDragging else { return }
                scroller.progress = metrics.progress
                if scrollPhaseIsActive { showScrubber() }
            }
            .onScrollPhaseChange { _, phase in
                scroller.phase = phase
                guard !searching, !scrubDragging else { return }
                if scrollPhaseIsActive {
                    showScrubber()
                } else if phase == .idle {
                    scheduleScrubHide()
                }
            }
            .onChange(of: model.libraryScrollTop) { _, _ in
                withAnimation(.easeInOut(duration: 0.25)) { scrollPosition.scrollTo(edge: .top) }
            }
            .safeAreaInset(edge: .top, spacing: 0) { header }
        }
    }

    // MARK: Header (avatar, "Your Library", search and +) and pinned glass chips

    private var header: some View {
        VStack(spacing: 0) {
            DownloadProgressBanner(downloads: model.downloads)
            HStack(spacing: 0) {
                ProfileButton()
                Text("Your Library")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .padding(.leading, 8)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button { Haptics.tap(); beginSearch() } label: {
                    Image(systemName: "magnifyingglass").font(.system(size: 22, weight: .regular)).foregroundStyle(Theme.text)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Search in Your Library")
                Button { Haptics.tap(); model.showCreate = true } label: {
                    Image(systemName: "plus").font(.system(size: 24, weight: .regular)).foregroundStyle(Theme.text)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Create")
            }
            .padding(.leading, 16)
            .padding(.trailing, 6)
            .frame(height: 44)
            .padding(.top, 2)
            .padding(.bottom, 8)
            filterChips
                .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .bottom) {
            // Solid behind the title; the fade ends above the chips, so rows show through their
            // glass, as on playlists.
            VStack(spacing: 0) {
                Theme.surface
                LinearGradient(stops: [
                    .init(color: Theme.surface, location: 0),
                    .init(color: Theme.surface.opacity(0.84), location: 0.16),
                    .init(color: Theme.surface.opacity(0.42), location: 0.38),
                    .init(color: Theme.surface.opacity(0.22), location: 0.68),
                    .init(color: Theme.surface.opacity(0), location: 1),
                ], startPoint: .top, endPoint: .bottom)
                // The chips, the space under them and the last bit above.
                .frame(height: 32 + 24 + 14)
            }
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
        }
    }

    // MARK: Filter chips

    /// Channels are only offered when the library has one, as on the web.
    private var hasChannels: Bool {
        data?.artists.contains { $0.artist.kind == "channel" } ?? false
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if filter != nil {
                    Button { Haptics.selection(); filter = nil; owner = nil; artistScope = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.text)
                            .frame(width: 32, height: 32)
                            .glassEffect(.regular.interactive(), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear filter")
                }
                if filter == nil || filter == .playlists { playlistsChips }
                if filter == nil || filter == .albums {
                    GlassChip(title: "Albums", selected: filter == .albums) { pickFilter(.albums) }
                }
                if filter == nil || filter == .artists { artistsChips }
                if filter == nil || filter == .downloaded {
                    GlassChip(title: "Downloaded", selected: filter == .downloaded) { pickFilter(.downloaded) }
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 16)
            .frame(height: 32)
            .animation(.snappy, value: filter)
            .animation(.snappy, value: owner)
            .animation(.snappy, value: artistScope)
        }
        .scrollIndicators(.hidden)
        // A pressed glass chip grows past the row: don't cut it off.
        .scrollClipDisabled()
    }

    private var playlistsChips: some View {
        let open = filter == .playlists
        return HStack(spacing: 8) {
            GlassChip(title: "Playlists", selected: open && owner == nil) { pickPlaylists(nil) }
            if open {
                GlassChip(title: "By you", selected: owner == "mine") { pickPlaylists("mine") }
                GlassChip(title: "Followed", selected: owner == "followed") { pickPlaylists("followed") }
            }
        }
    }

    private var artistsChips: some View {
        let open = filter == .artists
        let showParts = open && hasChannels
        return HStack(spacing: 8) {
            GlassChip(title: "Artists", selected: open && artistScope == nil) { pickArtists(nil) }
            if showParts {
                GlassChip(title: "Official", selected: artistScope == "official") { pickArtists("official") }
                GlassChip(title: "Channels", selected: artistScope == "channels") { pickArtists("channels") }
            }
        }
    }

    private func pickFilter(_ next: Filter) {
        filter = filter == next ? nil : next
        owner = nil
        artistScope = nil
    }

    /// The pill's first part means all playlists; picking it again turns the chip off, as on
    /// the web. A picked joined part stays picked.
    private func pickPlaylists(_ scope: String?) {
        if filter != .playlists {
            filter = .playlists
            owner = scope
            artistScope = nil
            return
        }
        if scope == nil && owner == nil {
            filter = nil
            owner = nil
            return
        }
        owner = scope
    }

    /// Like Playlists: the first part means artists and channels; again turns the chip off.
    private func pickArtists(_ scope: String?) {
        if filter != .artists {
            filter = .artists
            artistScope = scope
            owner = nil
            return
        }
        if scope == nil && artistScope == nil {
            filter = nil
            artistScope = nil
            return
        }
        artistScope = scope
    }

    // MARK: Sort row

    private var sortRow: some View {
        HStack(spacing: 0) {
            Menu {
                Picker("Sort by", selection: Binding(
                    get: { sort },
                    set: { next in
                        sort = next
                        model.preferences.setLibrarySort(next)
                    }
                )) {
                    Text("Recents").tag("recents")
                    Text("Recently added").tag("added")
                    Text("Alphabetical").tag("alpha")
                    Text("Creator").tag("creator")
                    Text("Custom order").tag("custom")
                }
                if sort == "custom" {
                    Button { reordering = true } label: { Label("Change the order", systemImage: "arrow.up.arrow.down") }
                }
            } label: {
                HStack(spacing: 16) {
                    Image(systemName: "arrow.up.arrow.down").font(.system(size: 16, weight: .semibold))
                    Text(sortName).font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(Theme.text)
                .frame(height: 44)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("librarySort")
            Spacer(minLength: 0)
            Button { Haptics.selection(); grid.toggle() } label: {
                Image(systemName: grid ? "list.bullet" : "square.grid.2x2").font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.text)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(grid ? "Show as list" : "Show as grid")
        }
        .padding(.leading, 16)
        .padding(.trailing, 2)
    }

    // MARK: List, grid, offline and loading states

    @ViewBuilder private func content(data: LibraryData?) -> some View {
        if let data {
            let list = items(data, applyingFind: false)
            if grid {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), alignment: .top)], spacing: 20) {
                    ForEach(list) { item in
                        gridCell(item, data: data)
                            .id(item.id)
                            .holdMenu(hold(item).target, title: hold(item).title)
                    }
                }
                .padding(.horizontal, 16)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(list) { item in
                        row(item, data: data)
                            .id(item.id)
                            .holdMenu(hold(item).target, title: hold(item).title)
                    }
                }
            }
        } else if model.offline && !model.downloads.songs.isEmpty {
            // Nothing saved from before, but downloads still play.
            let songs = model.downloads.songs
            Text("Downloaded songs").font(.sectionTitle).padding(.horizontal, 16).padding(.top, 8)
            LazyVStack(spacing: 0) {
                ForEach(Array(songs.enumerated()), id: \.element.id) { i, t in
                    TrackRow(track: t) { model.player.play(songs, at: i, context: PlayContext(type: "downloads"), title: "Downloaded") }
                }
            }
        } else if let error {
            ErrorView(error: error) { await load() }.frame(height: 360)
        } else {
            LoadingView().frame(height: 360)
        }
    }

    // MARK: Search pane (Spotify's Library search transition)

    private var searchPane: some View {
        ScrollView {
            if find.trimmingCharacters(in: .whitespaces).isEmpty {
                if !recentSearches.isEmpty {
                    recentSearchesList
                }
            } else if let data {
                searchResults(data)
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .scrollIndicators(.hidden)
        .scrollEdgeEffectHidden(true, for: .top)
        .safeAreaInset(edge: .top, spacing: 0) { searchBar }
        .background(Theme.surface.ignoresSafeArea())
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .regular)).foregroundStyle(Theme.text2)
                TextField("Search in Your Library", text: $find)
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.text)
                    .tint(Theme.accent)
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityIdentifier("librarySearch")
                if !find.isEmpty {
                    Button { find = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(Theme.text2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .glassEffect(.regular, in: .capsule)
            Button { Haptics.tap(); cancelSearch() } label: {
                Text("Cancel").font(.system(size: 15, weight: .regular)).foregroundStyle(Theme.text)
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel")
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .frame(height: 44)
        .padding(.top, 2)
        .padding(.bottom, 10)
        .background { FieldFade() }
    }

    @ViewBuilder private func searchResults(_ data: LibraryData) -> some View {
        let matches = items(data)
        if grid {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), alignment: .top)], spacing: 20) {
                ForEach(matches) { item in
                    gridCell(item, data: data)
                        .id(item.id)
                        .holdMenu(hold(item).target, title: hold(item).title)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(matches) { item in
                    row(item, data: data)
                        .id(item.id)
                        .holdMenu(hold(item).target, title: hold(item).title)
                }
            }
            .padding(.top, 8)
        }
    }

    private var recentSearchesList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Recent searches")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 4)
            ForEach(recentSearches) { item in
                recentRow(item)
            }
        }
        .opacity(searching ? 1 : 0)
        .animation(.easeIn(duration: 0.2).delay(0.08), value: searching)
    }

    private func recentRow(_ recent: LibraryRecent) -> some View {
        HStack(spacing: 0) {
            Button {
                Haptics.tap()
                openRecent(recent)
            } label: {
                HStack(spacing: 12) {
                    ArtworkView(path: recent.artwork, size: 64, shape: recent.round ? .circle : .rounded, symbol: recent.symbol ?? "music.note")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(recent.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                        HStack(spacing: 4) {
                            if recent.downloaded {
                                Image(systemName: "arrow.down.circle.fill").font(.system(size: 13)).foregroundStyle(Theme.accent)
                                    .accessibilityLabel("Downloaded")
                            }
                            Text(recent.subtitle).font(.system(size: 13)).foregroundStyle(Theme.text2).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                }
                .padding(.leading, 16)
                .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                Haptics.tap()
                removeRecent(recent)
            } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .regular)).foregroundStyle(Theme.text2)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(recent.title) from recent searches")
        }
        .padding(.trailing, 8)
    }

    private func beginSearch() {
        find = ""
        scrubHide?.cancel()
        scrubVisible = false
        scrubBubble = false
        withAnimation(.easeInOut(duration: 0.3)) { searching = true }
        Task { @MainActor in
            // Once the pane is in place, or the field isn't there to take the focus yet.
            try? await Task.sleep(for: .milliseconds(60))
            if searching { searchFocused = true }
        }
    }

    private func cancelSearch() {
        searchFocused = false
        withAnimation(.easeInOut(duration: 0.3)) { searching = false }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(320))
            if !searching { find = "" }
        }
    }

    private func recordRecent(_ item: Item, data: LibraryData) {
        recentSearches = LibraryRecentStore.adding(recentEntry(item, data: data), to: recentSearches)
        LibraryRecentStore.save(recentSearches)
    }

    private func openRecent(_ recent: LibraryRecent) {
        guard let route = route(for: recent) else { return }
        recentSearches = LibraryRecentStore.adding(recent, to: recentSearches)
        LibraryRecentStore.save(recentSearches)
        searchFocused = false
        model.open(route)
    }

    private func removeRecent(_ recent: LibraryRecent) {
        recentSearches = LibraryRecentStore.removing(recent, from: recentSearches)
        LibraryRecentStore.save(recentSearches)
    }

    private func route(for recent: LibraryRecent) -> Route? {
        switch recent.kind {
        case "liked": return .liked
        case "local": return .local
        case "clips": return .clips
        case "playlist": return recent.refId.map(Route.playlist)
        case "folder": return recent.refId.map(Route.folder)
        case "album": return recent.refId.map(Route.album)
        case "artist": return recent.refId.map(Route.artist)
        case "mix": return recent.refId.map(Route.mix)
        default: return nil
        }
    }

    private func recentEntry(_ item: Item, data: LibraryData) -> LibraryRecent {
        let d = model.downloads
        switch item {
        case .liked(let n):
            return LibraryRecent(kind: "liked", refId: nil, title: "Liked Songs", subtitle: "Playlist · \(Format.songs(n))", artwork: "liked:", downloaded: d.wants("liked", nil))
        case .local(let n):
            return LibraryRecent(kind: "local", refId: nil, title: "Local files", subtitle: "Playlist · \(Format.songs(n))", symbol: "folder.fill")
        case .clips(let n):
            return LibraryRecent(kind: "clips", refId: nil, title: "Clips", subtitle: "Playlist · \(Format.songs(n))", symbol: "scissors")
        case .playlist(let p):
            return LibraryRecent(kind: "playlist", refId: p.id, title: p.name, subtitle: "Playlist · \(Format.songs(p.trackCount ?? 0))", artwork: p.artwork, downloaded: d.wants("playlist", p.id))
        case .folder(let f):
            return LibraryRecent(kind: "folder", refId: f.id, title: f.name, subtitle: "Folder · \(folderCount(f.id, data)) playlists", symbol: "folder.fill")
        case .album(let a):
            return LibraryRecent(kind: "album", refId: a.id, title: a.title, subtitle: "\(a.kindLabel) · \(a.artistLine)", artwork: a.artworkUrl, downloaded: d.wants("album", a.id))
        case .artist(let a):
            return LibraryRecent(kind: "artist", refId: a.id, title: a.name, subtitle: a.kind == "channel" ? "YouTube channel" : "Artist", artwork: a.artworkUrl, round: true, symbol: "person.fill")
        case .mix(let m):
            return LibraryRecent(kind: "mix", refId: m.id, title: m.title, subtitle: "Mix · \(m.subtitle)", artwork: m.artworkUrls.first)
        }
    }

    // MARK: Date scrubber

    private var scrollPhaseIsActive: Bool {
        scroller.phase == .interacting || scroller.phase == .decelerating || scroller.phase == .animating
    }

    @ViewBuilder private func scrubber(proxy: ScrollViewProxy) -> some View {
        if scrubVisible, let data {
            let list = items(data, applyingFind: false)
            if list.count > 1 {
                GeometryReader { geo in
                    let thumbHeight: CGFloat = 56
                    let trackTop: CGFloat = 122
                    let trackBottom: CGFloat = 16
                    let usable = max(1, geo.size.height - trackTop - trackBottom - thumbHeight)
                    let y = trackTop + usable * min(1, max(0, scroller.progress))
                    HStack(spacing: 10) {
                        if scrubBubble, let scrubLabel {
                            Text(scrubLabel)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, 14)
                                .frame(height: 34)
                                .glassEffect(.regular, in: .capsule)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .frame(width: 40, height: thumbHeight)
                            .contentShape(Capsule())
                            // Not interactive: glass that reacts to the finger stretched
                            // instead of moving at first.
                            .glassEffect(.regular, in: .capsule)
                            .gesture(
                                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                                    .onChanged { value in
                                        if !scrubDragging { beginScrub() }
                                        updateScrub(to: scrubStart + value.translation.height / usable, proxy: proxy, data: data, list: list)
                                    }
                                    .onEnded { _ in endScrub() }
                            )
                            .accessibilityLabel("Scroll through your library")
                            .accessibilityHint("Press and drag up or down to move through the list")
                            .accessibilityIdentifier("libraryScrubber")
                    }
                    .frame(height: thumbHeight)
                    .padding(.trailing, 4)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topTrailing)
                    .offset(y: y)
                }
                .transition(.opacity)
            }
        }
    }

    private func showScrubber() {
        if scrubVisible {
            scrubHide?.cancel()
            return
        }
        guard scroller.metrics.canScroll, let data, items(data, applyingFind: false).count > 1 else { return }
        scrubHide?.cancel()
        withAnimation(.easeInOut(duration: 0.18)) { scrubVisible = true }
    }

    private func scheduleScrubHide() {
        scrubHide?.cancel()
        scrubHide = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, !scrubDragging else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                scrubVisible = false
                scrubBubble = false
            }
        }
    }

    private func beginScrub() {
        scrubDragging = true
        scrubStart = scroller.progress
        Haptics.tap()
        scrubHide?.cancel()
        if !scrubVisible {
            withAnimation(.easeInOut(duration: 0.15)) { scrubVisible = true }
        }
    }

    private func endScrub() {
        guard scrubDragging else { return }
        scrubDragging = false
        scheduleScrubHide()
    }

    private func updateScrub(to progress: CGFloat, proxy: ScrollViewProxy, data: LibraryData, list: [Item]) {
        let fraction = min(1, max(0, progress))
        scroller.progress = fraction
        guard !list.isEmpty else { return }
        let index = Int((fraction * CGFloat(list.count - 1)).rounded())
        let item = list[min(list.count - 1, max(0, index))]
        let label = scrubLabel(for: item, data: data)
        if label != scrubLabel {
            scrubLabel = label
            Haptics.selection()
        }
        scrubBubble = scrubLabel != nil
        let target = item.id
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if index == 0 {
                proxy.scrollTo("libraryTop", anchor: .top)
            } else {
                proxy.scrollTo(target, anchor: .top)
            }
        }
    }

    private func scrubLabel(for item: Item, data: LibraryData) -> String? {
        LibraryScrubber.label(sort: sort, item: scrubItem(item, data: data))
    }

    /// The dates each Library model carries: playlists use createdAt (falling back to
    /// updatedAt), albums and artists likedAt, folders createdAt, saved mixes addedAt; liked
    /// songs, local files and clips only have lastPlayedAt from the API.
    private func scrubItem(_ item: Item, data: LibraryData) -> LibraryScrubItem {
        switch item {
        case .liked:
            return LibraryScrubItem(name: "Liked Songs", lastPlayedAt: data.tree.liked?.lastPlayedAt)
        case .local:
            return LibraryScrubItem(name: "Local files", lastPlayedAt: data.tree.local?.lastPlayedAt)
        case .clips:
            return LibraryScrubItem(name: "Clips", lastPlayedAt: data.tree.clips?.lastPlayedAt)
        case .playlist(let p):
            return LibraryScrubItem(name: p.name, lastPlayedAt: p.lastPlayedAt, addedAt: p.createdAt ?? p.updatedAt)
        case .folder(let f):
            return LibraryScrubItem(name: f.name, addedAt: f.createdAt)
        case .album(let a):
            let liked = data.albums.first { $0.album.id == a.id }
            return LibraryScrubItem(name: a.title, creator: a.artistLine, lastPlayedAt: liked?.lastPlayedAt, addedAt: liked?.likedAt)
        case .artist(let a):
            let liked = data.artists.first { $0.artist.id == a.id }
            return LibraryScrubItem(name: a.name, creator: a.name, lastPlayedAt: liked?.lastPlayedAt, addedAt: liked?.likedAt)
        case .mix(let m):
            let saved = data.tree.mixes.first { $0.mix.id == m.id || $0.id == m.id }
            return LibraryScrubItem(name: m.title, lastPlayedAt: saved?.lastPlayedAt, addedAt: saved?.addedAt)
        }
    }

    // MARK: Loading and sorting

    private func load() async {
        guard let api = model.api else { return }
        if data == nil, let saved = try? await CacheMode.$only.withValue(true, operation: { () async throws -> LibraryData in
            async let tree = api.library()
            async let albums = api.likedAlbums()
            async let artists = api.likedArtists()
            return LibraryData(tree: try await tree, albums: try await albums, artists: try await artists, likedCount: model.likedTracks.count)
        }) { data = saved }
        do {
            async let tree = api.library()
            async let albums = api.likedAlbums()
            async let artists = api.likedArtists()
            let next = LibraryData(tree: try await tree, albums: try await albums, artists: try await artists, likedCount: model.likedTracks.count)
            if data?.same(as: next) != true { data = next }
            error = nil
        } catch is CancellationError {
        } catch let e {
            if data == nil { error = e }
        }
    }

    private var sortName: String {
        switch sort {
        case "added": "Recently added"
        case "alpha": "Alphabetical"
        case "creator": "Creator"
        case "custom": "Custom order"
        default: "Recents"
        }
    }

    /// The key a row sorts by for the chosen order.
    private func key(_ item: Item, recent: String, added: String) -> String {
        switch sort {
        case "custom":
            // Placed items in their dragged order, then the rest by recents.
            let (kind, id): (String, String?) = switch item {
            case .liked: ("liked", nil)
            case .local: ("local", nil)
            case .clips: ("clips", nil)
            case .playlist(let p): ("playlist", p.id)
            case .folder(let f): ("folder", f.id)
            case .album(let a): ("album", a.id)
            case .artist(let a): ("artist", a.id)
            case .mix(let m): ("mix", m.id)
            }
            if let i = lists.order[RootEntry(kind: kind, id: id)] { return String(format: "0%06d", i) }
            // Newest first after them: invert the digits so an ascending sort runs backwards.
            return "1" + String(recent.map { c in c.wholeNumberValue.map { Character(String(9 - $0)) } ?? c })

        case "added": return added
        case "alpha", "creator":
            let (title, creator): (String, String) = switch item {
            case .liked: ("Liked Songs", "")
            case .local: ("Local files", "")
            case .clips: ("Clips", "")
            case .playlist(let p): (p.name, "")
            case .folder(let f): (f.name, "")
            case .album(let a): (a.title, a.artistLine)
            case .artist(let a): (a.name, a.name)
            case .mix(let m): (m.title, "")
            }
            return (sort == "creator" ? creator + "\u{1}" : "") + title.lowercased()
        default: return recent
        }
    }

    private func likedKey(_ data: LibraryData) -> String {
        key(.liked(model.likedTracks.count), recent: data.tree.liked?.lastPlayedAt ?? "", added: "")
    }

    private func artistInScope(_ a: ArtistSummary) -> Bool {
        guard filter == .artists, let artistScope else { return true }
        switch artistScope {
        case "official": return a.kind != "channel"
        case "channels": return a.kind == "channel"
        default: return true
        }
    }

    /// Whether something in this folder (nil: in none) has a line of its own in the list.
    static func lists(in folder: String?, flat: Bool) -> Bool { flat || folder == nil }

    private func items(_ data: LibraryData, applyingFind: Bool = true) -> [Item] {
        let key = LibraryListCache.Key(
            data: data.stamp, filter: filter, owner: owner, artists: artistScope, sort: sort,
            needle: applyingFind ? find.trimmingCharacters(in: .whitespaces) : "", liked: model.likedTracks.count,
            downloads: filter == .downloaded ? model.downloads.collections.map(\.key) : [])
        return lists.items(key, order: sort == "custom" ? data.tree.rootOrder ?? [] : []) { sorted(data, needle: key.needle) }
    }

    private func sorted(_ data: LibraryData, needle: String) -> [Item] {
        let pins = data.tree.pins
        func pinIndex(_ kind: String, _ id: String?) -> Int? { pins.firstIndex { $0.kind == kind && $0.id == id } }
        // Folders are for finding your way. Whoever searches, or lists only what they follow (a
        // folder says nothing about that), wants what is in them too.
        let flat = !needle.isEmpty || (filter == .playlists && owner == "followed")
        var out: [(Item, pinned: Int?, sortKey: String)] = []
        if filter == .downloaded {
            let d = model.downloads
            if d.wants("liked", nil) { out.append((.liked(model.likedTracks.count), pinIndex("liked", nil), likedKey(data))) }
            for node in data.tree.nodes.items {
                if case .playlist(let p) = node, d.wants("playlist", p.id) { out.append((.playlist(p), pinIndex("playlist", p.id), p.lastPlayedAt ?? "")) }
            }
            for a in data.albums where d.wants("album", a.album.id) { out.append((.album(a.album), pinIndex("album", a.album.id), a.lastPlayedAt ?? "")) }
        }
        if filter == nil || filter == .playlists {
            // In the chosen order like everything else; on top only when it's pinned.
            out.append((.liked(model.likedTracks.count), pinIndex("liked", nil), likedKey(data)))
            if let n = data.tree.clips?.trackCount, n > 0 { out.append((.clips(n), nil, key(.clips(n), recent: data.tree.clips?.lastPlayedAt ?? "", added: ""))) }
            if let n = data.tree.local?.trackCount, n > 0 { out.append((.local(n), pinIndex("local", nil), key(.local(n), recent: data.tree.local?.lastPlayedAt ?? "", added: ""))) }
            for node in data.tree.nodes.items {
                switch node {
                // Pinned playlists show at the top wherever they live, as on the web.
                case .playlist(let p) where Self.lists(in: p.folderId, flat: flat) || pinIndex("playlist", p.id) != nil:
                    out.append((.playlist(p), pinIndex("playlist", p.id), key(.playlist(p), recent: p.lastPlayedAt ?? p.updatedAt ?? "", added: p.createdAt ?? "")))
                case .folder(let f) where Self.lists(in: f.parentId, flat: flat):
                    out.append((.folder(f), pinIndex("folder", f.id), key(.folder(f), recent: "", added: "")))
                default: break
                }
            }
            for saved in data.tree.mixes {
                out.append((.mix(saved.mix), pinIndex("mix", saved.id), key(.mix(saved.mix), recent: saved.lastPlayedAt ?? "", added: "")))
            }
        }
        if filter == nil || filter == .albums {
            for a in data.albums { out.append((.album(a.album), pinIndex("album", a.album.id), key(.album(a.album), recent: a.lastPlayedAt ?? a.likedAt ?? "", added: a.likedAt ?? ""))) }
        }
        if filter == nil || filter == .artists {
            for a in data.artists where artistInScope(a.artist) {
                out.append((.artist(a.artist), pinIndex("artist", a.artist.id), key(.artist(a.artist), recent: a.lastPlayedAt ?? a.likedAt ?? "", added: a.likedAt ?? "")))
            }
        }
        out = out.filter { entry in
            if filter == .playlists, let scope = owner {
                switch entry.0 {
                case .playlist(let p):
                    if (p.readOnly == true) != (scope == "followed") { return false }
                case .folder, .liked, .local, .clips:
                    if scope == "followed" { return false }
                case .mix:
                    if scope != "followed" { return false }
                default:
                    break
                }
            }
            guard !needle.isEmpty else { return true }
            let name: String = switch entry.0 {
            case .liked: "Liked Songs"
            case .local: "Local files"
            case .clips: "Clips"
            case .playlist(let p): p.name
            case .folder(let f): f.name
            case .album(let a): a.title + " " + a.artistLine
            case .artist(let a): a.name
            case .mix(let m): m.title
            }
            return name.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        // Pins first in their order, then most recently played or added.
        return out.sorted { l, r in
            switch (l.pinned, r.pinned) {
            case let (a?, b?): return a < b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return sort == "alpha" || sort == "creator" || sort == "custom" ? l.sortKey < r.sortKey : l.sortKey > r.sortKey
            }
        }.map(\.0)
    }

    /// What holding an item opens the menu of.
    private func hold(_ item: Item) -> (target: CollectionTarget, title: String) {
        switch item {
        case .liked: (.liked, "Liked Songs")
        case .local: (.local, "Local files")
        case .clips: (.clips, "Clips")
        case .playlist(let p): (.playlist(p), p.name)
        case .folder(let f): (.folder(f), f.name)
        case .album(let a): (.album(a), a.title)
        case .artist(let a): (.artist(id: a.id, name: a.name, artwork: a.artworkUrl), a.name)
        case .mix(let m): (.mix(m), m.title)
        }
    }

    private func folderCount(_ id: String, _ data: LibraryData) -> Int {
        data.tree.nodes.items.filter { if case .playlist(let p) = $0 { p.folderId == id } else { false } }.count
    }

    private func isPinned(_ item: Item, _ data: LibraryData) -> Bool {
        let pins = data.tree.pins
        switch item {
        case .liked: return pins.contains { $0.kind == "liked" }
        case .local, .clips: return false
        case .playlist(let p): return pins.contains { $0.kind == "playlist" && $0.id == p.id }
        case .folder(let f): return pins.contains { $0.kind == "folder" && $0.id == f.id }
        case .album(let a): return pins.contains { $0.kind == "album" && $0.id == a.id }
        case .artist(let a): return pins.contains { $0.kind == "artist" && $0.id == a.id }
        case .mix(let m): return pins.contains { $0.kind == "mix" && $0.id == m.id }
        }
    }

    private func open(_ item: Item, data: LibraryData) {
        if searching {
            recordRecent(item, data: data)
            searchFocused = false
        }
        model.open(route(of: item))
    }

    private func route(of item: Item) -> Route {
        switch item {
        case .liked: .liked
        case .local: .local
        case .clips: .clips
        case .playlist(let p): .playlist(p.id)
        case .folder(let f): .folder(f.id)
        case .album(let a): .album(a.id)
        case .artist(let a): .artist(a.id)
        case .mix(let m): .mix(m.id)
        }
    }

    @ViewBuilder private func row(_ item: Item, data: LibraryData) -> some View {
        let pinned = isPinned(item, data)
        let d = model.downloads
        switch item {
        case .liked(let n):
            LibraryRow(title: "Liked Songs", subtitle: "Playlist · \(Format.songs(n))", artwork: "liked:", pinned: pinned, downloaded: d.wants("liked", nil), dimmed: model.offline && !d.wants("liked", nil)) { open(item, data: data) }
        case .local(let n):
            LibraryRow(title: "Local files", subtitle: "Playlist · \(Format.songs(n))", artwork: nil, symbol: "folder.fill") { open(item, data: data) }
        case .clips(let n):
            LibraryRow(title: "Clips", subtitle: "Playlist · \(Format.songs(n))", artwork: nil, symbol: "scissors") { open(item, data: data) }
        case .playlist(let p):
            LibraryRow(title: p.name, subtitle: "Playlist · \(Format.songs(p.trackCount ?? 0))", artwork: p.artwork, pinned: pinned, downloaded: d.wants("playlist", p.id), dimmed: model.offline && !d.wants("playlist", p.id)) { open(item, data: data) }
        case .folder(let f):
            LibraryRow(title: f.name, subtitle: "Folder · \(folderCount(f.id, data)) playlists", artwork: nil, pinned: pinned, symbol: "folder.fill") { open(item, data: data) }
        case .album(let a):
            LibraryRow(title: a.title, subtitle: "\(a.kindLabel) · \(a.artistLine)", artwork: a.artworkUrl, pinned: pinned, downloaded: d.wants("album", a.id), dimmed: model.offline && !d.wants("album", a.id)) { open(item, data: data) }
        case .artist(let a):
            LibraryRow(title: a.name, subtitle: a.kind == "channel" ? "YouTube channel" : "Artist", artwork: a.artworkUrl, round: true, pinned: pinned, symbol: "person.fill") { open(item, data: data) }
        case .mix(let m):
            LibraryRow(title: m.title, subtitle: "Mix · \(m.subtitle)", artwork: m.artworkUrls.first, pinned: pinned) { open(item, data: data) }
        }
    }

    @ViewBuilder private func gridCell(_ item: Item, data: LibraryData) -> some View {
        switch item {
        case .liked(let n): LibraryGridCell(title: "Liked Songs", subtitle: Format.songs(n), artwork: "liked:") { open(item, data: data) }
        case .local(let n): LibraryGridCell(title: "Local files", subtitle: Format.songs(n), artwork: nil) { open(item, data: data) }
        case .clips(let n): LibraryGridCell(title: "Clips", subtitle: Format.songs(n), artwork: nil) { open(item, data: data) }
        case .playlist(let p): LibraryGridCell(title: p.name, subtitle: "Playlist", artwork: p.artwork) { open(item, data: data) }
        case .folder(let f): LibraryGridCell(title: f.name, subtitle: "Folder", artwork: nil) { open(item, data: data) }
        case .album(let a): LibraryGridCell(title: a.title, subtitle: a.artistLine, artwork: a.artworkUrl) { open(item, data: data) }
        case .artist(let a): LibraryGridCell(title: a.name, subtitle: a.kind == "channel" ? "YouTube channel" : "Artist", artwork: a.artworkUrl, round: true) { open(item, data: data) }
        case .mix(let m): LibraryGridCell(title: m.title, subtitle: "Mix", artwork: m.artworkUrls.first) { open(item, data: data) }
        }
    }
}

/// A folder's playlists and subfolders, from the library tree.
struct FolderPage: View {
    let id: String
    @Environment(AppModel.self) private var model

    var body: some View {
        Loader(load: { try await $0.library() }) { (tree: LibraryTree) in
            let nodes = tree.nodes.items
            let name = nodes.compactMap { if case .folder(let f) = $0, f.id == id { f.name } else { nil } }.first ?? "Folder"
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(nodes) { node in
                        switch node {
                        case .folder(let f) where f.parentId == id:
                            LibraryRow(title: f.name, subtitle: "Folder", artwork: nil, symbol: "folder.fill") { model.open(.folder(f.id)) }
                        case .playlist(let p) where p.folderId == id:
                            LibraryRow(title: p.name, subtitle: "Playlist · \(Format.songs(p.trackCount ?? 0))", artwork: p.artwork) { model.open(.playlist(p.id)) }
                        default:
                            EmptyView()
                        }
                    }
                }
                .padding(.vertical, 8)
            }
            .background(Theme.surface.ignoresSafeArea())
            .navigationTitle(name)
        }
    }
}

/// Drag Your Library into your own order (Custom order).
struct ReorderLibrary: View {
    @Environment(\.dismiss) private var dismiss
    @State var items: [LibraryView.Item]
    let save: ([RootEntry]) -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(items) { item in
                    HStack(spacing: 12) {
                        ArtworkView(path: artwork(item), size: 40, shape: isArtist(item) ? .circle : .rounded, symbol: isFolder(item) ? "folder.fill" : "music.note")
                        Text(title(item)).lineLimit(1)
                    }
                }
                .onMove { items.move(fromOffsets: $0, toOffset: $1); Haptics.selection() }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Custom order")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(items.compactMap(entry)); dismiss() }
                }
            }
        }
    }

    private func entry(_ item: LibraryView.Item) -> RootEntry? {
        switch item {
        case .playlist(let p): RootEntry(kind: "playlist", id: p.id)
        case .folder(let f): RootEntry(kind: "folder", id: f.id)
        case .album(let a): RootEntry(kind: "album", id: a.id)
        case .artist(let a): RootEntry(kind: "artist", id: a.id)
        case .mix(let m): RootEntry(kind: "mix", id: m.id)
        default: nil
        }
    }

    private func title(_ item: LibraryView.Item) -> String {
        switch item {
        case .liked: "Liked Songs"
        case .local: "Local files"
        case .clips: "Clips"
        case .playlist(let p): p.name
        case .folder(let f): f.name
        case .album(let a): a.title
        case .artist(let a): a.name
        case .mix(let m): m.title
        }
    }

    private func artwork(_ item: LibraryView.Item) -> String? {
        switch item {
        case .playlist(let p): p.artwork
        case .album(let a): a.artworkUrl
        case .artist(let a): a.artworkUrl
        case .mix(let m): m.artworkUrls.first
        default: nil
        }
    }

    private func isArtist(_ item: LibraryView.Item) -> Bool { if case .artist = item { true } else { false } }
    private func isFolder(_ item: LibraryView.Item) -> Bool { if case .folder = item { true } else { false } }
}

/// Spotify's "Downloading 3091 of 3096" strip with a green bar, at the top of Your Library while
/// songs are still coming down to this phone. It slides in when downloads start and away once
/// every wanted song is here.
private struct DownloadProgressBanner: View {
    let downloads: Downloads

    var body: some View {
        let overall = downloads.overall
        let waitingWifi = downloads.waitingForWifi
        VStack(spacing: 0) {
            if let overall {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(waitingWifi ? "Waiting for Wi-Fi" : "Downloading").font(.system(size: 15, weight: .bold))
                        Spacer()
                        Text("\(overall.done) of \(overall.total)")
                            .font(.system(size: 15, weight: .bold))
                            .monospacedDigit()
                            .contentTransition(.identity)
                    }
                    .foregroundStyle(Theme.text)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.16))
                            Capsule().fill(Theme.accent)
                                .frame(width: geo.size.width * CGFloat(overall.done) / CGFloat(max(overall.total, 1)))
                        }
                    }
                    .frame(height: 3)
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 14)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(waitingWifi
                    ? "Waiting for Wi-Fi, \(overall.done) of \(overall.total) songs downloaded"
                    : "Downloading \(overall.done) of \(overall.total) songs")
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .clipped()
        .animation(.easeInOut(duration: 0.3), value: overall == nil)
    }
}
