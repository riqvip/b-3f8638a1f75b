import SwiftUI

/// An album, as the web's album page, laid out like Spotify's: the tinted header with cover,
/// title, artist with avatar, "Album · year" and action row; rows without artwork; then the
/// footer stats, release and © lines with other releases, About, and More by.
///
/// It can show any release of the album (ADR 0164). Looking at one saves nothing; `release` nil is
/// the album's default one.
struct AlbumPage: View {
    let id: String
    /// The song this page was opened for: it scrolls there and lights up, as on the web after a search.
    var highlight: String?
    @State private var release: String?
    /// Which release the copy on screen is, once there is one.
    @State private var shown: String??
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @State private var album: Album?
    @State private var failed = false
    @State private var lead: Artist?
    @State private var reload = 0
    @State private var find = ""
    @State private var scroll = PageScroll(topOffset: CollectionStyle.findRowHeight, findOffset: CollectionStyle.findRowHeight)
    @State private var positioned = false
    /// The song lit up right now.
    @State private var lit: String?
    @State private var totalMs = 0
    @State private var onServer = 0
    @State private var playableCount = 0
    @State private var releaseSheet: PresentedActionSheet?
    @State private var coverPlace = ScreenPlace()
    @AppStorage("serverMarks") private var serverMarks = true

    init(id: String, release: String? = nil, highlight: String? = nil) {
        self.id = id
        self.highlight = highlight
        _release = State(initialValue: release)
    }

    var body: some View {
        Group {
            if let album {
                ScrollViewReader { proxy in
                    GeometryReader { geo in content(album, width: geo.size.width, proxy: proxy) }
                }
            } else if failed {
                ContentUnavailableView {
                    Label("This album couldn’t be loaded.", systemImage: "opticaldisc")
                } actions: {
                    Button("Try again") { failed = false; reload += 1 }.buttonStyle(.glass)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(CollectionStyle.bg)
        .overlay(alignment: .topLeading) { if album == nil { LoadingBackButton() } }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .task(id: "\(id)-\(release ?? "")-\(reload)-\(model.libraryVersion)") { await load() }
        .accessibilityIdentifier("albumPage")
    }

    private func apply(_ a: Album) {
        album = a
        let songs = a.songs
        let playable = songs.filter { !$0.isUnavailable }
        playableCount = playable.count
        onServer = playable.filter { $0.cached == true }.count
        totalMs = a.durationMs ?? songs.reduce(0) { $0 + ($1.durationMs ?? 0) }
    }

    private func load() async {
        guard let api = model.api else { return }
        let of = release
        if shown != .some(of), let cached: Album = await api.cachedAsync(API.albumPath(id, release: of)) {
            guard !Task.isCancelled else { return }
            apply(cached.read(as: of))
            shown = .some(of)
        }
        do {
            try await api.whileRefreshing({ try await $0.album(id, release: of) }, pending: { $0.refreshing == true }) { a in
                apply(a)
                shown = .some(of)
            }
            guard !Task.isCancelled else { return }
            if let leadId = album?.artists.first?.id, lead?.id != leadId { lead = try? await api.artist(leadId) }
        } catch {
            guard !Task.isCancelled else { return }
            // That release is gone, or it was never this album's: the default one, without a word.
            if of != nil, (error as? APIError)?.status == 404 {
                release = nil
            } else if album == nil {
                failed = true
            } else if shown != .some(of) {
                // Another release that can't be read now: the one on screen stays.
                model.say("Couldn’t open that release. Please try again.")
                if let now = shown { release = now }
            }
        }
    }

    private func content(_ a: Album, width: CGFloat, proxy: ScrollViewProxy) -> some View {
        let tracks = a.songs
        let context = PlayContext(type: "album", id: id, releaseId: a.release)
        let tint = CollectionStyle.tint(a.artworkColor ?? a.artworkColorMuted)
        let coverSide = CollectionStyle.coverSide(width)
        let total = totalMs
        let here = context.isRelease(of: model.shown.context, standard: a.defaultRelease)
        let playing = here && model.shown.playing
        let play: () -> Void = {
            if Playback(model: model).isRelease(context, standard: a.defaultRelease) { Playback(model: model).toggle() }
            else { model.player.play(tracks, at: nil, context: context, title: a.title) }
        }
        return ZStack(alignment: .top) {
            CollectionStyle.bg.ignoresSafeArea()
            PageTintLayer(tint: tint, scroll: scroll)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    CollectionFindRow(scroll: scroll, text: $find, onCancel: {
                        find = ""
                        withAnimation(.easeInOut(duration: 0.24)) { proxy.scrollTo("collectionHeader", anchor: .top) }
                    })
                    .id("collectionTop")
                    header(a, tracks: tracks, coverSide: coverSide, playing: playing, onPlay: play)
                        .trackCollectionHeader(scroll, cover: coverSide)
                        .id("collectionHeader")
                    AlbumSongs(album: a, context: context, find: find, lit: lit)
                        .padding(.top, 8)
                    footerStats(a, tracks: tracks, total: total)
                    footer(a)
                    about(a)
                    moreBy(a)
                }
                .padding(.bottom, 32)
            }
            .opacity(positioned ? 1 : 0)
            .allowsHitTesting(positioned)
            .scrollDismissesKeyboard(.immediately)
            .trackCollectionScroll(scroll)
            .onScrollPhaseChange { _, phase in snapFind(phase, proxy: proxy) }
            .onAppear { showAtLanding(proxy) }
            .refreshable { await load() }
            CollectionTopBar(title: a.title, tint: tint, scroll: scroll,
                             playing: playing,
                             playEnabled: !tracks.isEmpty,
                             onPlay: play,
                             onBack: { dismiss() })
        }
    }

    private func showAtLanding(_ proxy: ScrollViewProxy) {
        guard !positioned else { return }
        DispatchQueue.main.async {
            proxy.scrollTo("collectionHeader", anchor: .top)
            positioned = true
            DispatchQueue.main.async { proxy.scrollTo("collectionHeader", anchor: .top) }
            if let highlight { show(highlight, proxy) }
        }
    }

    private func show(_ song: String, _ proxy: ScrollViewProxy) {
        Task {
            // Seen at its top first, then it glides to the song.
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation(.easeInOut(duration: 0.45)) { proxy.scrollTo(AlbumSongs.row(song), anchor: .center) }
            withAnimation(.easeOut(duration: 0.3)) { lit = song }
            try? await Task.sleep(for: .seconds(3))
            withAnimation(.easeOut(duration: 0.8)) { lit = nil }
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

    private func header(_ a: Album, tracks: [Track], coverSide: CGFloat, playing: Bool, onPlay: @escaping () -> Void) -> some View {
        let saved = model.likedAlbums.contains(id)
        // While it's shown large, its place here is empty: it's the same cover, on top.
        let lifted = model.cover != nil && model.cover?.path == a.artworkUrl
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                guard let path = a.artworkUrl else { return }
                Haptics.tap()
                model.cover = CoverImage(path: path, title: a.title, from: coverPlace.frame,
                                         pixels: Int(coverSide * displayScale))
            } label: {
                ArtworkView(path: a.artworkUrl, size: coverSide, shape: .rounded)
                    .clipShape(RoundedRectangle(cornerRadius: CollectionStyle.coverCorner, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
                    .opacity(lifted ? 0 : 1)
                    .animation(nil, value: lifted)
                    .contentShape(Rectangle())
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { coverPlace.frame = $0 }
            }
            .buttonStyle(.plain)
            .disabled(a.artworkUrl == nil)
            .accessibilityLabel("Show the cover of \(a.title)")
            .accessibilityIdentifier("albumCover")
            .frame(maxWidth: .infinity)
            .padding(.top, 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(a.title).font(.system(size: 24, weight: .bold)).foregroundStyle(Theme.text)
                    .lineLimit(3).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 14)
                artistRow(a)
                    .padding(.top, 10)
                Text(metaLine(a)).font(.system(size: 13)).foregroundStyle(Theme.text2)
                    .padding(.top, 10)
            }
            .padding(.horizontal, 16)
            PageActionRow(playing: playing, playEnabled: !tracks.isEmpty, onPlay: onPlay) {
                SaveToggle(saved: saved, label: saved ? "Remove from Your Library" : "Save to Your Library") {
                    model.toggleLike(album: id, title: a.title)
                }
                .frame(width: 40, height: 44)
                PageDownloadButton(kind: "album", id: id, title: a.title)
                SheetMenuButton(header: ActionSheetHeader(artwork: a.artworkUrl, title: a.title, subtitle: AlbumKind.label(a.kind)),
                                items: { model.collectionMenu(.album(a.summary), title: a.title, songs: tracks) },
                                label: "More options for \(a.title)")
            }
            .padding(.top, 10)
        }
    }

    private func artistRow(_ a: Album) -> some View {
        HStack(spacing: 10) {
            if let leadArt = lead?.artworkUrl {
                ArtworkView(path: leadArt, size: 24, shape: .circle, symbol: "person.fill")
            } else if !a.artists.isEmpty {
                OwnerAvatar()
            }
            HStack(spacing: 4) {
                ForEach(Array(a.artists.enumerated()), id: \.offset) { i, artist in
                    Button {
                        if let aid = artist.id { model.open(.artist(aid)) }
                    } label: {
                        Text(artist.name + (i < a.artists.count - 1 ? "," : ""))
                            .font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text)
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func metaLine(_ a: Album) -> String {
        let year = a.year.map(String.init) ?? Format.releaseDate(a.releaseDate)
        let parts: [String?] = [AlbumKind.label(a.kind), year]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder private func footerStats(_ a: Album, tracks: [Track], total: Int) -> some View {
        let extra: [String] = [a.edited == true ? "Edited by you" : nil, a.stale == true ? "Offline copy" : nil].compactMap { $0 }
        VStack(alignment: .leading, spacing: 4) {
            Text(Format.songsAndLength(tracks.count, ms: total)).font(.system(size: 13)).foregroundStyle(Theme.text2)
            if !extra.isEmpty {
                Text(extra.joined(separator: " · ")).font(.system(size: 13)).foregroundStyle(Theme.text2)
            }
            if serverMarks, playableCount > 0 {
                ServerCountLabel(have: onServer, total: playableCount)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 18)
    }

    @ViewBuilder private func footer(_ a: Album) -> some View {
        let releases = a.editions ?? []
        let when = Format.releaseDate(a.releaseDate) ?? a.year.map(String.init)
        if when != nil || !(a.copyrights ?? []).isEmpty || releases.count > 1 {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    if let when { Text(when).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text) }
                    ForEach(a.copyrights ?? [], id: \.self) { c in
                        Text("\(c.kind == "C" ? "©" : "℗") \(c.text)").font(.system(size: 12)).foregroundStyle(Theme.text2)
                    }
                }
                Spacer()
                if releases.count > 1 {
                    Button {
                        Haptics.tap()
                        releaseSheet = PresentedActionSheet(
                            header: ActionSheetHeader(artwork: a.artworkUrl, title: "Releases", subtitle: a.title), items: releaseItems(a, releases))
                    } label: {
                        HStack(spacing: 4) {
                            Text("\(releases.count - 1) more \(releases.count == 2 ? "release" : "releases")")
                            Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold))
                        }
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                        .padding(.horizontal, 14).frame(height: 32)
                        .glassEffect(.regular.interactive(), in: .capsule)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .actionSheet($releaseSheet)
                }
            }
            .padding(.horizontal, 16).padding(.top, 14)
        }
    }

    /// The system's own menu cuts names after three lines, right where releases differ ("[Custom]").
    private func releaseItems(_ a: Album, _ releases: [Release]) -> [MenuItem] {
        var items = releases.map { r in
            MenuItem(r.title, artwork: r.artworkUrl ?? a.artworkUrl, detail: r.detail, checked: r.id == (a.release ?? a.defaultRelease)) { look(a, r) }
        }
        // Servers before 1.2.0 can't show a release without choosing it.
        if let seen = releases.first(where: { $0.id == a.release }) {
            items.append(MenuItem("Make this the default", icon: "disc", separatorBefore: true) { makeDefault(a, seen) })
        }
        if releases.contains(where: { $0.chosen == true }) {
            items.append(MenuItem("Use automatic", icon: "undo") { makeDefault(a, nil) })
        }
        return items
    }

    /// Shows a release; nothing is saved.
    private func look(_ a: Album, _ r: Release) {
        guard r.chosen != nil else { return makeDefault(a, r.default == true ? nil : r) }
        release = r.id == a.defaultRelease ? nil : r.id
    }

    /// What the album shows from now on when nothing says otherwise; nil leaves it to the rule in
    /// Settings.
    private func makeDefault(_ a: Album, _ r: Release?) {
        model.attempt("change the default release") {
            guard let api = model.api else { return }
            if let r {
                struct Body: Encodable { let editionId: String }
                try await api.call("PUT", "/api/albums/\(a.id)/edition", body: Body(editionId: r.id))
            } else { try await api.call("DELETE", "/api/albums/\(a.id)/edition") }
            release = nil
            model.libraryVersion += 1
        }
    }

    @ViewBuilder private func about(_ a: Album) -> some View {
        if let about = a.about, !about.text.isEmpty || (a.playCount ?? 0) > 0 {
            AboutPreviewCard(heading: "About this \(AlbumKind.label(a.kind).lowercased())", plays: a.playCount,
                             text: about.text, source: about.sourceLine) {
                model.sheet = .about(AboutTarget(kind: "album", id: a.id, title: a.title, subtitle: a.artistLine, artwork: a.artworkUrl))
            }
        } else if (a.playCount ?? 0) > 0 {
            AboutPreviewCard(heading: "About this \(AlbumKind.label(a.kind).lowercased())", plays: a.playCount, text: nil, source: nil) {
                model.sheet = .about(AboutTarget(kind: "album", id: a.id, title: a.title, subtitle: a.artistLine, artwork: a.artworkUrl))
            }
        }
    }

    @ViewBuilder private func moreBy(_ a: Album) -> some View {
        if let lead {
            let all = (lead.albums + lead.singles).filter { $0.id != a.id }
            let unique = all.enumerated().filter { i, x in all.firstIndex { $0.id == x.id } == i }.map(\.element)
                .sorted { ($0.year ?? 0) > ($1.year ?? 0) }.prefix(12)
            if !unique.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Button { model.open(.artist(lead.id)) } label: {
                            Text("More by \(lead.name)").font(.system(size: 21, weight: .bold)).foregroundStyle(Theme.text)
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        Button("See discography") { model.open(.discography(lead.id)) }
                            .font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text2)
                    }
                    .padding(.horizontal, 16)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 20) {
                            ForEach(Array(unique)) { al in
                                Card(title: al.title, subtitle: [al.year.map(String.init), al.kindLabel].compactMap { $0 }.joined(separator: " · "),
                                     artwork: al.artworkUrl, size: 152) { model.open(.album(al.id)) }
                                    .holdMenu(.album(al), title: al.title)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                .padding(.top, 28)
            }
        }
    }
}

/// The album's songs with disc headings when it has several discs.
struct AlbumSongs: View {
    let album: Album
    let context: PlayContext
    var find = ""
    var lit: String?
    @Environment(AppModel.self) private var model

    static func row(_ song: String) -> String { "song-\(song)" }

    private struct RowEntry: Identifiable {
        /// `row(_:)`, so that the page can scroll to a song that isn't drawn yet.
        let id: String
        let offset: Int
        let entry: AlbumTrack
        let track: Track?
        let playIndex: Int
    }

    private func filteredEntries(_ needle: String) -> (items: [RowEntry], discs: Int) {
        var entries: [RowEntry] = []
        var ids = Set<String>()
        var playIndex = 0
        for (offset, entry) in album.tracks.enumerated() {
            if let track = entry.track {
                let index = playIndex
                playIndex += 1
                if needle.isEmpty || TrackSorting.matches(track, needle) {
                    // A song the album has twice keeps its name for the first.
                    let id = ids.insert(track.id).inserted ? Self.row(track.id) : "entry-\(offset)"
                    entries.append(RowEntry(id: id, offset: offset, entry: entry, track: track, playIndex: index))
                }
            } else if let stub = entry.stub, needle.isEmpty || TrackSorting.matches(stub.asTrack, needle) {
                entries.append(RowEntry(id: "entry-\(offset)", offset: offset, entry: entry, track: nil, playIndex: 0))
            }
        }
        return (entries, Set(entries.map { $0.entry.disc ?? 1 }).count)
    }

    var body: some View {
        let needle = find.trimmingCharacters(in: .whitespaces)
        let computed = filteredEntries(needle)
        let entries = computed.items
        let discs = computed.discs
        let tracks = album.songs
        // Where a disc starts.
        let firsts = Set(entries.indices.filter { $0 == 0 || (entries[$0 - 1].entry.disc ?? 1) != (entries[$0].entry.disc ?? 1) }.map { entries[$0].id })
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(entries) { item in
                let entry = item.entry
                if discs > 1, firsts.contains(item.id) {
                    Text("Disc \(entry.disc ?? 1)")
                        .font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                        .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 2)
                }
                if let track = item.track {
                    let index = item.playIndex
                    TrackRow(track: track, number: nil, showArtwork: false,
                             menu: SongMenuTarget(track: track, continueFrom: {
                                 model.player.continueFrom(tracks, at: index, context: context, title: album.title)
                             })) {
                        model.player.play(tracks, at: index, context: context, title: album.title)
                    }
                    .background(Theme.text.opacity(lit != nil && lit == track.id ? 0.14 : 0))
                } else if let stub = entry.stub {
                    TitleOnlyRow(stub: stub)
                }
            }
        }
    }
}

/// A song of the album that has nothing to play yet, greyed out as on the web.
private struct TitleOnlyRow: View {
    let stub: Stub

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(stub.title).font(.system(size: 15)).foregroundStyle(Theme.text3).lineLimit(1)
            Text(stub.artists.joined(separator: ", ")).font(.system(size: 13)).foregroundStyle(Theme.text2).lineLimit(1)
        }
        .opacity(0.5)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Not available")
    }
}

/// Spotify's "+" / green check for saving an album or following (web `SaveToggle`).
struct SaveToggle: View {
    let saved: Bool
    let label: String
    var size: CGFloat = 24
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: saved ? "checkmark.circle.fill" : "plus.circle")
                .font(.system(size: size, weight: .regular))
                .symbolRenderingMode(saved ? .palette : .monochrome)
                .foregroundStyle(saved ? Color.black : Theme.text2, saved ? Theme.accent : Theme.text2)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct ShuffleButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        // The device you control's shuffle when it isn't this phone (batch 25: it showed and
        // changed the phone's own).
        let now = Playback(model: model)
        let on = now.shuffle
        Button {
            Haptics.tap()
            now.toggleShuffle()
        } label: {
            Image(systemName: "shuffle").font(.system(size: 21, weight: .semibold))
                .foregroundStyle(on ? Theme.accent : Theme.text2)
                .overlay(alignment: .bottom) {
                    Circle().fill(Theme.accent).frame(width: 4, height: 4).offset(y: 7).opacity(on ? 1 : 0)
                }
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "Shuffle on" : "Shuffle off")
    }
}

/// The About card under a page: plays, then the description's first lines and its source.
struct AboutPreviewCard: View {
    let heading: String
    var plays: Int?
    var text: String?
    var source: String?
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(heading).font(.system(size: 21, weight: .bold)).foregroundStyle(Theme.text)
            Button(action: open) {
                VStack(alignment: .leading, spacing: 8) {
                    if let plays, plays > 0 {
                        Text("\(plays.formatted()) \(plays == 1 ? "play" : "plays")").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                    }
                    if let text, !text.isEmpty {
                        Text(text).font(.system(size: 14)).foregroundStyle(Theme.text2).lineLimit(4).multilineTextAlignment(.leading)
                    }
                    if let source, !source.isEmpty {
                        Text(source).font(.system(size: 12)).foregroundStyle(Theme.text3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.surface2))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16).padding(.top, 28)
    }
}
