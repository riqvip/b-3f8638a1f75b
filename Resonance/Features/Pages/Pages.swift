import SwiftUI

/// Loads a page's data once, with loading and error states, and reloads after library edits.
struct Loader<Value, Content: View>: View {
    @Environment(AppModel.self) private var model
    let load: (API) async throws -> Value
    let content: (Value) -> Content
    @State private var value: Value?
    @State private var error: Error?

    init(load: @escaping (API) async throws -> Value, @ViewBuilder content: @escaping (Value) -> Content) {
        self.load = load
        self.content = content
    }

    var body: some View {
        Group {
            if let value { content(value) }
            else if let error { ErrorView(error: error) { await run() } }
            else { LoadingView() }
        }
        .task(id: model.libraryVersion) { await run() }
        .refreshable { await run() }
    }

    private func run() async {
        guard let api = model.api else { return }
        // What this phone saw last time, at once; then the server's answer replaces it.
        if value == nil, let saved = try? await CacheMode.$only.withValue(true, operation: { try await load(api) }) { value = saved }
        do { value = try await load(api); error = nil } catch is CancellationError {} catch { if value == nil { self.error = error } }
    }
}

/// The row under a list header: shuffle and the big play button.
struct ListActions: View {
    @Environment(AppModel.self) private var model
    let tracks: [Track]
    let context: PlayContext
    let title: String
    var extra: AnyView?

    var body: some View {
        let player = Playback(model: model)
        let thisList = player.context == context
        HStack(spacing: 18) {
            if let extra { extra }
            Spacer()
            Button { player.toggleShuffle() } label: {
                Image(systemName: "shuffle").font(.system(size: 22))
                    .foregroundStyle(player.shuffle ? Theme.accent : Theme.text2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.shuffle ? "Shuffle on" : "Shuffle off")
            PlayButton(playing: thisList && player.isPlaying) {
                player.playList(tracks, context: context, title: title)
            }
        }
        .padding(.top, 4)
    }
}

struct SongList: View {
    let tracks: [Track]
    let context: PlayContext
    let title: String
    var numbered = false
    var playlistId: String?
    var itemIds: [String]?
    /// Clips and Local files: the songs it is only a backup for, and which of the two it is.
    var linked: (ids: Set<String>, kind: String)?

    @Environment(AppModel.self) private var model

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(tracks.enumerated()), id: \.offset) { i, track in
                TrackRow(track: track, number: numbered ? (track.trackNo ?? i + 1) : nil, showArtwork: !numbered,
                         menu: SongMenuTarget(track: track, playlistId: playlistId, playlistItemId: itemIds?[safe: i],
                                              continueFrom: { model.player.continueFrom(tracks, at: i, context: context, title: title) }),
                         linked: linked.flatMap { $0.ids.contains(track.id) ? $0.kind : nil }) {
                    model.player.play(tracks, at: i, context: context, title: title)
                }
            }
        }
    }
}


struct MixPage: View {
    let id: String
    @State private var loaded = false

    var body: some View {
        Loader(load: { try await $0.mix(id) }) { (d: MixDetails) in
            GeometryReader { geo in MixPageContent(id: id, details: d, width: geo.size.width) }
                .onAppear { loaded = true }
        }
        .background(CollectionStyle.bg)
        .overlay(alignment: .topLeading) { if !loaded { LoadingBackButton() } }
        // The page draws its own back button; the system's showed next to it.
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .accessibilityIdentifier("mixPage")
    }
}

private struct MixPageContent: View {
    let id: String
    let details: MixDetails
    let width: CGFloat
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var scroll = PageScroll()

    var body: some View {
        let d = details
        let context = PlayContext(type: "mix", id: id)
        let saved = model.library.tree?.mixes.contains { $0.mix.id == d.mix.id } ?? false
        let tint = CollectionStyle.tint(d.mix.color)
        let coverSide = CollectionStyle.coverSide(width)
        let total = d.tracks.reduce(0) { $0 + ($1.durationMs ?? 0) }
        let play: () -> Void = {
            if Playback(model: model).context == context { Playback(model: model).toggle() }
            else { model.player.play(d.tracks, at: nil, context: context, title: d.mix.title) }
        }
        ZStack(alignment: .top) {
            CollectionStyle.bg.ignoresSafeArea()
            PageTintLayer(tint: tint, scroll: scroll)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    header(d, saved: saved, context: context, coverSide: coverSide, total: total)
                        .trackCollectionHeader(scroll, cover: coverSide)
                    SongList(tracks: d.tracks, context: context, title: d.mix.title)
                        .padding(.top, 8)
                }
                .padding(.bottom, 24)
            }
            .trackCollectionScroll(scroll)
            CollectionTopBar(title: d.mix.title, tint: tint, scroll: scroll,
                             playing: Playback(model: model).isPlaying(context),
                             playEnabled: !d.tracks.isEmpty,
                             onPlay: play,
                             onBack: { dismiss() })
        }
    }

    private func header(_ d: MixDetails, saved: Bool, context: PlayContext, coverSide: CGFloat, total: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ArtworkView(path: d.mix.artworkUrls.first, size: coverSide, shape: .rounded, symbol: "square.stack.3d.up")
                .clipShape(RoundedRectangle(cornerRadius: CollectionStyle.coverCorner, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
                .frame(maxWidth: .infinity)
                .padding(.top, 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(d.mix.title).font(.system(size: 24, weight: .bold)).foregroundStyle(Theme.text)
                    .lineLimit(3).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 14)
                let subtitle = (d.mix.description?.isEmpty == false ? d.mix.description : nil) ?? d.mix.subtitle
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.text2).lineLimit(3).lineSpacing(2)
                        .padding(.top, 8)
                }
                HStack(spacing: 10) {
                    OwnerAvatar(symbol: "sparkles")
                    Text("Made for you").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text)
                }
                .padding(.top, 12)
                Text(Format.songsAndLength(d.tracks.count, ms: total))
                    .font(.system(size: 13)).foregroundStyle(Theme.text2)
                    .padding(.top, 12)
            }
            .padding(.horizontal, 16)
            PageActionRow(playing: Playback(model: model).isPlaying(context),
                          playEnabled: !d.tracks.isEmpty,
                          onPlay: {
                              if Playback(model: model).context == context { Playback(model: model).toggle() }
                              else { model.player.play(d.tracks, at: nil, context: context, title: d.mix.title) }
                          }) {
                SaveToggle(saved: saved, label: saved ? "Remove from Your Library" : "Add to Your Library") {
                    model.setMixSaved(d.mix, !saved)
                }
                .frame(width: 40, height: 44)
                SheetMenuButton(header: ActionSheetHeader(artwork: d.mix.artworkUrls.first, title: d.mix.title, subtitle: "Mix"),
                                items: { model.collectionMenu(.mix(d.mix), title: d.mix.title, songs: d.tracks) },
                                label: "More options for \(d.mix.title)")
            }
            .padding(.top, 10)
        }
    }
}


