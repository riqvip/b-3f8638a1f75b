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
    @State private var canvasFor: String?
    /// The song's video to open on YouTube.
    @State private var watch: WatchTarget?
    @AppStorage("watchVideo") private var showsWatchVideo = true
    @State private var controlsHidden = false
    @State private var scroll = PlayerScrollObserver()
    @State private var drag = PlayerDragObserver()
    @State private var remoteVolume = RemoteVolumeBannerState.shared

    var body: some View {
        @Bindable var model = model
        let now = Playback(model: model)
        let track = now.track
        let tint = ArtworkTint.color(track?.artworkColor) ?? Theme.surface3
        GeometryReader { geo in
            // Everything moves as one while it's swiped down, the background and the Canvas too.
            PlayerOffset(state: drag) {
                ZStack(alignment: .top) {
                    PlayerStyle.page.ignoresSafeArea()
                    ScrollView {
                        VStack(spacing: 0) {
                            if let canvas {
                                canvasTopSection(geo: geo, track: track, canvas: canvas)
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
                        scroll.update(offset: offset, screen: geo.size.height)
                    }
                    CompactPlayerHeader(state: scroll, hidden: showLyrics)
                        .zIndex(5)
                    if showLyrics, let lyrics, let track {
                        LyricsView(lyrics: lyrics, track: track) {
                            withAnimation(.easeInOut(duration: 0.28)) { showLyrics = false }
                        }
                        .transition(.move(edge: .bottom))
                        .zIndex(10)
                    }
                }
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
        .task(id: "\(track?.id ?? "")|\(model.devices.canvasChanges[track?.id ?? ""] ?? 0)") { await loadCanvas(track) }
        .onChange(of: track?.id) { _, _ in
            showLyrics = false
            controlsHidden = false
        }
        .onChange(of: canvas) { _, url in if url == nil { controlsHidden = false } }
        .sheet(isPresented: $showQueue) {
            QueueView()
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
            // The pill sits in the gap over the title, so the player looks the same without it.
            Color.clear.frame(height: 58)
                .overlay(alignment: .bottomLeading) {
                    watchButton.padding(.leading, 24).padding(.bottom, 9)
                }
            titleRow(track, compact: false)
                .padding(.leading, 24)
                .padding(.trailing, 18)
            PlayerScrubber(scroll: scroll, headerLine: geo.safeAreaInsets.top + CompactPlayerHeader.line)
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

    /// With a Canvas: the video fills the screen behind the header, title and controls, and
    /// scrolls away with them; the cards come after it on the plain page, as on the web.
    private func canvasTopSection(geo: GeometryProxy, track: Track?, canvas: URL) -> some View {
        let headerLine = geo.safeAreaInsets.top + CompactPlayerHeader.line
        let screen = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
        return VStack(spacing: 0) {
            topHeader(track)
            Spacer(minLength: 0)
            if !controlsHidden {
                watchButton
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 24)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
            titleRow(track, compact: true)
                .padding(.leading, 24)
                .padding(.trailing, 18)
            if controlsHidden {
                // Low on the screen and close together, so the picture has the room.
                LiveProgressLine(height: 3)
                    .modifier(CompactHeaderTrigger(scroll: scroll, headerLine: headerLine))
                    .padding(.horizontal, 24)
                    .padding(.top, 18)
                    .padding(.bottom, 39)
                    .transition(.opacity)
            } else {
                VStack(spacing: 0) {
                    PlayerScrubber(scroll: scroll, headerLine: headerLine)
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
        // Hidden controls: down to the very bottom of the screen, so no card shows under it.
        .frame(height: controlsHidden ? geo.size.height + geo.safeAreaInsets.bottom : max(geo.size.height - 32, 0), alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture {
            guard scroll.atTop else { return }
            toggleControls()
        }
        .background(alignment: .top) {
            CanvasBackdrop(url: canvas, scroll: scroll)
                .overlay { CanvasShade(low: controlsHidden) }
                .frame(height: screen)
                .offset(y: -geo.safeAreaInsets.top)
                .modifier(StaysOnBounce(scroll: scroll))
                .allowsHitTesting(false)
        }
        .transition(.opacity)
    }

    @ViewBuilder private var watchButton: some View {
        if showsWatchVideo, let watch { WatchVideoButton(target: watch).transition(.opacity) }
    }

    @ViewBuilder private var errorMessage: some View {
        if let message = Playback(model: model).errorMessage {
            Text(message).font(.system(size: 13)).foregroundStyle(Theme.text2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.bottom, 10)
                .accessibilityIdentifier("playerError")
        }
    }

    @ViewBuilder private func cards(track: Track?, tint: Color) -> some View {
        if let lyrics, !(lyrics.synced ?? []).isEmpty || lyrics.plain != nil {
            LyricsCard(lyrics: lyrics, track: track) {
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
        UpNextCard {
            Haptics.tap()
            showQueue = true
        }
        .padding(.horizontal, PlayerStyle.sidePadding)
        .padding(.top, PlayerStyle.cardGap)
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
            SlidingText(text: Text(headerTitle).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text),
                        id: headerTitle, repeats: false)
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
                SlidingText(text: Text(track?.title ?? "").font(.system(size: 24, weight: .bold)).foregroundStyle(Theme.text),
                            id: track?.id ?? "")
                    .contentShape(Rectangle())
                    .onTapGesture { openTrack(track) }
                    .accessibilityIdentifier("nowPlayingTitle")
                if compact {
                    HStack(spacing: 5) {
                        if track?.isExplicit == true { ExplicitBadge() }
                        SlidingText(text: Text(track?.artistLine ?? "").font(.system(size: 15)).foregroundStyle(Theme.text2),
                                    id: track?.id ?? "")
                    }
                } else {
                    Button {
                        if let id = track?.artists.first(where: { $0.id != nil })?.id { model.openFromSheet(.artist(id)) }
                    } label: {
                        SlidingText(text: Text(track?.artistLine ?? "").font(.system(size: 17)).foregroundStyle(Theme.text2),
                                    id: track?.id ?? "")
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
        if let album = track.album?.route {
            model.openFromSheet(album)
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
                        // Already off the screen: the cover goes without its own slide.
                        var plain = Transaction()
                        plain.disablesAnimations = true
                        withTransaction(plain) { model.showNowPlaying = false }
                    }
                } else {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                        d.offset = 0
                    }
                }
            }
    }

    private func loadCanvas(_ track: Track?) async {
        if canvasFor != track?.id {
            canvas = nil
            watch = nil
        }
        canvasFor = track?.id
        guard let track, let api = model.api else { return }
        if api.demo != nil {
            watch = WatchTarget(videoId: "demo", startMs: 0)
            return
        }
        // A first look can queue the render; ask again a little later. When it takes longer, the
        // server says so on the devices connection (`canvas_changed`).
        for wait in [0.0, 8.0, 20.0] {
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled else { return }
            guard let info: CanvasInfo = try? await api.send("GET", "/api/tracks/\(track.id)/canvas"), !Task.isCancelled else { return }
            if watch != info.watch { withAnimation(.easeOut(duration: 0.2)) { watch = info.watch } }
            if info.status == "ready", let url = info.url { canvas = api.url(url); return }
            if info.status != "pending" { canvas = nil; return }
        }
    }

    private func loadLyrics(_ track: Track?) async {
        lyrics = nil
        guard let track, let api = model.api else { return }
        for wait in [0.0, 5.0, 20.0] {
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled else { return }
            do { lyrics = try await api.lyrics(track.id); return } catch let error as APIError where error.status == 404 { return } catch {}
        }
    }
}
