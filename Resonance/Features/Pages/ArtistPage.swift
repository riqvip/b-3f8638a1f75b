import SwiftUI

/// An artist, laid out like Spotify's artist page: the full-bleed banner (or the round picture
/// with a tint when there is none) with the name over it and a compact title bar that takes
/// over on scroll, plays by you, Radio / Follow / ⋯ / shuffle / play, Popular with See more,
/// songs not playable yet, the Discography release list with its chips and See discography, the
/// Playlists shelf and the About card.
struct ArtistPage: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var artist: Artist?
    @State private var failed = false
    @State private var showAll = false
    @State private var shelf = "popular"
    @State private var scrolledPastHeader = false

    var body: some View {
        Group {
            if let artist { content(artist) }
            else if failed { unavailable }
            else { ProgressView().tint(Theme.text2).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .background(Theme.surface.ignoresSafeArea())
        .overlay(alignment: .topLeading) {
            // Loading and error states hide the navigation bar too, so they need their own back.
            if artist == nil {
                ArtistBackButton { dismiss() }
                    .padding(.leading, ArtistStyle.pagePadding)
                    .padding(.top, 4)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationTitle(artist?.name ?? "Artist")
        .task(id: "\(id)-\(model.libraryVersion)") { await load() }
        .onChange(of: id) { _, _ in
            artist = nil
            failed = false
            showAll = false
            shelf = "popular"
            scrolledPastHeader = false
        }
        .accessibilityIdentifier("artistPage")
    }

    private func load() async {
        guard let api = model.api else { return }
        if artist == nil, let cached: Artist = await api.cachedAsync("/api/artists/\(id)") {
            guard !Task.isCancelled else { return }
            artist = cached
        }
        do {
            let fresh = try await api.artist(id)
            guard !Task.isCancelled else { return }
            artist = fresh
        } catch {
            guard !Task.isCancelled else { return }
            if artist == nil { failed = true }
        }
    }

    private var unavailable: some View {
        VStack(spacing: 14) {
            Image(systemName: "person").font(.system(size: 44)).foregroundStyle(Theme.text3)
            Text("This artist isn’t available").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text)
            ArtistPillButton(title: "Try again") {
                failed = false
                Task { await load() }
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func content(_ a: Artist) -> some View {
        let songs = a.topTracks.filter { !$0.isUnavailable }
        let context = PlayContext(type: "artist", id: id)
        let channel = a.kind == "channel"
        let following = model.likedArtists.contains(id)
        let plays = a.playCount ?? 0
        let hasBanner = a.bannerUrl != nil
        let collapseAfter: CGFloat = hasBanner ? 270 : 230
        return GeometryReader { geo in
            ZStack(alignment: .top) {
                Theme.surface.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if hasBanner {
                            banner(a, width: geo.size.width, channel: channel)
                            stats(a, plays: plays)
                                .padding(.horizontal, ArtistStyle.pagePadding)
                                .padding(.top, 4)
                        } else {
                            roundHeader(a, channel: channel, plays: plays)
                        }
                        actionRow(a, songs: songs, context: context, channel: channel, following: following, topPadding: hasBanner ? 6 : 18)
                        popular(a, songs: songs, context: context)
                        notPlayable(a, songs: songs, context: context)
                        discography(a)
                        playlists(a)
                        about(a, plays: plays, channel: channel)
                    }
                    .padding(.bottom, 32)
                }
                .ignoresSafeArea(edges: hasBanner ? .top : [])
                .refreshable { await load() }
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top
                } action: { _, offset in
                    let collapsed = offset > collapseAfter
                    if scrolledPastHeader != collapsed { scrolledPastHeader = collapsed }
                }
                if !scrolledPastHeader {
                    HStack(spacing: 0) {
                        ArtistBackButton(style: hasBanner ? .overPhoto : .solid) { dismiss() }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, ArtistStyle.pagePadding)
                    .padding(.top, 4)
                    .safeAreaPadding(.top)
                }
                if scrolledPastHeader {
                    compactBar(a.name, tint: ArtworkTint.color(a.artworkColor ?? a.artworkColorMuted))
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.18), value: scrolledPastHeader)
        }
    }

    // MARK: Header

    @ViewBuilder private func banner(_ a: Artist, width: CGFloat, channel: Bool) -> some View {
        ZStack(alignment: .bottomLeading) {
            if let path = a.bannerUrl {
                ArtworkView(path: path.components(separatedBy: "?")[0] + "?s=1600&wide=true",
                            size: width, shape: .square, symbol: "person.fill",
                            height: ArtistStyle.bannerHeight, focalPoint: UnitPoint(x: 0.5, y: 0.25))
            }
            LinearGradient(stops: [
                .init(color: .clear, location: 0.28),
                .init(color: .black.opacity(0.42), location: 0.62),
                .init(color: .black.opacity(0.82), location: 0.92),
                .init(color: .black.opacity(0.86), location: 1.0)
            ], startPoint: .top, endPoint: .bottom)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                LinearGradient(colors: [Theme.surface.opacity(0), Theme.surface], startPoint: .top, endPoint: .bottom)
                    .frame(height: 26)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(channel ? "Channel" : "Artist")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text(a.name)
                    .font(ArtistStyle.bannerTitle)
                    .tracking(-1.2)
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.5)
                    .multilineTextAlignment(.leading)
            }
            .shadow(color: .black.opacity(0.35), radius: 12, y: 2)
            .padding(.horizontal, ArtistStyle.pagePadding)
            .padding(.bottom, 38)
        }
        .frame(width: width, height: ArtistStyle.bannerHeight, alignment: .bottomLeading)
    }

    private func roundHeader(_ a: Artist, channel: Bool, plays: Int) -> some View {
        VStack(spacing: 0) {
            ArtworkView(path: a.artworkUrl, size: 200, shape: .circle, symbol: "person.fill")
                .shadow(color: .black.opacity(0.5), radius: 20, y: 10)
            Text(channel ? "Channel" : "Artist")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.text2)
                .padding(.top, 18)
            Text(a.name)
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
                .padding(.horizontal, ArtistStyle.pagePadding)
                .padding(.top, 4)
            stats(a, plays: plays)
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
        .padding(.bottom, 4)
        .scrollingTint(ArtworkTint.color(a.artworkColor ?? a.artworkColorMuted), height: 380)
    }

    @ViewBuilder private func stats(_ a: Artist, plays: Int) -> some View {
        if plays > 0 || a.stale == true {
            HStack(spacing: 8) {
                if plays > 0 {
                    Text("\(plays.formatted()) \(plays == 1 ? "play" : "plays") by you")
                }
                if a.stale == true {
                    Text("Offline copy").foregroundStyle(Color(red: 1, green: 0.82, blue: 0.48))
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(Theme.text2)
            .lineLimit(1)
        }
    }

    // MARK: Action row

    private func actionRow(_ a: Artist, songs: [Track], context: PlayContext, channel: Bool, following: Bool, topPadding: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 12) {
            if !channel && !model.library.excluded("artist", a.id) {
                Button {
                    Haptics.tap()
                    model.startRadio(type: "artist", id: a.id, title: a.name)
                } label: {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .frame(width: 32, height: 32)
                        .overlay(Capsule().stroke(Theme.text.opacity(0.45), lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(a.name) Radio")
            }
            Button {
                Haptics.tap()
                model.toggleLike(artist: a.id, name: a.name)
            } label: {
                Text(following ? "Following" : "Follow")
                    .font(ArtistStyle.pillText)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .padding(.horizontal, 16)
                    .frame(height: ArtistStyle.pillHeight)
                    .overlay(Capsule().stroke(Theme.text.opacity(0.45), lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityAddTraits(following ? .isSelected : [])
            SheetMenuButton(header: ActionSheetHeader(artwork: a.artworkUrl, title: a.name, subtitle: channel ? "Channel" : "Artist"),
                            items: { model.collectionMenu(.artist(id: a.id, name: a.name), title: a.name, songs: songs) },
                            label: "More options for \(a.name)", color: Theme.text, width: 32)
            Spacer(minLength: 0)
            HStack(spacing: 20) {
                ShuffleButton()
                PlayButton(playing: Playback(model: model).isPlaying(context), size: 48) {
                    if Playback(model: model).context == context { Playback(model: model).toggle() }
                    else { model.player.play(songs, at: nil, context: context, title: a.name) }
                }
                .disabled(songs.isEmpty)
            }
        }
        .padding(.horizontal, ArtistStyle.pagePadding)
        .padding(.top, topPadding)
    }

    // MARK: Popular

    @ViewBuilder private func popular(_ a: Artist, songs: [Track], context: PlayContext) -> some View {
        if !songs.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Popular")
                    .font(ArtistStyle.sectionTitle)
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, ArtistStyle.pagePadding)
                    .padding(.bottom, 6)
                let shown = Array(songs.prefix(showAll ? 10 : 5))
                LazyVStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { i, t in
                        TrackRow(track: t, number: i + 1, showArtwork: true,
                                 menu: SongMenuTarget(track: t, continueFrom: {
                                     model.player.continueFrom(songs, at: i, context: context, title: a.name)
                                 })) {
                            model.player.play(songs, at: i, context: context, title: a.name)
                        }
                    }
                }
                if songs.count > 5 {
                    ArtistPillButton(title: showAll ? "See less" : "See more") {
                        withAnimation { showAll.toggle() }
                    }
                    .padding(.top, 12)
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.top, ArtistStyle.sectionGap)
        }
    }

    @ViewBuilder private func notPlayable(_ a: Artist, songs: [Track], context: PlayContext) -> some View {
        if let unmatched = a.unmatchedTracks, !unmatched.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(songs.isEmpty ? "Songs" : "Not playable yet")
                    .font(ArtistStyle.sectionTitle)
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, ArtistStyle.pagePadding)
                    .padding(.bottom, 6)
                Text("From your Spotify history. Resonance hasn’t found these on YouTube Music yet.")
                    .font(ArtistStyle.rowSubtitle)
                    .foregroundStyle(Theme.text2)
                    .padding(.horizontal, ArtistStyle.pagePadding)
                    .padding(.bottom, 6)
                SongList(tracks: unmatched.map { var t = $0; t.unavailable = true; return t }, context: context, title: a.name)
            }
            .padding(.top, ArtistStyle.sectionGap)
        }
    }

    // MARK: Discography

    @ViewBuilder private func discography(_ a: Artist) -> some View {
        let compilations = (a.albums + a.singles).filter { $0.kind == "compilation" }
        let albums = a.albums.filter { $0.kind != "compilation" }
        let singles = a.singles.filter { $0.kind != "compilation" }
        let rank: [String: Int] = a.topTracks.enumerated().reduce(into: [:]) { r, e in
            if let aid = e.element.album?.id, r[aid] == nil { r[aid] = e.offset }
        }
        let popular = (albums + singles + compilations).sorted { x, y in
            let rx = rank[x.id] ?? .max, ry = rank[y.id] ?? .max
            return rx != ry ? rx < ry : (x.year ?? 0) > (y.year ?? 0)
        }
        let shelves = [("popular", "All", popular), ("albums", "Albums", albums),
                       ("singles", "Singles and EPs", singles), ("compilations", "Compilations", compilations)].filter { !$0.2.isEmpty }
        if !shelves.isEmpty {
            let shown = shelves.first { $0.0 == shelf }?.2 ?? popular
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Discography")
                        .font(ArtistStyle.sectionTitle)
                        .foregroundStyle(Theme.text)
                    Spacer(minLength: 8)
                    Button {
                        Haptics.tap()
                        model.open(.discography(a.id))
                    } label: {
                        Text("Show all").font(ArtistStyle.showAll).foregroundStyle(Theme.text2)
                            .frame(minHeight: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, ArtistStyle.pagePadding)
                .padding(.bottom, 12)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(shelves, id: \.0) { s in
                            ArtistChip(title: s.1, selected: shelf == s.0) { shelf = s.0 }
                        }
                    }
                    .padding(.horizontal, ArtistStyle.pagePadding)
                }
                // A pressed glass chip grows past the row: don't cut it off.
                .scrollClipDisabled()
                .padding(.bottom, 6)
                LazyVStack(spacing: 0) {
                    ForEach(Array(shown.prefix(4))) { al in
                        ReleaseListRow(release: al) { model.open(.album(al.id)) }
                            .holdMenu(.album(al), title: al.title)
                    }
                }
                ArtistPillButton(title: "See discography") {
                    model.open(.discography(a.id))
                }
                .padding(.top, 8)
                .frame(maxWidth: .infinity)
            }
            .padding(.top, ArtistStyle.sectionGap)
        }
    }

    // MARK: Playlists

    @ViewBuilder private func playlists(_ a: Artist) -> some View {
        if let lists = a.playlists, !lists.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Playlists")
                    .font(ArtistStyle.sectionTitle)
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, ArtistStyle.pagePadding)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 20) {
                        ForEach(lists, id: \.playlistId) { p in
                            Card(title: p.title, subtitle: p.itemCount.map { "\($0) songs" } ?? "Playlist",
                                 artwork: p.artworkUrl, size: 150) {
                                model.open(.ytPlaylist(p.playlistId))
                            }
                        }
                    }
                    .padding(.horizontal, ArtistStyle.pagePadding)
                }
            }
            .padding(.top, ArtistStyle.sectionGap)
        }
    }

    // MARK: About

    @ViewBuilder private func about(_ a: Artist, plays: Int, channel: Bool) -> some View {
        let photo = a.aboutBig ?? (a.aboutUrl == nil ? (a.bannerUrl ?? a.artworkUrl) : nil)
        if a.description != nil || photo != nil || a.aboutRound != nil || channel || !(a.genres ?? []).isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("About")
                    .font(ArtistStyle.sectionTitle)
                    .foregroundStyle(Theme.text)
                Button {
                    model.sheet = .about(AboutTarget(kind: "artist", id: a.id, title: a.name, subtitle: nil, artwork: a.artworkUrl))
                } label: {
                    ArtistAboutCard(artist: a, photo: photo, plays: plays, channel: channel)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, ArtistStyle.pagePadding)
            .padding(.top, ArtistStyle.sectionGap)
        }
    }

    // MARK: Compact bar

    private func compactBar(_ name: String, tint: Color?) -> some View {
        // In the artist's colour, like the bar of playlists and albums.
        let bg = tint.map { CollectionStyle.bar($0, light: scheme == .light) } ?? Theme.surface
        return ZStack {
            Text(name)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .padding(.horizontal, 64)
            HStack(spacing: 0) {
                ArtistBackButton { dismiss() }
                Spacer(minLength: 0)
            }
        }
        .frame(height: 44)
        .padding(.horizontal, ArtistStyle.pagePadding)
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .background(alignment: .bottom) {
            // Songs fade out under the name instead of being cut off, as on playlists.
            VStack(spacing: 0) {
                bg
                LinearGradient(colors: [bg, bg.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 34)
            }
            .padding(.bottom, -22)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
        }
        .safeAreaPadding(.top)
    }
}

/// The About card on the artist page: the big photo, else the round picture, then plays, the
/// description's first lines, its source and genres.
struct ArtistAboutCard: View {
    let artist: Artist
    var photo: String?
    var plays: Int
    var channel = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let photo {
                ArtworkView(path: photo, size: UIScreen.main.bounds.width - 2 * ArtistStyle.pagePadding,
                            shape: .square, symbol: "person.fill", height: 240, focalPoint: UnitPoint(x: 0.5, y: 0.3))
                    .clipped()
            }
            VStack(alignment: .leading, spacing: 8) {
                if photo == nil, let round = artist.aboutRound {
                    ArtworkView(path: round, size: 96, shape: .circle, symbol: "person.fill")
                }
                if plays > 0 {
                    Text("\(plays.formatted()) \(plays == 1 ? "play" : "plays") by you")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Theme.text)
                }
                let text = artist.description ?? (plays == 0 ? (channel ? "This channel has no description." : "No bio yet.") : nil)
                if let text {
                    Text(text)
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.text2)
                        .lineLimit(4)
                        .multilineTextAlignment(.leading)
                }
                if artist.description != nil, let d = artist.descriptionDetails, !d.sources.isEmpty {
                    Text(d.sourceLine).font(.system(size: 12)).foregroundStyle(Theme.text3)
                }
                if let genres = artist.genres, !genres.isEmpty {
                    Text(genres.prefix(4).joined(separator: " · "))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.text2)
                }
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ArtistStyle.card)
        .clipShape(.rect(cornerRadius: 8))
    }
}
