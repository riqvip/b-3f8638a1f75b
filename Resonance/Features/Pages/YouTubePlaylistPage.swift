import SwiftUI

nonisolated struct YtPlaylist: Codable, Hashable, Sendable {
    nonisolated struct Item: Codable, Hashable, Sendable { var position: Int?; var track: Track }
    var playlistId: String
    var title: String
    var author: String?
    var authorId: String?
    var description: String?
    var artworkUrl: String?
    var artworkColor: String?
    var trackCount: Int?
    var durationMs: Int?
    var followedId: String?
    var items: [Item]
}

/// A YouTube Music playlist that isn't in the library (web `/yt-playlist/[id]`): its songs, and
/// Add to Your Library to follow it, laid out like the Spotify playlist pages.
struct YouTubePlaylistPage: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var list: YtPlaylist?
    @State private var failed = false
    @State private var tracks: [Track] = []
    @State private var songs: [Track] = []
    @State private var total = 0
    @State private var scroll = PageScroll()

    var body: some View {
        Group {
            if let list {
                GeometryReader { geo in content(list, width: geo.size.width) }
            } else if failed {
                ContentUnavailableView("This playlist couldn’t be loaded.", systemImage: "music.note.list")
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(CollectionStyle.bg)
        .overlay(alignment: .topLeading) { if list == nil { LoadingBackButton() } }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .task(id: "\(id)-\(model.libraryVersion)") { await load() }
        .accessibilityIdentifier("ytPlaylistPage")
    }

    private func apply(_ p: YtPlaylist) {
        list = p
        let all = p.items.map(\.track)
        tracks = all
        songs = all.filter { !$0.isUnavailable }
        total = p.durationMs ?? all.reduce(0) { $0 + ($1.durationMs ?? 0) }
    }

    private func load() async {
        guard let api = model.api else { return }
        if list == nil, let cached: YtPlaylist = await api.cachedAsync("/api/yt/playlists/\(id.queryEscaped)") {
            guard !Task.isCancelled else { return }
            apply(cached)
        }
        do {
            let fresh = try await api.ytPlaylist(id)
            guard !Task.isCancelled else { return }
            apply(fresh)
        } catch {
            guard !Task.isCancelled else { return }
            if list == nil { failed = true }
        }
    }

    private func content(_ p: YtPlaylist, width: CGFloat) -> some View {
        let context = PlayContext(type: "yt_playlist", id: id)
        let followed = model.library.playlists.first { $0.origin?.playlistId == id }?.id ?? p.followedId
        let tint = CollectionStyle.tint(p.artworkColor)
        let coverSide = CollectionStyle.coverSide(width)
        let playing = Playback(model: model).isPlaying(context)
        let play: () -> Void = {
            if Playback(model: model).context == context { Playback(model: model).toggle() }
            else { model.player.play(songs, at: nil, context: context, title: p.title) }
        }
        let trackCount = tracks.count
        let allSongs = songs
        let allTracks = tracks
        let duration = total
        return ZStack(alignment: .top) {
            CollectionStyle.bg.ignoresSafeArea()
            PageTintLayer(tint: tint, scroll: scroll)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    header(p, songs: allSongs, followed: followed, context: context, coverSide: coverSide,
                           total: duration, trackCount: trackCount)
                        .trackCollectionHeader(scroll, cover: coverSide)
                    SongList(tracks: allTracks, context: context, title: p.title)
                        .padding(.top, 8)
                }
                .padding(.bottom, 32)
            }
            .trackCollectionScroll(scroll)
            .refreshable { await load() }
            CollectionTopBar(title: p.title, tint: tint, scroll: scroll,
                             playing: playing,
                             playEnabled: !allSongs.isEmpty,
                             onPlay: play,
                             onBack: { dismiss() })
        }
    }

    private func header(_ p: YtPlaylist, songs: [Track], followed: String?, context: PlayContext, coverSide: CGFloat, total: Int, trackCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ArtworkView(path: p.artworkUrl, size: coverSide, shape: .rounded, symbol: "music.note.list")
                .clipShape(RoundedRectangle(cornerRadius: CollectionStyle.coverCorner, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
                .frame(maxWidth: .infinity)
                .padding(.top, 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(p.title).font(.system(size: 24, weight: .bold)).foregroundStyle(Theme.text)
                    .lineLimit(3).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 14)
                if let d = p.description, !d.isEmpty {
                    Text(d).font(.system(size: 13)).foregroundStyle(Theme.text2).lineLimit(3).lineSpacing(2)
                        .padding(.top, 8)
                }
                HStack(spacing: 10) {
                    OwnerAvatar()
                    Text(p.author ?? "YouTube").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                }
                .padding(.top, 12)
                Text(Format.songsAndLength(p.trackCount ?? trackCount, ms: total))
                    .font(.system(size: 13)).foregroundStyle(Theme.text2)
                    .padding(.top, 12)
            }
            .padding(.horizontal, 16)
            PageActionRow(playing: Playback(model: model).isPlaying(context),
                          playEnabled: !songs.isEmpty,
                          onPlay: {
                              if Playback(model: model).context == context { Playback(model: model).toggle() }
                              else { model.player.play(songs, at: nil, context: context, title: p.title) }
                          }) {
                SaveToggle(saved: followed != nil, label: followed != nil ? "Remove from Your Library" : "Add to Your Library") {
                    toggleFollow(p, followed: followed)
                }
                .frame(width: 40, height: 44)
                SheetMenuButton(header: ActionSheetHeader(artwork: p.artworkUrl, title: p.title, subtitle: "Playlist"),
                                items: { ytMenu(p, songs: songs, followed: followed) },
                                label: "More options for \(p.title)")
            }
            .padding(.top, 10)
        }
    }

    private func toggleFollow(_ p: YtPlaylist, followed: String?) {
        if let followed, let summary = model.library.playlist(followed) { return model.deletePlaylist(summary) }
        model.attempt("update Your Library") {
            guard let api = model.api else { return }
            try await api.call("POST", "/api/yt/playlists/\(id.queryEscaped)/follow")
            await model.library.refreshTree(api)
            model.libraryVersion += 1
            model.say("Added to Your Library")
        }
    }

    /// Web `ytPlaylistMenu`: the shared list items, Add/Remove, Move and Pin once followed, Share.
    private func ytMenu(_ p: YtPlaylist, songs: [Track], followed: String?) -> [MenuItem] {
        var items = model.collectionMenu(.chart(songs), title: p.title, songs: songs)
        items.removeAll { $0.label == "Download" }
        var slots = MenuSlots()
        slots.library = [MenuItem(followed != nil ? "Remove from Your Library" : "Add to Your Library",
                                  icon: followed != nil ? "check" : "add-circle") { toggleFollow(p, followed: followed) }]
        if let followed { slots.organize = [model.moveToFolderItem("playlist", followed), model.pinItem("playlist", followed)] }
        slots.share = MenuItem("Share", icon: "share", submenu: {
            [MenuItem("Copy link to playlist", icon: "copy") {
                UIPasteboard.general.string = "https://music.youtube.com/playlist?list=\(id)"
                model.say("Link copied to clipboard")
            }]
        })
        return items + orderMenu(slots).enumerated().map { i, item in var c = item; if i == 0 { c.separatorBefore = true }; return c }
    }
}
