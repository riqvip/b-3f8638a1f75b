import SwiftUI
import UIKit

nonisolated struct SearchPlaylistHit: Codable, Hashable, Sendable {
    var playlistId: String
    var title: String
    var author: String?
    var itemCount: Int?
    var artworkUrl: String?
}

nonisolated struct LyricsMatchHit: Codable, Hashable, Sendable {
    nonisolated struct Line: Codable, Hashable, Sendable { var index: Int; var ms: Int?; var text: String }
    var track: SearchSong
    var line: Line
    var before: String?
    var after: String?
}

nonisolated struct LinkResult: Codable, Sendable {
    nonisolated struct LinkPlaylist: Codable, Sendable { var id: String; var name: String; var artworkUrl: String? }
    var kind: String
    var track: Track?
    var album: AlbumSummary?
    var playlist: LinkPlaylist?
    var artist: ArtistSummary?
}

nonisolated struct SearchSongsAnswer: Decodable, Sendable { let results: Lenient<SearchItem>; let mixes: [Mix]? }
nonisolated struct SearchAlbumsAnswer: Decodable, Sendable { let results: [SearchAlbum] }
nonisolated struct SearchArtistsAnswer: Decodable, Sendable { let results: [SearchArtist] }
nonisolated struct SearchListsAnswer: Decodable, Sendable { let results: [SearchPlaylistHit] }
nonisolated struct SearchLyricsAnswer: Decodable, Sendable { let results: [LyricsMatchHit] }

/// Search, as the web's page: Browse and Recent searches before typing; then the type chips
/// (All, Songs → Videos, Albums, Artists → Channels, Playlists, Lyrics), a pasted link's result,
/// and All's Top result, Songs, Videos, Mixes, your playlists, Artists, Playlists and Albums.
/// Laid out as Spotify's Search tab: a pinned field under the title avatar, Browse tiles, and
/// a focused page with Recent searches, suggestions and the result list.
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var searchFocused = false
    @State private var type = "all"
    @State private var lib: LibrarySearch?
    @State private var songs: [SearchSong]?
    @State private var mixes: [Mix] = []
    @State private var albums: [SearchAlbum]?
    @State private var artists: [SearchArtist]?
    @State private var playlists: [SearchPlaylistHit]?
    @State private var videos: [SearchSong]?
    @State private var channels: [SearchArtist]?
    @State private var lyrics: [LyricsMatchHit]?
    @State private var link: LinkResult?
    @State private var linkError: String?
    @State private var failed = false
    @State private var recents: [RecentSearch] = []
    @State private var suggestionQueries: [String] = []
    @State private var scrollPosition = ScrollPosition(idType: String.self)

    private var q: String { query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                if !searchFocused {
                    startHeader
                        .padding(.horizontal, Theme.pagePadding)
                        .padding(.top, 8)
                        .padding(.bottom, 18)
                }
                Section {
                    if q.isEmpty {
                        if searchFocused {
                            if !recents.isEmpty {
                                RecentSearchRows(items: recents, onRemove: removeRecent, onClear: clearRecents)
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 0) {
                                BrowseTiles()
                                    .padding(.top, 23)
                                RecentSearchesList(items: recents, onClear: clearRecents, onRemove: removeRecent)
                                    .padding(.top, 26)
                            }
                        }
                    } else {
                        resultsContent
                    }
                } header: {
                    fieldRow
                }
            }
            .padding(.bottom, 80)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Theme.surface.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .scrollPosition($scrollPosition)
        .onChange(of: model.searchScrollTop) { _, _ in
            withAnimation(.easeInOut(duration: 0.25)) { scrollPosition.scrollTo(edge: .top) }
        }
        .task(id: model.libraryVersion) { await loadRecents() }
        .task { suggestionQueries = SearchQueryHistory.load(demo: model.api?.demo != nil) }
        .task(id: "\(q)|\(type)") { await run() }
        .onChange(of: model.searchQuery) { _, s in if let s { query = s; type = "songs"; model.searchQuery = nil } }
        .onAppear { if let s = model.searchQuery { query = s; type = "songs"; model.searchQuery = nil } }
        .accessibilityIdentifier("search")
    }

    // MARK: Header and field

    private var startHeader: some View {
        HStack(spacing: 9) {
            Button { model.showProfile = true } label: {
                ZStack {
                    Circle().fill(Theme.surface3)
                    Image(systemName: "person.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                }
                .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Profile and settings")
            Text("Search").font(.system(size: 24, weight: .bold)).foregroundStyle(Theme.text)
            Spacer()
        }
        .frame(height: 32)
    }

    private var fieldRow: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: searchFocused ? 20 : 8, style: .continuous)
                    .fill(searchFocused ? Color(hex: "#2B2B2B") : Color.white)
                if searchFocused {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color.white.opacity(0.16), lineWidth: 1)
                }
                SearchFieldView(text: $query, focused: $searchFocused, onSubmit: submitSearch)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity)
            .frame(height: searchFocused ? 40 : 48)
            if searchFocused {
                Button { cancelSearch() } label: {
                    Text("Cancel").font(.system(size: 15, weight: .regular)).foregroundStyle(Theme.text)
                        .padding(.horizontal, 10).frame(height: 40)
                        .background(Capsule().fill(Color(hex: "#2B2B2B")))
                        .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, searchFocused ? 8 : 16)
        .padding(.top, 2)
        .background(Theme.surface)
        .animation(.easeOut(duration: 0.18), value: searchFocused)
    }

    private func submitSearch() {
        recordQuery()
    }

    private func cancelSearch() {
        query = ""
        type = "all"
        searchFocused = false
    }

    private func recordQuery() {
        let term = q
        guard !term.isEmpty else { return }
        suggestionQueries = SearchQueryHistory.add(term)
    }

    private var suggestions: [String] {
        let term = q.lowercased()
        guard !term.isEmpty else { return [] }
        return Array(suggestionQueries.filter { s in
            let lower = s.lowercased()
            return lower.hasPrefix(term) && lower != term
        }.prefix(5))
    }

    // MARK: Recents

    private func loadRecents() async {
        guard let api = model.api else { return }
        if api.demo != nil {
            let d = DemoData()
            recents = [RecentSearch(kind: "artist", id: d.artists[1].id, artist: d.artists[1]),
                       RecentSearch(kind: "track", id: d.tracks[4].id, track: d.tracks[4]),
                       RecentSearch(kind: "album", id: d.albums[2].id, album: d.albums[2])]
            return
        }
        if let fetched = try? await api.send("GET", "/api/search/recent?limit=12", as: RecentSearches.self) {
            recents = fetched.items.items
        }
    }

    private func removeRecent(_ r: RecentSearch) {
        recents.removeAll { $0.key == r.key }
        Task { try? await model.api?.call("DELETE", "/api/search/recent/\(r.kind)/\(r.id)") }
    }

    private func clearRecents() {
        recents = []
        suggestionQueries = []
        SearchQueryHistory.clear()
        Task { try? await model.api?.call("DELETE", "/api/search/recent") }
    }

    // MARK: Results

    private var resultsContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !suggestions.isEmpty {
                SearchSuggestions(queries: suggestions) { picked in
                    Haptics.selection()
                    query = picked
                }
            }
            chips
            if Self.looksLikeLink(q) { linkSection }
            if !q.lowercased().hasPrefix("http") {
                switch type {
                case "songs": songList(songs)
                case "videos": songList(videos)
                case "albums": albumList(albums ?? [])
                case "artists": artistList(artists ?? [])
                case "channels": artistList(channels ?? [])
                case "playlists": playlistList(playlists ?? [])
                case "lyrics": lyricsList
                default: allResults
                }
            }
        }
    }

    private static let tabs: [(String, String, String?)] = [("songs", "Songs", "videos"), ("albums", "Albums", nil), ("artists", "Artists", "channels"),
                                                             ("playlists", "Playlists", nil), ("lyrics", "Lyrics", nil)]

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                SearchChip(title: "All", selected: type == "all") { type = "all" }
                ForEach(Self.tabs, id: \.0) { value, text, sub in
                    SearchChip(title: text, selected: type == value) { type = value }
                    if let sub, type == value || type == sub {
                        SearchChip(title: sub == "videos" ? "Videos" : "Channels", selected: type == sub) { type = sub }
                            .transition(.scale(scale: 0.6, anchor: .leading).combined(with: .opacity))
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
            .animation(.snappy, value: type)
        }
    }

    // MARK: Loading

    static func looksLikeLink(_ s: String) -> Bool {
        if s.range(of: #"^https?://\S+$"#, options: [.regularExpression, .caseInsensitive]) != nil { return true }
        return s.wholeMatch(of: /[A-Za-z0-9_-]{11}/) != nil && s.contains(where: { $0.isNumber || $0 == "_" || $0 == "-" }) && s.contains(where: \.isUppercase)
    }

    private func run() async {
        let query = q
        guard !query.isEmpty, let api = model.api else { return }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        failed = false
        if Self.looksLikeLink(query) {
            link = nil; linkError = nil
            do { link = try await api.send("GET", "/api/search/link?url=\(query.queryEscaped)", as: LinkResult.self) }
            catch let e as APIError { if !(e.code == "not_a_link" && !query.lowercased().hasPrefix("http")) { linkError = e.message } }
            catch {}
            if query.lowercased().hasPrefix("http") { return }
        } else { link = nil; linkError = nil }
        let e = query.queryEscaped
        func songsOf(_ r: SearchSongsAnswer?) -> [SearchSong]? { r?.results.items.compactMap { if case .song(let s) = $0 { s } else { nil } } }
        if api.demo != nil {
            let r = try? await api.search(query)
            songs = r?.results.items.compactMap { if case .song(let s) = $0 { s } else { nil } }
            lib = try? await api.librarySearch(query)
            mixes = r?.mixes ?? []
            return
        }
        switch type {
        case "songs": songs = songsOf(try? await api.send("GET", "/api/search?q=\(e)&limit=30", as: SearchSongsAnswer.self))
        case "videos": videos = songsOf(try? await api.send("GET", "/api/search?q=\(e)&limit=30&type=videos&videos=true", as: SearchSongsAnswer.self))
        case "albums": albums = (try? await api.send("GET", "/api/search?q=\(e)&limit=30&type=albums", as: SearchAlbumsAnswer.self))?.results
        case "artists": artists = (try? await api.send("GET", "/api/search?q=\(e)&limit=30&type=artists", as: SearchArtistsAnswer.self))?.results
        case "channels": channels = (try? await api.send("GET", "/api/search?q=\(e)&limit=30&type=channels", as: SearchArtistsAnswer.self))?.results
        case "playlists": playlists = (try? await api.send("GET", "/api/search?q=\(e)&limit=30&type=playlists", as: SearchListsAnswer.self))?.results
        case "lyrics": lyrics = (try? await api.send("GET", "/api/search/lyrics?q=\(e)&limit=20", as: SearchLyricsAnswer.self))?.results ?? []
        default:
            lib = nil; songs = nil; albums = nil; artists = nil; playlists = nil; videos = nil
            async let l = try? api.librarySearch(query)
            async let s = try? api.send("GET", "/api/search?q=\(e)&limit=30", as: SearchSongsAnswer.self)
            async let al = try? api.send("GET", "/api/search?q=\(e)&limit=8&type=albums", as: SearchAlbumsAnswer.self)
            async let ar = try? api.send("GET", "/api/search?q=\(e)&limit=8&type=artists", as: SearchArtistsAnswer.self)
            async let pl = try? api.send("GET", "/api/search?q=\(e)&limit=8&type=playlists", as: SearchListsAnswer.self)
            async let vi = try? api.send("GET", "/api/search?q=\(e)&limit=4&type=videos&videos=true", as: SearchSongsAnswer.self)
            lib = await l
            let sr = await s
            songs = songsOf(sr); mixes = sr?.mixes ?? []
            failed = sr == nil
            albums = (await al)?.results; artists = (await ar)?.results; playlists = (await pl)?.results
            videos = songsOf(await vi)
        }
    }

    // MARK: All

    @ViewBuilder private var allResults: some View {
        let own = (lib?.tracks ?? []).filter { !$0.isUnavailable }
        let ownVideoIds = Set(own.compactMap(\.videoId))
        let ownIds = Set(own.map(\.id))
        let ytSongs = (songs ?? []).filter { !ownVideoIds.contains($0.videoId) && !($0.trackId.map(ownIds.contains) ?? false) }
        if songs == nil && lib == nil && !failed {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
        } else if own.isEmpty && ytSongs.isEmpty && (albums ?? []).isEmpty && (artists ?? []).isEmpty && mixes.isEmpty {
            Text("Nothing found for “\(q)”").font(.system(size: 20, weight: .bold)).padding(Theme.pagePadding)
        } else {
            topResult(own: own, yt: ytSongs)
            if !own.isEmpty || !ytSongs.isEmpty {
                sectionHead("Songs") { type = "songs" }
                ForEach(Array(own.prefix(4).enumerated()), id: \.element.id) { i, t in
                    TrackRow(track: t) {
                        recordQuery()
                        model.player.play(Array(own.prefix(4)), at: i, context: PlayContext(type: "search", id: q), title: nil); model.rememberSearch("track", t.id)
                    }
                }
                ForEach(ytSongs.prefix(max(0, 4 - own.count)), id: \.videoId) { s in
                    SearchSongRow(song: s, onOpen: { recordQuery() })
                }
            }
            if let videos, !videos.isEmpty {
                sectionHead("Videos") { type = "videos" }
                ForEach(videos.prefix(4), id: \.videoId) { s in SearchSongRow(song: s, kind: "Video", onOpen: { recordQuery() }) }
            }
            if !mixes.isEmpty {
                Shelf(title: "Mixes") {
                    ForEach(mixes) { m in
                        Card(title: m.title, subtitle: m.subtitle, artwork: m.artworkUrls.first) { recordQuery(); model.open(.mix(m.id)) }
                            .contextMenu { MenuItemsView(items: model.collectionMenu(.mix(m), title: m.title)) }
                    }
                }
                .padding(.top, 16)
            }
            if let own = lib?.playlists, !own.isEmpty {
                Shelf(title: "Your playlists") {
                    ForEach(own) { p in HomeCard(item: .playlist(p)) }
                }
                .padding(.top, 16)
            }
            if let artists, !artists.isEmpty {
                sectionHead("Artists") { type = "artists" }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(artists, id: \.browseId) { a in
                            Card(title: a.name, subtitle: a.artistKind == "channel" ? "Channel" : "Artist", artwork: a.artworkUrl, round: true) { recordQuery(); model.open(searchArtist: a) }
                                .contextMenu { if let id = a.id { MenuItemsView(items: model.collectionMenu(.artist(id: id, name: a.name), title: a.name)) } }
                        }
                    }
                    .padding(.horizontal, Theme.pagePadding)
                }
            }
            if let playlists, !playlists.isEmpty {
                sectionHead("Playlists") { type = "playlists" }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(playlists, id: \.playlistId) { p in
                            Card(title: p.title, subtitle: p.author ?? (p.itemCount.map { "\($0) songs" } ?? "Playlist"), artwork: p.artworkUrl) { recordQuery(); model.open(.ytPlaylist(p.playlistId)) }
                        }
                    }
                    .padding(.horizontal, Theme.pagePadding)
                }
            }
            if let albums, !albums.isEmpty {
                sectionHead("Albums") { type = "albums" }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(albums, id: \.browseId) { a in
                            Card(title: a.title, subtitle: [a.year.map(String.init), a.artists.map(\.name).joined(separator: ", ")].compactMap { $0 }.joined(separator: " · "),
                                 artwork: a.artworkUrl) { recordQuery(); model.open(searchAlbum: a) }
                        }
                    }
                    .padding(.horizontal, Theme.pagePadding)
                }
            }
        }
    }

    @ViewBuilder private func topResult(own: [Track], yt: [SearchSong]) -> some View {
        let same = { (a: String) in a.compare(q, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        Group {
            if let a = lib?.artists.first(where: { same($0.name) }) {
                topCard(title: a.name, kind: "Artist", artwork: a.artworkUrl, round: true) { recordQuery(); model.open(.artist(a.id)) }
            } else if let a = artists?.first(where: { same($0.name) }) {
                topCard(title: a.name, kind: a.artistKind == "channel" ? "Channel" : "Artist", artwork: a.artworkUrl, round: true) { recordQuery(); model.open(searchArtist: a) }
            } else if let p = lib?.playlists.first(where: { same($0.name) }) {
                topCard(title: p.name, kind: "Playlist", artwork: p.artwork) { recordQuery(); model.open(.playlist(p.id)) }
            } else if let a = lib?.albums.first(where: { same($0.title) }) {
                topCard(title: a.title, kind: "Album · \(a.artistLine)", artwork: a.artworkUrl) { recordQuery(); model.open(.album(a.id)) }
            } else if let t = own.first {
                topCard(title: t.title, kind: "Song · \(t.artistLine)", artwork: t.artworkUrl) {
                    recordQuery()
                    model.player.play([t], at: 0, context: PlayContext(type: "search", id: q), title: nil); model.rememberSearch("track", t.id)
                }
            } else if let s = yt.first {
                topCard(title: s.title, kind: "Song · \(s.artistLine)", artwork: s.artworkUrl) { recordQuery(); model.play(song: s) }
            }
        }
    }

    private func topCard(title: String, kind: String, artwork: String?, round: Bool = false, open: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Top result").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text)
            Button(action: open) {
                VStack(alignment: .leading, spacing: 12) {
                    ArtworkView(path: artwork, size: 92, shape: round ? .circle : .rounded, symbol: round ? "person.fill" : "music.note")
                    Text(title).font(.system(size: 24, weight: .bold)).foregroundStyle(Theme.text).lineLimit(2)
                    Text(kind).font(.system(size: 14, weight: .regular)).foregroundStyle(Theme.text2).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.surface2))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 8)
    }

    private func sectionHead(_ title: String, more: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text)
            Spacer()
            Button("Show all", action: more).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text2)
        }
        .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 6)
    }

    // MARK: One type

    @ViewBuilder private func songList(_ list: [SearchSong]?) -> some View {
        if let list {
            if list.isEmpty {
                Text("No songs found.").font(.system(size: 15)).foregroundStyle(Theme.text2).padding(16)
            }
            ForEach(list, id: \.videoId) { s in
                SearchSongRow(song: s, kind: type == "videos" ? "Video" : "Song", onOpen: { recordQuery() })
            }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
        }
    }

    private func albumList(_ list: [SearchAlbum]) -> some View {
        ForEach(list, id: \.browseId) { a in
            SearchEntityRow(title: a.title, subtitle: [AlbumKind.label(a.kind), a.year.map(String.init), a.artists.map(\.name).joined(separator: ", ")].compactMap { $0 }.joined(separator: " · "),
                            artwork: a.artworkUrl) { recordQuery(); model.open(searchAlbum: a) }
        }
    }

    private func artistList(_ list: [SearchArtist]) -> some View {
        ForEach(list, id: \.browseId) { a in
            SearchEntityRow(title: a.name, subtitle: a.artistKind == "channel" ? "Channel" : "Artist", artwork: a.artworkUrl, round: true, symbol: "person.fill") {
                recordQuery()
                model.open(searchArtist: a)
            }
            .contextMenu { if let id = a.id { MenuItemsView(items: model.collectionMenu(.artist(id: id, name: a.name), title: a.name)) } }
        }
    }

    private func playlistList(_ list: [SearchPlaylistHit]) -> some View {
        ForEach(list, id: \.playlistId) { p in
            SearchEntityRow(title: p.title, subtitle: ["Playlist", p.author, p.itemCount.map { "\($0) songs" }].compactMap { $0 }.joined(separator: " · "),
                            artwork: p.artworkUrl) { recordQuery(); model.open(.ytPlaylist(p.playlistId)) }
        }
    }

    @ViewBuilder private var lyricsList: some View {
        if let lyrics {
            if lyrics.isEmpty {
                Text("No lyrics match “\(q)”.").font(.system(size: 15)).foregroundStyle(Theme.text2).padding(16)
            }
            ForEach(Array(lyrics.enumerated()), id: \.offset) { _, m in
                Button { recordQuery(); model.play(song: m.track) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        ArtworkView(path: m.track.artworkUrl, size: 48, shape: .square)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.track.title).font(.system(size: 16, weight: .regular)).foregroundStyle(Theme.text).lineLimit(1)
                            Text(m.track.artistLine).font(.system(size: 13, weight: .regular)).foregroundStyle(Theme.text2).lineLimit(1)
                            Text("“\(m.line.text)”").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(2)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
        }
    }

    @ViewBuilder private var linkSection: some View {
        if let link {
            VStack(alignment: .leading, spacing: 4) {
                Text("From your link").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text)
                    .padding(.horizontal, 16).padding(.bottom, 4)
                switch link.kind {
                case "track":
                    if let t = link.track {
                        TrackRow(track: t) {
                            recordQuery()
                            model.player.play([t], at: 0, context: PlayContext(type: "search", id: q), title: nil)
                        }
                    }
                case "album":
                    if let a = link.album { SearchEntityRow(title: a.title, subtitle: "Album · \(a.artistLine)", artwork: a.artworkUrl) { recordQuery(); model.open(.album(a.id)) } }
                case "artist":
                    if let a = link.artist { SearchEntityRow(title: a.name, subtitle: "Artist", artwork: a.artworkUrl, round: true, symbol: "person.fill") { recordQuery(); model.open(.artist(a.id)) } }
                case "playlist":
                    if let p = link.playlist { SearchEntityRow(title: p.name, subtitle: "Playlist", artwork: p.artworkUrl) { recordQuery(); model.open(.ytPlaylist(p.id)) } }
                default: EmptyView()
                }
            }
            .padding(.vertical, 8)
        } else if let linkError {
            Text(linkError).font(.system(size: 15)).foregroundStyle(Theme.text2).padding(16)
        }
    }
}

// MARK: - Search field

/// Search history on this phone, for the suggestion rows while typing. The server remembers
/// opened songs, albums and artists (Recent searches), not the words typed to find them.
private enum SearchQueryHistory {
    private static let key = "recentSearchQueries"
    private static let limit = 8
    private static let demo = ["neon tide", "neon lights", "midnight orchard", "glass harbor", "velvet morning"]

    static func load(demo isDemo: Bool) -> [String] {
        let saved = UserDefaults.standard.stringArray(forKey: key) ?? []
        return saved.isEmpty && isDemo ? demo : saved
    }

    static func add(_ raw: String) -> [String] {
        let term = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return UserDefaults.standard.stringArray(forKey: key) ?? [] }
        var saved = UserDefaults.standard.stringArray(forKey: key) ?? []
        saved.removeAll { $0.caseInsensitiveCompare(term) == .orderedSame }
        saved.insert(term, at: 0)
        if saved.count > limit { saved = Array(saved.prefix(limit)) }
        UserDefaults.standard.set(saved, forKey: key)
        return saved
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

/// Spotify's field: white search box under the title, then a dark capsule with Cancel when
/// focused. A UISearchTextField keeps the control exposed as `searchFields` for UI tests.
private struct SearchFieldView: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    var onSubmit: () -> Void

    static let placeholder = "Songs, artists, albums"

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ResonanceSearchField {
        let field = ResonanceSearchField()
        field.delegate = context.coordinator
        field.backgroundColor = .clear
        field.borderStyle = .none
        field.clearButtonMode = .never
        field.returnKeyType = .search
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.accessibilityIdentifier = "searchField"
        field.addTarget(context.coordinator, action: #selector(Coordinator.editingChanged(_:)), for: .editingChanged)
        context.coordinator.field = field

        let icon = UIImageView(image: UIImage(systemName: "magnifyingglass",
                                             withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)))
        icon.tintColor = .black
        icon.contentMode = .center
        icon.frame = CGRect(x: 0, y: 0, width: 22, height: 22)
        context.coordinator.iconView = icon

        let clear = UIButton(type: .custom)
        let clearImage = UIImage(systemName: "xmark.circle.fill",
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular))
        clear.setImage(clearImage, for: .normal)
        clear.tintColor = UIColor(white: 0.667, alpha: 1)
        clear.frame = CGRect(x: 0, y: 0, width: 28, height: 32)
        clear.accessibilityLabel = "Clear text"
        clear.addTarget(context.coordinator, action: #selector(Coordinator.clearTapped), for: .touchUpInside)
        context.coordinator.clearButton = clear
        return field
    }

    func updateUIView(_ field: ResonanceSearchField, context: Context) {
        context.coordinator.parent = self
        field.focusedStyle = focused
        let font = UIFont.systemFont(ofSize: 16, weight: .regular)
        field.font = font
        field.textColor = focused ? .white : .black
        field.tintColor = UIColor(Theme.accent)
        field.attributedPlaceholder = NSAttributedString(string: Self.placeholder, attributes: [
            .font: font,
            .foregroundColor: focused ? UIColor(white: 0.70, alpha: 1) : UIColor.black,
        ])
        field.leftView = focused ? nil : context.coordinator.iconView
        field.leftViewMode = focused ? .never : .always
        field.rightView = context.coordinator.clearButton
        if field.text != text { field.text = text }
        field.rightViewMode = focused && !text.isEmpty ? .always : .never
        field.setNeedsLayout()
        let wantsFocus = focused && !context.coordinator.suppressAutoFocus
        field.wantsFirstResponder = wantsFocus
        if wantsFocus && !field.isFirstResponder {
            _ = field.becomeFirstResponder()
        } else if !focused {
            context.coordinator.suppressAutoFocus = false
            if field.isFirstResponder { _ = field.resignFirstResponder() }
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: SearchFieldView
        weak var field: ResonanceSearchField?
        var iconView: UIImageView?
        var clearButton: UIButton?
        /// After the keyboard's search key, stay on the results page without reopening it.
        var suppressAutoFocus = false

        init(_ parent: SearchFieldView) { self.parent = parent }

        @objc func editingChanged(_ field: UITextField) {
            let value = field.text ?? ""
            if parent.text != value { parent.text = value }
        }

        @objc func clearTapped() {
            field?.text = ""
            if parent.text != "" { parent.text = "" }
            parent.focused = true
            _ = field?.becomeFirstResponder()
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            suppressAutoFocus = false
            if !parent.focused { parent.focused = true }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            suppressAutoFocus = true
            _ = textField.resignFirstResponder()
            parent.onSubmit()
            return true
        }
    }
}

/// UISearchTextField with Spotify's exact text insets: icon and 48 pt leading in the white
/// field, 12 pt leading once focused, and the clear disc tucked 10 pt from the right.
final class ResonanceSearchField: UISearchTextField {
    var focusedStyle = false
    /// If the view is rebuilt while going into the focused page, focus as soon as it is in a window.
    var wantsFirstResponder = false

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if wantsFirstResponder, window != nil, !isFirstResponder {
            _ = becomeFirstResponder()
        }
    }

    override func textRect(forBounds bounds: CGRect) -> CGRect {
        bounds.inset(by: UIEdgeInsets(top: 0, left: focusedStyle ? 12 : 48, bottom: 0, right: 36))
    }

    override func editingRect(forBounds bounds: CGRect) -> CGRect {
        textRect(forBounds: bounds)
    }

    override func placeholderRect(forBounds bounds: CGRect) -> CGRect {
        textRect(forBounds: bounds)
    }

    override func leftViewRect(forBounds bounds: CGRect) -> CGRect {
        CGRect(x: 17, y: (bounds.height - 22) / 2, width: 22, height: 22)
    }

    override func rightViewRect(forBounds bounds: CGRect) -> CGRect {
        CGRect(x: bounds.width - 33, y: (bounds.height - 32) / 2, width: 28, height: 32)
    }
}

// MARK: - Rows and chips

private struct SearchChip: View {
    let title: String
    var selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: { Haptics.selection(); action() }) {
            Text(title).font(.system(size: 14, weight: .medium))
                .foregroundStyle(selected ? Theme.bg : Theme.text)
                .padding(.horizontal, 16).frame(height: 32)
                .background(Capsule().fill(selected ? Theme.text : Theme.surface3))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SearchSuggestions: View {
    let queries: [String]
    let onPick: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(queries, id: \.self) { suggestion in
                Button { onPick(suggestion) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 17, weight: .regular)).foregroundStyle(Theme.text)
                            .frame(width: 30, height: 30)
                        Text(suggestion).font(.system(size: 16, weight: .regular)).foregroundStyle(Theme.text).lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.up.left")
                            .font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.text2)
                            .frame(width: 32, height: 41)
                    }
                    .padding(.leading, 16).padding(.trailing, 10)
                    .frame(height: 41)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Search for \(suggestion)")
            }
        }
        .padding(.top, 2)
    }
}

/// A Spotify result row: 48 pt square cover, title, "Song · artist" with badges, then the
/// ellipsis menu and add/saved circle.
struct SearchSongRow: View {
    @Environment(AppModel.self) private var model
    let song: SearchSong
    var kind = "Song"
    var onOpen: (() -> Void)?
    @State private var resolved: Track?

    private var saved: Bool {
        guard let resolved else { return false }
        return model.isSaved(resolved.id)
    }

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                ArtworkView(path: song.artworkUrl, size: 48, shape: .square)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).font(.system(size: 16, weight: .regular)).foregroundStyle(Theme.text).lineLimit(1)
                    HStack(spacing: 5) {
                        if song.explicit == true { ExplicitBadge() }
                        Text("\(kind) · \(song.artistLine)").font(.system(size: 13, weight: .regular)).foregroundStyle(Theme.text2).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                Haptics.tap()
                onOpen?()
                model.play(song: song)
            }
            HStack(spacing: 9) {
                Menu {
                    MenuItemsView(items: menuItems)
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 18, weight: .regular)).foregroundStyle(Theme.text2)
                        .frame(width: 32, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("More options for \(song.title)")
                Button {
                    Haptics.tap()
                    if let t = resolved { model.sheet = .addTo(t) }
                    else { resolveThen { model.sheet = .addTo($0) } }
                } label: {
                    Group {
                        if saved {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 20))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(Color.black, Theme.accent)
                        } else {
                            Image(systemName: "plus.circle")
                                .font(.system(size: 21, weight: .regular))
                                .foregroundStyle(Theme.text2)
                        }
                    }
                    .frame(width: 32, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add \(song.title) to playlist")
            }
        }
        .padding(.leading, 16).padding(.trailing, 10)
        .frame(minHeight: 64)
        .contentShape(Rectangle())
        .contextMenu {
            MenuItemsView(items: menuItems)
        } preview: {
            SongPreview(track: resolved ?? Track(id: song.trackId ?? song.videoId, title: song.title, artists: song.artists, artworkUrl: song.artworkUrl))
        }
        .task { if let id = song.trackId, resolved == nil { resolved = try? await model.api?.send("GET", "/api/tracks/\(id)", as: Track.self) } }
    }

    private var menuItems: [MenuItem] {
        if let resolved { return model.songMenu(resolved) }
        return [
            MenuItem("Play", icon: "play", run: { model.play(song: song) }),
            MenuItem("Add to playlist", icon: "playlist", run: { resolveThen { model.sheet = .addTo($0) } }),
            MenuItem("Add to queue", icon: "add-to-queue", run: {
                resolveThen { model.player.addToQueue([$0]); model.say("Added to queue") }
            }),
        ]
    }

    private func resolveThen(_ then: @escaping (Track) -> Void) {
        model.attempt("find the song") {
            guard let api = model.api else { return }
            let t = try await api.resolve(videoId: song.videoId)
            resolved = t
            then(t)
        }
    }
}

/// One album, artist or playlist result, 64 pt tall with 48 pt artwork.
private struct SearchEntityRow: View {
    let title: String
    let subtitle: String
    let artwork: String?
    var round = false
    var symbol = "music.note"
    var action: () -> Void

    var body: some View {
        Button(action: { Haptics.tap(); action() }) {
            HStack(spacing: 12) {
                ArtworkView(path: artwork, size: 48, shape: round ? .circle : .square, symbol: symbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 16, weight: .regular)).foregroundStyle(Theme.text).lineLimit(1)
                    Text(subtitle).font(.system(size: 13, weight: .regular)).foregroundStyle(Theme.text2).lineLimit(1)
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Recents

/// Focused, empty Search: the recent searches as Spotify's rows with an x to remove one.
private struct RecentSearchRows: View {
    @Environment(AppModel.self) private var model
    let items: [RecentSearch]
    let onRemove: (RecentSearch) -> Void
    let onClear: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Recent searches").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text)
                .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 3)
            ForEach(items.prefix(12)) { r in row(r) }
            Button { Haptics.tap(); onClear() } label: {
                Text("Clear recent searches").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                    .padding(.horizontal, 16).frame(height: 34)
                    .background(Capsule().fill(Theme.surface))
                    .overlay(Capsule().stroke(Theme.text.opacity(0.35), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16).padding(.top, 14)
        }
    }

    @ViewBuilder private func row(_ r: RecentSearch) -> some View {
        if let t = r.track {
            recentRow(title: t.title, subtitle: "Song · \(t.artistLine)", artwork: t.artworkUrl, round: false, symbol: "music.note",
                      menu: model.songMenu(t), r: r) {
                model.player.play([t], at: 0, context: PlayContext(type: "search", id: t.title), title: nil); model.rememberSearch("track", t.id)
            }
        } else if let a = r.artist {
            recentRow(title: a.name, subtitle: a.kind == "channel" ? "Channel" : "Artist", artwork: a.artworkUrl, round: true, symbol: "person.fill",
                      menu: model.collectionMenu(.artist(id: a.id, name: a.name), title: a.name), r: r) {
                model.open(.artist(a.id))
            }
        } else if let a = r.album {
            recentRow(title: a.title, subtitle: "\(a.kindLabel) · \(a.artistLine)", artwork: a.artworkUrl, round: false, symbol: "music.note",
                      menu: model.collectionMenu(.album(a), title: a.title), r: r) {
                model.open(.album(a.id))
            }
        } else if let p = r.playlist {
            recentRow(title: p.name, subtitle: "Playlist", artwork: p.artwork, round: false, symbol: "music.note",
                      menu: model.collectionMenu(.playlist(p), title: p.name), r: r) {
                model.open(.playlist(p.id))
            }
        }
    }

    private func recentRow(title: String, subtitle: String, artwork: String?, round: Bool, symbol: String,
                           menu: [MenuItem], r: RecentSearch, open: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Button { Haptics.tap(); open() } label: {
                HStack(spacing: 12) {
                    ArtworkView(path: artwork, size: 48, shape: round ? .circle : .rounded, symbol: symbol)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 16, weight: .regular)).foregroundStyle(Theme.text).lineLimit(1)
                        Text(subtitle).font(.system(size: 13, weight: .regular)).foregroundStyle(Theme.text2).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .padding(.leading, 16)
                .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { MenuItemsView(items: menu + [remove(r)]) }
            Button { Haptics.tap(); onRemove(r) } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .regular)).foregroundStyle(Theme.text2)
                    .frame(width: 40, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(title) from recent searches")
        }
        .padding(.trailing, 4)
    }

    private func remove(_ r: RecentSearch) -> MenuItem {
        MenuItem("Remove from recent searches", icon: "close", separatorBefore: true) { onRemove(r) }
    }
}

/// Before typing: Charts and Made for you as Spotify's coloured category tiles, tilted cover
/// art clipped at the corner.
private struct BrowseTiles: View {
    @Environment(AppModel.self) private var model

    private let columns = [GridItem(.flexible(), spacing: 15), GridItem(.flexible(), spacing: 15)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 15) {
            tile("Charts", color: "#1E3264", symbol: "chart.bar.fill",
                 art: [Color(hex: "#F2994A"), Color(hex: "#EB5757")]) { model.open(.charts) }
            tile("Made for you", color: "#8D67AB", symbol: "music.note.list",
                 art: [Color(hex: "#56CCF2"), Color(hex: "#2F80ED")]) { model.open(.madeForYou) }
        }
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Browse")
    }

    private func tile(_ title: String, color: String, symbol: String, art: [Color], action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(hex: color))
                Text(title).font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                    .lineLimit(2).padding(.leading, 10).padding(.top, 9).padding(.trailing, 60)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 67)
            .overlay(alignment: .bottomTrailing) {
                BrowseTileArt(symbol: symbol, colors: art)
                    .rotationEffect(.degrees(20))
                    .offset(x: 28, y: 28)
            }
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct BrowseTileArt: View {
    let symbol: String
    let colors: [Color]

    var body: some View {
        ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: symbol).font(.system(size: 26, weight: .bold)).foregroundStyle(.white.opacity(0.92))
        }
        .frame(width: 72, height: 72)
        .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
        .accessibilityHidden(true)
    }
}

/// What you opened from search lately (shared with every device), as Spotify's cards.
struct RecentSearchesList: View {
    @Environment(AppModel.self) private var model
    let items: [RecentSearch]
    let onClear: () -> Void
    let onRemove: (RecentSearch) -> Void

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 15, alignment: .top)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !items.isEmpty {
                HStack(alignment: .firstTextBaseline) {
                    Text("Recent searches").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text)
                    Spacer()
                    Button("Clear") { Haptics.tap(); onClear() }
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text2)
                }
                .padding(.horizontal, 16)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
                    ForEach(items.prefix(12)) { r in card(r) }
                }
                .padding(.horizontal, 16)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 40)).foregroundStyle(Theme.text2)
                    Text("Search for a song").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text)
                    Text("Anything on YouTube Music. The first play takes about 10 seconds while your server gets it. After that it starts instantly.")
                        .font(.system(size: 14)).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.horizontal, 16).padding(.top, 12)
            }
        }
    }

    @ViewBuilder private func card(_ r: RecentSearch) -> some View {
        if let t = r.track {
            searchCard(title: t.title, subtitle: "Song · \(t.artistLine)", artwork: t.artworkUrl, round: false, symbol: "music.note",
                       menu: model.songMenu(t), r: r) {
                model.player.play([t], at: 0, context: PlayContext(type: "search", id: t.title), title: nil); model.rememberSearch("track", t.id)
            }
        } else if let a = r.artist {
            searchCard(title: a.name, subtitle: a.kind == "channel" ? "Channel" : "Artist", artwork: a.artworkUrl, round: true, symbol: "person.fill",
                       menu: model.collectionMenu(.artist(id: a.id, name: a.name), title: a.name), r: r) {
                model.open(.artist(a.id))
            }
        } else if let a = r.album {
            searchCard(title: a.title, subtitle: "\(a.kindLabel) · \(a.artistLine)", artwork: a.artworkUrl, round: false, symbol: "music.note",
                       menu: model.collectionMenu(.album(a), title: a.title), r: r) {
                model.open(.album(a.id))
            }
        } else if let p = r.playlist {
            searchCard(title: p.name, subtitle: "Playlist", artwork: p.artwork, round: false, symbol: "music.note",
                       menu: model.collectionMenu(.playlist(p), title: p.name), r: r) {
                model.open(.playlist(p.id))
            }
        }
    }

    private func searchCard(title: String, subtitle: String, artwork: String?, round: Bool, symbol: String,
                            menu: [MenuItem], r: RecentSearch, open: @escaping () -> Void) -> some View {
        Button(action: { Haptics.tap(); open() }) {
            VStack(alignment: round ? .center : .leading, spacing: 6) {
                SearchCardArtwork(path: artwork, round: round, symbol: symbol)
                VStack(alignment: round ? .center : .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(round ? 1 : 2)
                        .multilineTextAlignment(round ? .center : .leading)
                    Text(subtitle).font(.system(size: 13, weight: .regular)).foregroundStyle(Theme.text2).lineLimit(1)
                        .multilineTextAlignment(round ? .center : .leading)
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu { MenuItemsView(items: menu + [remove(r)]) }
    }

    private func remove(_ r: RecentSearch) -> MenuItem {
        MenuItem("Remove from recent searches", icon: "close", separatorBefore: true) {
            onRemove(r)
        }
    }
}

private struct SearchCardArtwork: View {
    let path: String?
    var round = false
    var symbol = "music.note"

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    ArtworkView(path: path, size: min(geo.size.width, geo.size.height),
                                shape: round ? .circle : .rounded, symbol: symbol)
                }
            }
    }
}
