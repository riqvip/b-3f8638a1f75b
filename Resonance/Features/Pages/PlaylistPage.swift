import SwiftUI

/// A playlist, as the web's playlist page, laid out like Spotify's: the tinted header with its
/// cover, title, stats and action row, the glass chips (Add, Sort, Select) that float once
/// scrolled up, then the songs (sorted, filtered, reorderable and selectable), with the fading top
/// bar and the pull-down "Find on this page" field.
///
/// A YouTube playlist has this one page whether it is in Your Library or not, as an album has
/// (owner, 2026-12-30): adding or removing it only changes the button.
struct PlaylistPage: View {
    private enum Source: Hashable { case library(String), youtube(String) }
    @State private var source: Source
    /// The list this page's songs were started as before it was added or removed.
    @State private var earlier: PlayContext?
    @State private var opened = false
    @Environment(\.openURL) private var openURL

    init(id: String) { _source = State(initialValue: .library(id)) }
    init(youtube: String) { _source = State(initialValue: .youtube(youtube)) }

    private var id: String {
        switch source {
        case .library(let id): id
        case .youtube(let id): "yt:\(id)"
        }
    }
    private var unsaved: Bool { if case .youtube = source { true } else { false } }
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var playlist: Playlist?
    @State private var failed = false
    @State private var listModel = CollectionListModel()
    @State private var sort: ListSort?
    @AppStorage("compact.playlist") private var compactRows = false
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var finding = false
    @State private var scroll = PageScroll(topOffset: CollectionStyle.findRowHeight, findOffset: CollectionStyle.findRowHeight)
    @State private var positioned = false
    @State private var selectionSheet: PresentedActionSheet?

    private var listKey: String { "playlist:\(id)" }
    private var isCompact: Bool {
        model.preferences.isCompact(list: listKey, fallback: compactRows)
    }
    private var summary: PlaylistSummary? { model.library.playlist(id) }
    private var sorts: [(String, String)] {
        [("custom", "Custom order"), ("title", "Title"), ("artist", "Artist"), ("album", "Album"),
         ("added", "Recently added"), ("released", "Release date"), ("duration", "Duration"), ("plays", "Plays"),
         ("time", "Listening time"), ("first", "First listened"), ("views", "Views")]
            // YouTube doesn't say when a song was added.
            .filter { !unsaved || $0.0 != "added" }
    }
    private var sortLabel: String { sorts.first { $0.0 == (sort?.key ?? "custom") }?.1 ?? "Custom order" }

    var body: some View {
        Group {
            if let playlist, let result = listModel.result {
                ScrollViewReader { proxy in
                    GeometryReader { geo in content(playlist, result: result, width: geo.size.width, proxy: proxy) }
                }
            } else if failed {
                ContentUnavailableView {
                    Label("This playlist couldn’t be loaded.", systemImage: "music.note.list")
                } actions: {
                    Button("Try again") { failed = false; Task { await load() } }.buttonStyle(.glass)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(CollectionStyle.bg)
        .overlay(alignment: .topLeading) { if playlist == nil || listModel.result == nil { LoadingBackButton() } }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .task(id: "\(id)-\(model.libraryVersion)") { await load() }
        .onChange(of: model.libraryVersion) { _, _ in rebuild() }
        .onAppear { sort = model.listViews.sort(listKey) }
        // Another device chose a sort, or the saved ones came in after the page opened.
        .onChange(of: model.listViews.sort(listKey)) { _, s in if sort != s { sort = s } }
        .onChange(of: sort) { _, s in
            // Showing the saved sort isn't choosing it.
            if !unsaved, s != model.listViews.sort(listKey) { model.listViews.set(listKey, s, api: model.api) }
            rebuild()
        }
        .sheet(isPresented: $finding) { PlaylistFinder(playlistId: id).sheetDialogs() }
        .actionSheet($selectionSheet)
        .accessibilityIdentifier("playlistPage")
    }

    private func load() async {
        guard let api = model.api else { return }
        if case .youtube(let youtube) = source { return await loadUnsaved(youtube, api) }
        if playlist == nil, let cached: Playlist = await api.cachedAsync("/api/playlists/\(id)") {
            guard !Task.isCancelled else { return }
            playlist = cached
            rebuild()
        }
        do {
            let fresh = try await api.playlist(id)
            guard !Task.isCancelled else { return }
            playlist = fresh
            rebuild()
        } catch {
            guard !Task.isCancelled else { return }
            if playlist == nil { failed = true } else { rebuild() }
        }
    }

    private func loadUnsaved(_ youtube: String, _ api: API) async {
        let first = !opened
        opened = true
        // Opened from search or an artist, but it is in the library: then it is that one.
        if first, let own = model.library.playlists.first(where: { $0.origin?.playlistId == youtube }) {
            source = .library(own.id)
            return
        }
        if playlist == nil, let cached: YtPlaylist = await api.cachedAsync("/api/yt/playlists/\(youtube.queryEscaped)") {
            guard !Task.isCancelled else { return }
            playlist = cached.asPlaylist
            rebuild()
        }
        do {
            let fresh = try await api.ytPlaylist(youtube)
            guard !Task.isCancelled else { return }
            if first, let own = fresh.followedId, model.library.tree == nil || model.library.playlist(own) != nil {
                source = .library(own)
                return
            }
            playlist = fresh.asPlaylist
            rebuild()
        } catch {
            guard !Task.isCancelled else { return }
            if playlist == nil { failed = true }
        }
    }

    /// Adds a playlist from YouTube to Your Library; its ID there.
    @discardableResult
    private func follow() async -> String? {
        guard case .youtube(let youtube) = source, let api = model.api else { return nil }
        do {
            let added = try await api.send("POST", "/api/yt/playlists/\(youtube.queryEscaped)/follow", as: PlaylistSummary.self)
            await model.library.refreshTree(api)
            earlier = PlayContext(type: "yt_playlist", id: youtube)
            source = .library(added.id)
            model.libraryVersion += 1
            model.say("Added to Your Library")
            return added.id
        } catch {
            model.say("Couldn’t update Your Library. Please try again.")
            return nil
        }
    }

    /// Taken out of the library: one from YouTube stays on screen, any other page has nothing to show.
    private func removed(origin: PlaylistOrigin?) {
        guard let origin else { return model.goBack() }
        earlier = PlayContext(type: "playlist", id: id)
        opened = true
        source = .youtube(origin.playlistId)
    }

    /// Edits made offline show at once; they sync when the server is back.
    private func baseRows(_ p: Playlist) -> [SongRowItem] {
        let removed = model.edits.pendingRemovals(id)
        var all = p.items.compactMap { item in
            item.track.map { SongRowItem(key: item.id, track: $0, addedAt: item.addedAt) }
        }
        if !removed.isEmpty { all.removeAll { removed.contains($0.key) } }
        all += model.edits.pendingAdds(id).enumerated().map { SongRowItem(key: "pending-\($0.offset)", track: $0.element) }
        return all
    }

    private func rebuild() {
        guard let p = playlist else { return }
        listModel.update(all: baseRows(p), sort: sort, playFromShown: false)
    }

    private func content(_ p: Playlist, result: CollectionListResult, width: CGFloat, proxy: ScrollViewProxy) -> some View {
        let readOnly = p.readOnly == true
        let context: PlayContext = if case .youtube(let youtube) = source { PlayContext(type: "yt_playlist", id: youtube) } else { PlayContext(type: "playlist", id: id) }
        let spotify = p.spotifySync ?? summary?.spotifySync
        let origin = p.origin ?? summary?.origin
        let total = p.durationMs ?? result.durationMs
        let cover = summary?.coverUrl ?? p.coverUrl ?? p.artwork
        let tintHex: String? = (cover != nil ? (summary?.coverColor ?? p.coverColor) : nil) ?? result.firstArtworkColor
        let tint = CollectionStyle.tint(tintHex)
        let coverSide = CollectionStyle.coverSide(width)
        let headerSubtitle = readOnly ? "Playlist · From YouTube" : (spotify != nil ? "Playlist · Synced with Spotify" : "Playlist")
        let youtube = origin.map { PlayContext(type: "yt_playlist", id: $0.playlistId) }
        let now = model.shown.context
        let lists: [PlayContext] = [context, earlier, youtube].compactMap { $0 }
        let here = now.map { lists.contains($0) } ?? false
        let playing = here && model.shown.playing
        let play: () -> Void = {
            if here { Playback(model: model).toggle() }
            else { model.player.play(result.songs, at: nil, context: context, title: p.name) }
        }
        let findBinding = Binding(get: { listModel.find }, set: { listModel.setFind($0) })
        let reorder: ((IndexSet, Int) -> Void)? = readOnly || sort != nil || result.isFiltered ? nil : { from, to in
            move(from, to, shown: result.shown, name: p.name)
        }
        return ZStack(alignment: .top) {
            CollectionStyle.bg.ignoresSafeArea()
            PageTintLayer(tint: tint, scroll: scroll)
            List(selection: $selected) {
                CollectionFindRow(scroll: scroll, text: findBinding, onCancel: {
                    listModel.clearFind()
                    withAnimation(.easeInOut(duration: 0.24)) { proxy.scrollTo("collectionHeader", anchor: .top) }
                })
                .id("collectionTop")
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .selectionDisabled()

                header(p, result: result, readOnly: readOnly, total: total, spotify: spotify, origin: origin,
                       cover: cover, coverSide: coverSide, headerSubtitle: headerSubtitle, playing: playing, onPlay: play)
                    .trackCollectionHeader(scroll, cover: coverSide)
                    .id("collectionHeader")
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .selectionDisabled()

                if !result.all.isEmpty {
                    CollectionChipsRow(scroll: scroll) { chipsItems(readOnly: readOnly) }
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .selectionDisabled()
                }

                if result.all.isEmpty && !readOnly {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Let’s find something for your playlist").font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.text)
                        Button { finding = true } label: {
                            Label("Find songs", systemImage: "magnifyingglass")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(Theme.bg)
                                .padding(.horizontal, 20).frame(height: 36)
                                .background(Capsule().fill(Theme.text))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16).padding(.top, 8)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear).listRowSeparator(.hidden).selectionDisabled()
                } else if !result.all.isEmpty && result.shown.isEmpty {
                    Text("No songs match “\(result.needle)”.")
                        .font(.system(size: 15)).foregroundStyle(Theme.text2)
                        .padding(.horizontal, 16).padding(.top, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear).listRowSeparator(.hidden).selectionDisabled()
                }
                ForEach(result.shown) { row in
                    let i = result.playIndex[row.key] ?? 0
                    TrackRow(track: row.track, showArtwork: !isCompact,
                             menu: SongMenuTarget(track: row.track, playlistId: readOnly ? nil : id,
                                                   playlistItemId: readOnly || row.key.hasPrefix("pending-") ? nil : row.key,
                                                   continueFrom: { model.player.continueFrom(result.songs, at: i, context: context, title: p.name) })) {
                        model.player.play(result.songs, at: i, context: context, title: p.name)
                    }
                    .removable(readOnly || row.key.hasPrefix("pending-") ? nil : { remove([row.key], all: result.all, name: p.name) })
                    .tag(row.key)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
                // Only with its handles: otherwise the list takes the hold that opens a song's menu.
                .onMove(perform: selecting ? reorder : nil)
                Group {
                    if result.all.isEmpty { Color.clear.frame(height: 32) } else { ListEndStats(result: result, durationMs: total) }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear).listRowSeparator(.hidden).selectionDisabled()
            }
            .opacity(positioned ? 1 : 0)
            .allowsHitTesting(positioned)
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .environment(\.editMode, .constant(selecting ? .active : .inactive))
            // The picked songs' circles: iOS draws its white check on the tint, which is white elsewhere.
            .tint(Theme.accent)
            .trackCollectionScroll(scroll)
            .onScrollPhaseChange { _, phase in snapFind(phase, proxy: proxy) }
            .onAppear { showAtLanding(proxy) }
            .refreshable { await load() }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if selecting { selectionBar(p, readOnly: readOnly, result: result) }
            }
            CollectionTopBar(title: p.name, tint: tint, scroll: scroll,
                             playing: playing,
                             playEnabled: !result.songs.isEmpty,
                             onPlay: play,
                             selecting: selecting,
                             onDoneSelecting: { withAnimation { selecting = false; selected = [] } },
                             onBack: { dismiss() })
            if !result.all.isEmpty {
                PinnedChipsOverlay(scroll: scroll) { chipsItems(readOnly: readOnly) }
            }
            if !result.shown.isEmpty, !selecting {
                // The find row, the header and the chips come before the first song.
                ListScrollBar(scroll: scroll, label: { ListScrubLabel.label(sort: sort?.key, row: result.shown[$0]) },
                              leading: 3, count: result.shown.count)
            }
        }
    }

    /// Stays hidden above the header until the list has been scrolled to its landing anchor.
    private func showAtLanding(_ proxy: ScrollViewProxy) {
        guard !positioned else { return }
        DispatchQueue.main.async {
            proxy.scrollTo("collectionHeader", anchor: .top)
            positioned = true
            DispatchQueue.main.async { proxy.scrollTo("collectionHeader", anchor: .top) }
        }
    }

    /// Settles the hidden Find field open or closed by the halfway point when scrolling stops.
    private func snapFind(_ phase: ScrollPhase, proxy: ScrollViewProxy) {
        guard phase == .idle, positioned, scroll.findOffset > 0 else { return }
        let hidden = scroll.findOffset
        let offset = scroll.offset
        guard offset > 0.5, offset < hidden - 0.5 else { return }
        let open = offset < hidden / 2
        withAnimation(.easeInOut(duration: 0.24)) {
            proxy.scrollTo(open ? "collectionTop" : "collectionHeader", anchor: .top)
        }
    }

    private func header(_ p: Playlist, result: CollectionListResult, readOnly: Bool, total: Int,
                        spotify: PlaylistSpotifySync?, origin: PlaylistOrigin?, cover: String?, coverSide: CGFloat,
                        headerSubtitle: String, playing: Bool, onPlay: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { if !readOnly { model.sheet = .editPlaylist(id) } } label: {
                ArtworkView(path: cover, size: coverSide, shape: .rounded, symbol: "music.note.list")
                    .clipShape(RoundedRectangle(cornerRadius: CollectionStyle.coverCorner, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(readOnly ? "\(p.name) cover" : "Edit \(p.name)")
            .padding(.top, 16)
            VStack(alignment: .leading, spacing: 0) {
                Button { if !readOnly { model.sheet = .editPlaylist(id) } } label: {
                    Text(p.name).font(.system(size: 24, weight: .bold)).foregroundStyle(Theme.text)
                        .multilineTextAlignment(.leading).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 14)
                if let d = p.description, !d.isEmpty {
                    Text(d).font(.system(size: 13)).foregroundStyle(Theme.text2).lineSpacing(2)
                        .padding(.top, 8)
                }
                if origin != nil {
                    ownerRow(origin: origin)
                        .padding(.top, 12)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(Format.songsAndLength(result.all.count, ms: total)).font(.system(size: 13)).foregroundStyle(Theme.text2)
                    if let spotify {
                        Text("Synced with Spotify · \(Format.relative(spotify.syncedAt))").font(.system(size: 13)).foregroundStyle(Theme.text2)
                    }
                    if let hidden = spotify?.hiddenCount, hidden > 0 {
                        HStack(spacing: 6) {
                            Text("\(hidden) hidden, still on Spotify")
                            Button("Show again") { spotifyAction("/api/playlists/\(id)/spotify/show-again", done: "Hidden songs are back") }
                                .font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text)
                        }
                        .font(.system(size: 13)).foregroundStyle(Theme.text2)
                    }
                }
                .padding(.top, 12)
            }
            .padding(.horizontal, 16)
            PageActionRow(playing: playing, playEnabled: !result.songs.isEmpty, onPlay: onPlay) {
                if unsaved {
                    SaveToggle(saved: false, label: "Add to Your Library") { Task { await follow() } }
                        .frame(width: 40, height: 44)
                } else if readOnly, let s = summary {
                    SaveToggle(saved: true, label: "Remove from Your Library") { model.deletePlaylist(s) { removed(origin: origin) } }
                        .frame(width: 40, height: 44)
                }
                // Only what's in the library can be kept on the phone, so it's added first.
                PageDownloadButton(kind: "playlist", id: unsaved ? nil : id, title: p.name, add: unsaved ? { await follow() } : nil)
                SheetMenuButton(header: ActionSheetHeader(artwork: cover, title: p.name, subtitle: headerSubtitle),
                                items: {
                                    if case .youtube(let youtube) = source {
                                        return model.unsavedPlaylistMenu(youtube, title: p.name, artwork: cover, songs: result.songs) { Task { await follow() } }
                                    }
                                    return model.collectionMenu(.playlist(summary ?? PlaylistSummary(id: id, name: p.name, readOnly: p.readOnly)),
                                                         title: p.name, songs: result.songs, edit: pageEdits(p, readOnly: readOnly),
                                                         onDeleted: { removed(origin: origin) })
                                },
                                label: "More options for \(p.name)")
            }
            .padding(.top, 10)
        }
    }

    /// Only YouTube playlists carry an owner line; the single-user app has no "You" line.
    private func ownerRow(origin: PlaylistOrigin?) -> some View {
        HStack(spacing: 10) {
            OwnerAvatar()
            if let origin {
                Text(origin.author ?? "YouTube")
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                Button {
                    Haptics.tap()
                    if let url = YtPlaylist.address(origin.playlistId) { openURL(url) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.rectangle").font(.system(size: 13, weight: .semibold))
                        Text("From YouTube").font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 12).frame(height: 30)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private func chipsItems(readOnly: Bool) -> some View {
        if !readOnly {
            GlassChip(title: "Add", systemImage: "plus") { finding = true }
        }
        sortMenu
        // Done sits at the top right while selecting.
        if !selecting {
            GlassChip(title: "Select", systemImage: "checklist") {
                withAnimation { selecting = true; selected = [] }
            }
        }
    }

    private var sortMenu: some View {
        Menu {
            Section("Sort by") {
                ForEach(sorts, id: \.0) { key, label in
                    Button {
                        Haptics.selection()
                        if key == "custom" { sort = nil }
                        else if sort?.key == key { sort = ListSort(key: key, dir: sort?.dir == "asc" ? "desc" : "asc") }
                        else { sort = .first(key) }
                    } label: {
                        let on = key == "custom" ? sort == nil : sort?.key == key
                        if on {
                            Label(label, systemImage: key == "custom" ? "checkmark" : (sort?.dir == "asc" ? "arrow.up" : "arrow.down"))
                        } else {
                            Text(label)
                        }
                    }
                }
            }
            Section("View as") {
                Picker("View as", selection: Binding(
                    get: { isCompact },
                    set: { on in
                        compactRows = on
                        model.preferences.setCompact(list: listKey, compact: on, sort: sort)
                    }
                )) {
                    Label("List", systemImage: "list.bullet").tag(false)
                    Label("Compact", systemImage: "list.dash").tag(true)
                }
            }
        } label: {
            GlassChipLabel(title: sortLabel, systemImage: "arrow.up.arrow.down")
        }
        .accessibilityLabel("Sort")
    }

    private func selectionBar(_ p: Playlist, readOnly: Bool, result: CollectionListResult) -> some View {
        let picked = result.shown.filter { selected.contains($0.key) }
        return VStack(spacing: 0) {
            Rectangle().fill(Theme.text.opacity(0.08)).frame(height: 0.5)
            HStack(spacing: 16) {
                Button {
                    Haptics.tap()
                    guard let first = picked.first?.track else { return }
                    let items = model.songMenu(first, SongMenuOptions(
                        extra: readOnly ? [] : [MenuItem("Remove from this playlist", icon: "trash", danger: true) {
                            remove(picked.map(\.key), all: result.all, name: p.name)
                            selecting = false
                        }],
                        selection: picked.map(\.track), playlistId: unsaved ? nil : id))
                    selectionSheet = PresentedActionSheet(header: ActionSheetHeader(artwork: first.artworkUrl, title: "\(picked.count) selected", subtitle: nil),
                                                           items: items)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "ellipsis.circle").font(.system(size: 20))
                        Text("\(picked.count) selected").font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(Theme.text)
                    .frame(height: 44)
                }
                .buttonStyle(.plain)
                .disabled(picked.isEmpty)
                Spacer()
                if !readOnly {
                    Button(role: .destructive) {
                        remove(picked.map(\.key), all: result.all, name: p.name)
                        selecting = false
                    } label: {
                        Label("Remove", systemImage: "trash")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.danger)
                    }
                    .buttonStyle(.plain)
                    .disabled(picked.isEmpty)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 56)
        }
        .background(Theme.surface)
    }

    /// The page's own Edit ▸ items (web playlist page `openMore`).
    private func pageEdits(_ p: Playlist, readOnly: Bool) -> [MenuItem] {
        guard !readOnly else { return [] }
        var items: [MenuItem] = []
        if let spotify = p.spotifySync ?? summary?.spotifySync {
            if spotify.ownerName == true {
                items.append(MenuItem("Use Spotify’s name", icon: "retry", editGroup: .details) {
                    spotifyAction("/api/playlists/\(id)/spotify/reset-name", done: "The name follows Spotify again")
                })
            }
            if spotify.ownerDescription == true {
                items.append(MenuItem("Use Spotify’s description", icon: "retry", editGroup: .details) {
                    spotifyAction("/api/playlists/\(id)/spotify/reset-description", done: "The description follows Spotify again")
                })
            }
            items.append(MenuItem("Stop syncing with Spotify", icon: "close", editGroup: .sources) {
                Task {
                    guard await model.dialogs.confirm(title: "Stop syncing with Spotify?",
                        message: "It becomes an ordinary playlist you can edit. Changes on Spotify won’t show up here any more, and songs you hid stay removed. You can sync it again from Settings → Spotify.",
                        confirmLabel: "Stop syncing") else { return }
                    spotifyAction("/api/playlists/\(id)/spotify/stop", done: "Stopped syncing with Spotify")
                }
            })
        }
        let dupes = duplicates(p)
        if !dupes.isEmpty {
            items.append(MenuItem("Remove duplicates (\(dupes.count))", icon: "copy", editGroup: .content) { removeDuplicates(p, dupes) })
        }
        return items
    }

    /// Later copies of a song already in the playlist; the copy added first stays.
    private func duplicates(_ p: Playlist) -> [PlaylistItem] {
        var seen = Set<String>()
        return p.items.filter { item in
            guard let t = item.track else { return false }
            return !seen.insert(t.id).inserted
        }
    }

    private func removeDuplicates(_ p: Playlist, _ extra: [PlaylistItem]) {
        let titles = Array(Set(extra.compactMap { $0.track?.title })).sorted()
        let named = titles.count <= 4 ? titles.map { "“\($0)”" }.joined(separator: ", ")
            : titles.prefix(3).map { "“\($0)”" }.joined(separator: ", ") + " and \(titles.count - 3) more"
        Task {
            guard await model.dialogs.confirm(title: "Remove \(extra.count) \(extra.count == 1 ? "duplicate" : "duplicates")?",
                message: "\(named) \(titles.count == 1 ? "is" : "are") in \(p.name) more than once. The copy added first stays.",
                confirmLabel: "Remove") else { return }
            remove(extra.map(\.id), all: baseRows(p), name: p.name)
        }
    }

    /// Removes songs with Undo, which puts each back where it was (web `remove` / `undoRemove`).
    private func remove(_ keys: [String], all: [SongRowItem], name: String) {
        // Added without a connection a moment ago: they are taken out of what waits to be sent.
        let waiting = Set(keys.compactMap { $0.hasPrefix("pending-") ? Int($0.dropFirst(8)) : nil })
        if !waiting.isEmpty {
            model.edits.dropPendingAdds(id, waiting)
            rebuild()
        }
        let keys = keys.filter { !$0.hasPrefix("pending-") }
        guard !keys.isEmpty else { return }
        // The server counts every entry of the playlist, also the ones without a song to play.
        let places = Dictionary((playlist?.items ?? []).enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        let restore: [[String: JSONValue]] = all.compactMap { row in
            guard keys.contains(row.key), let position = places[row.key] else { return nil }
            var item: [String: JSONValue] = ["track_id": .string(row.track.id), "position": .number(Double(position))]
            if let added = row.addedAt { item["added_at"] = .string(added) }
            return item
        }
        let op = UUIDv7.make()
        model.library.dropMembers(Set(keys))
        Task {
            do {
                let edit = Edits.removeFromPlaylist(id, itemIds: keys, label: "Removed \(keys.count == 1 ? "a song" : "\(keys.count) songs") from \(name)")
                _ = try await model.edits.run(edit)
                model.libraryVersion += 1
                model.offer = AppModel.Offer(title: keys.count == 1 ? "Removed from \(name)" : "Removed \(keys.count) songs from \(name)", label: "Undo") {
                    model.attempt("put the songs back") {
                        // Not sent yet: then it never happened.
                        if model.edits.withdraw(edit.id) {
                            model.libraryVersion += 1
                            return
                        }
                        guard let api = model.api else { return }
                        struct Body: Encodable { let items: [[String: JSONValue]]; let clientOpId: String }
                        try await api.call("POST", "/api/playlists/\(id)/items/restore", body: Body(items: restore, clientOpId: op))
                        model.libraryVersion += 1
                        model.say(restore.count == 1 ? "Song restored" : "\(restore.count) songs restored")
                    }
                }
            } catch {
                model.say("Couldn’t remove the songs. Please try again.")
                model.libraryVersion += 1
            }
        }
    }

    private func move(_ from: IndexSet, _ to: Int, shown: [SongRowItem], name: String) {
        let moving = from.map { shown[$0].key }
        let before = to < shown.count ? shown[to].key : nil
        guard let p = playlist else { return }
        var items = p.items
        let picked = items.filter { moving.contains($0.id) }
        items.removeAll { moving.contains($0.id) }
        let at = before.flatMap { b in items.firstIndex { $0.id == b } } ?? items.count
        items.insert(contentsOf: picked, at: at)
        playlist?.items = items
        rebuild()
        model.perform(Edits.moveInPlaylist(id, itemIds: moving, before: before, label: "Moved songs in \(name)"), done: nil)
    }

    private func spotifyAction(_ path: String, done: String) {
        model.attempt("change that") {
            try await model.api?.call("POST", path)
            model.libraryVersion += 1
            if let api = model.api { await model.library.refreshTree(api) }
            model.say(done)
        }
    }
}
