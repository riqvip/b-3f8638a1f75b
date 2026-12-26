import SwiftUI

/// Liked Songs, as the web's page, laid out like Spotify's playlist pages: tinted header,
/// cover, title, stats, action row, floating glass chips, then the songs with swipe to remove
/// and Select for several songs at once.
struct LikedPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var items: [LikedTrack]?
    @State private var listModel = CollectionListModel()
    @State private var sort: ListSort?
    @AppStorage("compact.liked") private var compactRows = false
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var error: Error?
    @State private var scroll = PageScroll(topOffset: CollectionStyle.findRowHeight, findOffset: CollectionStyle.findRowHeight)
    @State private var positioned = false
    @State private var selectionSheet: PresentedActionSheet?
    private var isCompact: Bool {
        model.preferences.isCompact(list: "liked", fallback: compactRows)
    }

    private var sorts: [(String, String)] {
        [("custom", "Recently added"), ("title", "Title"), ("artist", "Artist"), ("album", "Album"),
         ("released", "Release date"), ("duration", "Duration"), ("plays", "Plays"),
         ("time", "Listening time"), ("first", "First listened"), ("views", "Views")]
    }
    private var sortLabel: String { sorts.first { $0.0 == (sort?.key ?? "custom") }?.1 ?? "Recently added" }

    var body: some View {
        Group {
            if let items, let result = listModel.result {
                ScrollViewReader { proxy in
                    GeometryReader { geo in content(items, result: result, width: geo.size.width, proxy: proxy) }
                }
            } else if let error {
                ErrorView(error: error) { if let api = model.api { await load(api) } }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(CollectionStyle.bg)
        .overlay(alignment: .topLeading) { if items == nil || listModel.result == nil { LoadingBackButton() } }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .task(id: [model.libraryVersion, model.likesVersion]) {
            guard let api = model.api else { return }
            if items == nil, let cached = await api.cachedLikedTracks() {
                guard !Task.isCancelled else { return }
                items = cached
                rebuild()
            }
            await load(api)
        }
        .onChange(of: model.libraryVersion) { _, _ in rebuild() }
        .onAppear { sort = model.listViews.sort("liked") }
        // Another device chose a sort, or the saved ones came in after the page opened.
        .onChange(of: model.listViews.sort("liked")) { _, s in if sort != s { sort = s } }
        .onChange(of: sort) { _, s in
            // Showing the saved sort isn't choosing it.
            if s != model.listViews.sort("liked") { model.listViews.set("liked", s, api: model.api) }
            rebuild()
        }
        .actionSheet($selectionSheet)
        .accessibilityIdentifier("likedPage")
    }

    private func load(_ api: API) async {
        do {
            let fresh = try await api.likedTracks()
            guard !Task.isCancelled else { return }
            items = fresh
            error = nil
            rebuild()
        } catch is CancellationError {} catch {
            // Failing isn't the same as having no liked songs.
            if items == nil { self.error = error }
        }
    }

    private func rebuild() {
        guard let items else { return }
        let all = items.map { SongRowItem(key: $0.track.id, track: $0.track, addedAt: $0.likedAt) }
        listModel.update(all: all, sort: sort, playFromShown: true)
    }

    private func content(_ liked: [LikedTrack], result: CollectionListResult, width: CGFloat, proxy: ScrollViewProxy) -> some View {
        let context = PlayContext(type: "liked")
        let tint = CollectionStyle.tint("#4b3bdb")
        let coverSide = CollectionStyle.coverSide(width)
        let playing = Playback(model: model).isPlaying(context)
        let play: () -> Void = {
            if Playback(model: model).context == context { Playback(model: model).toggle() }
            else { model.player.play(result.songs, at: nil, context: context, title: "Liked Songs") }
        }
        let findBinding = Binding(get: { listModel.find }, set: { listModel.setFind($0) })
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

                header(result: result, context: context, coverSide: coverSide)
                    .trackCollectionHeader(scroll, cover: coverSide)
                    .id("collectionHeader")
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .selectionDisabled()

                if !result.all.isEmpty {
                    CollectionChipsRow(scroll: scroll) { chipsItems }
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .selectionDisabled()
                }

                if result.all.isEmpty {
                    Text("Songs you like will appear here. Save songs by tapping the plus icon.")
                        .font(.system(size: 15)).foregroundStyle(Theme.text2)
                        .padding(.horizontal, 16).padding(.top, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear).listRowSeparator(.hidden).selectionDisabled()
                } else if result.shown.isEmpty {
                    Text("No songs match “\(result.needle)”.")
                        .font(.system(size: 15)).foregroundStyle(Theme.text2)
                        .padding(.horizontal, 16).padding(.top, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear).listRowSeparator(.hidden).selectionDisabled()
                }
                ForEach(result.shown) { row in
                    let i = result.playIndex[row.key] ?? 0
                    TrackRow(track: row.track, showArtwork: !isCompact, menu: SongMenuTarget(track: row.track, continueFrom: {
                        model.player.continueFrom(result.songs, at: i, context: context, title: "Liked Songs")
                    })) {
                        model.player.play(result.songs, at: i, context: context, title: "Liked Songs")
                    }
                    .removable { model.setLiked(row.track.id, false, title: row.track.title) }
                    .tag(row.key)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
                Group {
                    if result.all.isEmpty { Color.clear.frame(height: 32) } else { ListEndStats(result: result, durationMs: result.durationMs) }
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
            .refreshable {
                if let fresh = try? await model.api?.likedTracks() {
                    items = fresh
                    rebuild()
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if selecting { selectionBar(result: result) }
            }
            CollectionTopBar(title: "Liked Songs", tint: tint, scroll: scroll,
                             playing: playing,
                             playEnabled: !result.songs.isEmpty,
                             onPlay: play,
                             selecting: selecting,
                             onDoneSelecting: { withAnimation { selecting = false; selected = [] } },
                             onBack: { dismiss() })
            if !result.all.isEmpty {
                PinnedChipsOverlay(scroll: scroll) { chipsItems }
            }
            if !result.shown.isEmpty, !selecting {
                // The find row, the header and the chips come before the first song.
                ListScrollBar(scroll: scroll, label: { ListScrubLabel.label(sort: sort?.key, row: result.shown[$0]) },
                              leading: 3, count: result.shown.count)
            }
        }
    }

    private func showAtLanding(_ proxy: ScrollViewProxy) {
        guard !positioned else { return }
        DispatchQueue.main.async {
            proxy.scrollTo("collectionHeader", anchor: .top)
            positioned = true
            DispatchQueue.main.async { proxy.scrollTo("collectionHeader", anchor: .top) }
        }
    }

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

    private func header(result: CollectionListResult, context: PlayContext, coverSide: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            LikedCover(size: coverSide)
                .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
                .frame(maxWidth: .infinity)
                .padding(.top, 16)
            VStack(alignment: .leading, spacing: 0) {
                Text("Liked Songs").font(.system(size: 24, weight: .bold)).foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 14)
                VStack(alignment: .leading, spacing: 4) {
                    Text(Format.songsAndLength(result.all.count, ms: result.durationMs))
                        .font(.system(size: 13)).foregroundStyle(Theme.text2)
                }
                .padding(.top, 12)
            }
            .padding(.horizontal, 16)
            PageActionRow(playing: Playback(model: model).isPlaying(context),
                          playEnabled: !result.songs.isEmpty,
                          onPlay: {
                              if Playback(model: model).context == context { Playback(model: model).toggle() }
                              else { model.player.play(result.songs, at: nil, context: context, title: "Liked Songs") }
                          }) {
                PageDownloadButton(kind: "liked", id: nil, title: "Liked Songs")
                SheetMenuButton(header: ActionSheetHeader(artwork: "liked:", title: "Liked Songs", subtitle: "Playlist"),
                                items: { model.collectionMenu(.liked, title: "Liked Songs", songs: result.songs) },
                                label: "More options for Liked Songs")
            }
            .padding(.top, 10)
        }
    }

    @ViewBuilder private var chipsItems: some View {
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
                        model.preferences.setCompact(list: "liked", compact: on, sort: sort)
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

    private func selectionBar(result: CollectionListResult) -> some View {
        let picked = result.shown.filter { selected.contains($0.key) }.map(\.track)
        return VStack(spacing: 0) {
            Rectangle().fill(Theme.text.opacity(0.08)).frame(height: 0.5)
            HStack(spacing: 16) {
                Button {
                    Haptics.tap()
                    guard let first = picked.first else { return }
                    selectionSheet = PresentedActionSheet(
                        header: ActionSheetHeader(artwork: first.artworkUrl, title: "\(picked.count) selected", subtitle: nil),
                        items: model.songMenu(first, SongMenuOptions(selection: picked)))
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
            }
            .padding(.horizontal, 16)
            .frame(height: 56)
        }
        .background(Theme.surface)
    }
}
