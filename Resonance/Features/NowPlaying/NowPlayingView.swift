import SwiftUI

struct NowPlayingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var showQueue = false
    @State private var showLyrics = false
    @State private var showSleep = false
    @State private var songMenu: PresentedActionSheet?
    @State private var lyrics: Lyrics?
    @State private var canvas: URL?
    @State private var controlsHidden = false
    @State private var scroll = PlayerScrollObserver()
    @State private var drag = PlayerDragObserver()
    @State private var remoteVolume = RemoteVolumeBannerState.shared

    var body: some View {
        @Bindable var model = model
        let now = Playback(model: model)
        let track = now.track
        let tint = ArtworkTint.color(track?.artworkColor) ?? Theme.surface3
        let hasCanvas = canvas != nil
        GeometryReader { geo in
            ZStack(alignment: .top) {
                PlayerStyle.page.ignoresSafeArea()
                canvasLayer
                PlayerOffset(state: drag) {
                    ScrollView {
                        VStack(spacing: 0) {
                            if hasCanvas {
                                canvasTopSection(geo: geo, track: track)
                            } else {
                                artworkTopSection(geo: geo, track: track, tint: tint)
                            }
                            cards(track: track, tint: tint)
                        }
                        .padding(.bottom, 40)
                        .frame(minHeight: geo.size.height, alignment: .top)
                    }
                    .scrollIndicators(.hidden)
                    .onScrollGeometryChange(for: CGFloat.self) { geometry in
                        geometry.contentOffset.y + geometry.contentInsets.top
                    } action: { _, offset in
                        scroll.update(offset: offset)
                    }
                }
                CompactPlayerHeader(state: scroll, hidden: showLyrics)
                    .zIndex(5)
                if showLyrics, let lyrics, let track {
                    LyricsView(lyrics: lyrics, tint: tint, track: track) {
                        withAnimation(.easeInOut(duration: 0.28)) { showLyrics = false }
                    }
                    .transition(.move(edge: .bottom))
                    .zIndex(10)
                }
            }
            .onTapGesture {
                guard hasCanvas, !showLyrics, scroll.atTop else { return }
                toggleControls()
            }
            .simultaneousGesture(dismissGesture(height: geo.size.height))
        }
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                if let v = remoteVolume.current {
                    RemoteVolumeBanner(name: v.name, value: v.value)
                        .padding(.top, 6)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                ToastOverlay()
            }
        }
        .task(id: track?.id) { await loadLyrics(track) }
        .task(id: track?.id) { await loadCanvas(track) }
        .onChange(of: track?.id) { _, _ in
            showLyrics = false
            controlsHidden = false
        }
        .onChange(of: canvas) { _, url in if url == nil { controlsHidden = false } }
        .sheet(isPresented: $showQueue) {
            Group {
                if Playback(model: model).isRemote { RemoteQueueView() } else { QueueView() }
            }
        }
        .appSheets(model)
        .sheet(isPresented: $model.showDevices) { DevicesSheet() }
        .actionSheet($songMenu)
        .confirmationDialog("Sleep timer", isPresented: $showSleep, titleVisibility: .visible) {
            ForEach([5, 15, 30, 45, 60], id: \.self) { m in Button("\(m) minutes") { now.setSleep(minutes: m); model.say("Sleep timer set") } }
            Button("End of song") { now.sleepAtEnd(); model.say("Sleeping at the end of this song") }
            if now.hasSleep { Button("Turn off timer", role: .destructive) { now.setSleep(minutes: nil) } }
        }
        .onChange(of: track == nil) { _, empty in if empty { dismiss() } }
    }

    // MARK: - Backgrounds

    @ViewBuilder private var canvasLayer: some View {
        ZStack {
            if let canvas {
                CanvasBackdrop(url: canvas)
                    .ignoresSafeArea()
                    .transition(.opacity)
                CanvasShade()
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: canvas)
    }

    /// The top part's colour, scrolling with the cover, title and controls. The solid strip
    /// above it fills the rubber-band gap and the status bar so no black shows.
    private func topBackdrop(tint: Color) -> some View {
        ZStack(alignment: .top) {
            Rectangle()
                .fill(tint.opacity(0.9))
                .frame(height: 600)
                .offset(y: -600)
            LinearGradient(colors: [tint.opacity(0.9), tint.opacity(0.35), PlayerStyle.page], startPoint: .top, endPoint: .bottom)
        }
    }

    // MARK: - Top sections

    /// Without a Canvas: the cover, title, scrubber and controls as before.
    private func artworkTopSection(geo: GeometryProxy, track: Track?, tint: Color) -> some View {
        VStack(spacing: 0) {
            topHeader(track)
            Color.clear.frame(height: 52)
            ArtworkSwipeView(track: track, screenWidth: geo.size.width)
                .padding(.horizontal, 24)
            Color.clear.frame(height: 58)
            titleRow(track, compact: false)
                .padding(.leading, 24)
                .padding(.trailing, 18)
                .modifier(CompactHeaderTrigger(scroll: scroll, headerBottom: geo.safeAreaInsets.top + CompactPlayerHeader.height))
            PlayerScrubber()
            errorMessage
            PlayerTransportControls()
                .padding(.horizontal, 13)
                .padding(.bottom, 10)
            PlayerBottomRow { Haptics.tap(); showQueue = true }
        }
        .padding(.bottom, 8)
        .background {
            topBackdrop(tint: tint)
                .animation(.easeInOut(duration: 0.6), value: track?.id)
        }
    }

    /// With a Canvas: the fixed video fills the screen behind everything; the header sits at the
    /// top, the title row and controls sit near the bottom, and the cards scroll over the video.
    private func canvasTopSection(geo: GeometryProxy, track: Track?) -> some View {
        VStack(spacing: 0) {
            topHeader(track)
            Spacer(minLength: 0)
            titleRow(track, compact: true)
                .padding(.leading, 24)
                .padding(.trailing, 18)
                .modifier(CompactHeaderTrigger(scroll: scroll, headerBottom: geo.safeAreaInsets.top + CompactPlayerHeader.height))
            if controlsHidden {
                LiveProgressLine(height: 3)
                    .padding(.horizontal, 24)
                    .padding(.top, 44)
                    .padding(.bottom, 34)
                    .transition(.opacity)
            } else {
                VStack(spacing: 0) {
                    PlayerScrubber()
                    errorMessage
                    PlayerTransportControls()
                        .padding(.horizontal, 13)
                        .padding(.bottom, 10)
                    PlayerBottomRow { Haptics.tap(); showQueue = true }
                }
                .padding(.bottom, 8)
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .offset(y: 46)),
                    removal: .opacity.combined(with: .offset(y: 46))
                ))
            }
        }
        .frame(height: controlsHidden ? geo.size.height : max(geo.size.height - 32, 0), alignment: .top)
    }

    @ViewBuilder private var errorMessage: some View {
        if let message = model.player.errorMessage {
            Text(message).font(.system(size: 13)).foregroundStyle(Theme.text2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.bottom, 10)
                .accessibilityIdentifier("playerError")
        }
    }

    @ViewBuilder private func cards(track: Track?, tint: Color) -> some View {
        if let lyrics, !(lyrics.synced ?? []).isEmpty || lyrics.plain != nil {
            LyricsCard(lyrics: lyrics, tint: tint, track: track) {
                Haptics.tap()
                withAnimation(.easeOut(duration: 0.3)) { showLyrics = true }
            }
            .padding(.horizontal, PlayerStyle.sidePadding)
        }
        if let track, let artistId = track.artists.first(where: { $0.id != nil })?.id {
            NowArtistCard(artistId: artistId)
                .padding(.horizontal, PlayerStyle.sidePadding)
                .padding(.top, PlayerStyle.cardGap)
        }
        if let track {
            CreditsCard(track: track)
                .padding(.horizontal, PlayerStyle.sidePadding)
                .padding(.top, PlayerStyle.cardGap)
        }
        if !Playback(model: model).isRemote {
            UpNextCard {
                Haptics.tap()
                showQueue = true
            }
            .padding(.horizontal, PlayerStyle.sidePadding)
            .padding(.top, PlayerStyle.cardGap)
        }
    }

    // MARK: - Header

    private func topHeader(_ track: Track?) -> some View {
        HStack(spacing: 0) {
            Button {
                Haptics.tap()
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            Spacer(minLength: 4)
            Text(headerTitle)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button {
                presentSongMenu(track)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(track == nil)
            .accessibilityLabel("More")
            .accessibilityIdentifier("playerMore")
        }
        .padding(.horizontal, 14)
        .frame(height: 50)
        .padding(.top, 2)
    }

    private func presentSongMenu(_ track: Track?) {
        guard let track else { return }
        Haptics.tap()
        let place = [track.artistLine, track.album?.title ?? ""].filter { !$0.isEmpty }.joined(separator: " • ")
        songMenu = PresentedActionSheet(
            header: ActionSheetHeader(artwork: track.artworkUrl, title: track.title, subtitle: place.isEmpty ? nil : place),
            items: model.songMenu(track, SongMenuOptions(extra: [model.sleepItem()]))
        )
    }

    private var headerTitle: String {
        let now = Playback(model: model)
        return now.contextTitle ?? contextLabel
    }

    private var contextLabel: String {
        switch Playback(model: model).contextType {
        case "playlist": "Playing from playlist"
        case "album": "Playing from album"
        case "artist": "Playing from artist"
        case "liked": "Playing from Liked Songs"
        case "mix": "Playing from mix"
        case "search": "Playing from search"
        case "radio": "Playing radio"
        default: "Now playing"
        }
    }

    // MARK: - Title row

    private func titleRow(_ track: Track?, compact: Bool) -> some View {
        HStack(alignment: .center, spacing: compact ? 12 : 8) {
            if compact {
                ArtworkView(path: track?.artworkUrl, size: 48, shape: .rounded)
            }
            VStack(alignment: .leading, spacing: compact ? 2 : 3) {
                Text(track?.title ?? "")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .contentShape(Rectangle())
                    .onTapGesture { openTrack(track) }
                    .accessibilityIdentifier("nowPlayingTitle")
                if compact {
                    HStack(spacing: 5) {
                        if track?.isExplicit == true { ExplicitBadge() }
                        Text(track?.artistLine ?? "")
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.text2)
                            .lineLimit(1)
                    }
                } else {
                    Button {
                        if let id = track?.artists.first(where: { $0.id != nil })?.id { model.openFromSheet(.artist(id)) }
                    } label: {
                        Text(track?.artistLine ?? "").font(.system(size: 17)).foregroundStyle(Theme.text2).lineLimit(1)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(track?.artists.contains(where: { $0.id != nil }) != true)
                }
            }
            Spacer(minLength: 4)
            if let track {
                SaveButton(track: track, size: 30)
            }
        }
    }

    private func openTrack(_ track: Track?) {
        guard let track else { return }
        if let albumId = track.album?.id {
            model.openFromSheet(.album(albumId))
        } else if let artistId = track.artists.first(where: { $0.id != nil })?.id {
            model.openFromSheet(.artist(artistId))
        }
    }

    private func toggleControls() {
        Haptics.tap()
        withAnimation(.easeInOut(duration: 0.25)) {
            controlsHidden.toggle()
        }
    }

    // MARK: - Gestures, loading

    private func dismissGesture(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                let d = drag
                guard !d.isDismissing, !showLyrics else { return }
                if !d.dragDecided {
                    d.dragDecided = true
                    let dx = abs(value.translation.width)
                    let dy = abs(value.translation.height)
                    d.dismissingDrag = dy >= dx && value.translation.height > 0 && scroll.atTop
                }
                guard d.dismissingDrag else { return }
                d.offset = max(0, value.translation.height)
            }
            .onEnded { value in
                let d = drag
                let active = d.dismissingDrag
                d.dragDecided = false
                d.dismissingDrag = false
                guard active, !d.isDismissing, !showLyrics else { return }
                let threshold = max(110, height * 0.18)
                let flick = d.offset > 30 && value.predictedEndTranslation.height > max(threshold * 1.7, 240)
                if d.offset > threshold || flick {
                    d.isDismissing = true
                    Haptics.tap()
                    withAnimation(.easeIn(duration: 0.2)) {
                        d.offset = height + 160
                    }
                    Task {
                        try? await Task.sleep(for: .milliseconds(190))
                        guard !Task.isCancelled else { return }
                        dismiss()
                    }
                } else {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                        d.offset = 0
                    }
                }
            }
    }

    private func loadCanvas(_ track: Track?) async {
        canvas = nil
        guard let track, let api = model.api, api.demo == nil, UserDefaults.standard.object(forKey: "canvas") as? Bool ?? true else { return }
        // A first look can queue the render; ask again a little later.
        for wait in [0.0, 8.0, 20.0] {
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled else { return }
            guard let info: CanvasInfo = try? await api.send("GET", "/api/tracks/\(track.id)/canvas") else { return }
            if info.status == "ready", let url = info.url { canvas = api.url(url); return }
            if info.status != "pending" { return }
        }
    }

    private func loadLyrics(_ track: Track?) async {
        lyrics = nil
        guard let track, let api = model.api else { return }
        lyrics = try? await api.lyrics(track.id)
    }
}
