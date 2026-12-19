import SwiftUI

/// How a lyric line looks in the tinted card and the full-screen lyrics: sung lines are white
/// (fading with distance above the current line), upcoming lines are dimmed white (fading out
/// below). Spotify draws upcoming lines black on a bright colour, but Resonance keeps artwork
/// tints dark (ArtworkTint) so white text stays readable, and black would vanish on them.
enum LyricAppearance {
    static func style(index: Int, current: Int) -> (Color, Double) {
        guard current >= 0 else { return (Theme.text, 1) }
        if index <= current {
            let distance = current - index
            if distance <= 4 { return (Theme.text, 1) }
            return (Theme.text, max(0.08, 1 - Double(distance - 4) * 0.4))
        }
        let distance = index - current
        if distance <= 3 { return (Theme.text, 0.5) }
        if distance == 4 { return (Theme.text, 0.25) }
        return (Theme.text, 0)
    }
}

/// A few lines around the current one on the cover's colour; tap for the full lyrics.
struct LyricsCard: View {
    @Environment(AppModel.self) private var model
    let lyrics: Lyrics
    let tint: Color
    let track: Track?
    var open: () -> Void
    @State private var current = -1

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button {
                Haptics.tap()
                open()
            } label: {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Lyrics")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                        .padding(.trailing, 76)
                    lyricsWindow
                }
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: 340, maxHeight: 340, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: PlayerStyle.cardRadius, style: .continuous).fill(tint))
                .contentShape(RoundedRectangle(cornerRadius: PlayerStyle.cardRadius, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lyricsCard")
            HStack(spacing: 8) {
                if let track {
                    Menu {
                        MenuItemsView(items: model.shareItems("track", track.id))
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Color.black.opacity(0.22)))
                    }
                    .accessibilityLabel("Share \(track.title)")
                }
                Button {
                    Haptics.tap()
                    open()
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.black.opacity(0.22)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open lyrics")
            }
            .padding(.top, 16)
            .padding(.trailing, 16)
        }
        .background(alignment: .topLeading) {
            let synced = lyrics.synced ?? []
            if !synced.isEmpty {
                LyricPositionTracker(lines: synced) { current = $0 }
                    .id(track?.id ?? "")
            }
        }
    }

    @ViewBuilder private var lyricsWindow: some View {
        let synced = lyrics.synced ?? []
        if synced.isEmpty {
            let lines = (lyrics.plain ?? "").split(separator: "\n").prefix(6).map { String($0) }
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line.isEmpty ? "♪" : line)
                            .font(.system(size: 24, weight: .bold))
                            .lineSpacing(1)
                            .foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .offset(y: -18)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            .mask(lyricsMask)
        } else {
            let start = max(0, current - 2)
            let end = min(synced.count, max(start + 1, current + 5))
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(synced[start..<end].enumerated()), id: \.offset) { offset, line in
                        let index = start + offset
                        let style = LyricAppearance.style(index: index, current: current)
                        Text(line.text.isEmpty ? "♪" : line.text)
                            .font(.system(size: 24, weight: .bold))
                            .lineSpacing(1)
                            .foregroundStyle(style.0.opacity(style.1))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .offset(y: -18)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            .mask(lyricsMask)
        }
    }

    private var lyricsMask: some View {
        LinearGradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: .black, location: 0.17),
            .init(color: .black, location: 0.84),
            .init(color: .clear, location: 1),
        ], startPoint: .top, endPoint: .bottom)
    }
}

/// Full-screen lyrics on the cover's colour: big bold lines, the current line highlighted, and
/// the compact player controls at the bottom. Slides back down to the player.
struct LyricsView: View {
    @Environment(AppModel.self) private var model
    let lyrics: Lyrics
    let tint: Color
    let track: Track
    var close: () -> Void

    @State private var drag = PlayerDragObserver()
    @State private var atTop = true
    @State private var current = -1
    @State private var songMenu: PresentedActionSheet?

    var body: some View {
        let player = Playback(model: model)
        let synced = lyrics.synced ?? []
        GeometryReader { geo in
            ZStack {
                tint.ignoresSafeArea()
                VStack(spacing: 0) {
                    header(player: player)
                        .safeAreaPadding(.top)
                    lyricsScroll(synced: synced, current: current)
                    LyricsBottomControls(track: track)
                        .safeAreaPadding(.bottom)
                }
            }
            .background(alignment: .topLeading) {
                if !synced.isEmpty {
                    LyricPositionTracker(lines: synced) { current = $0 }
                        .id(track.id)
                }
            }
            .modifier(DragOffsetModifier(state: drag))
            .simultaneousGesture(dismissGesture(height: geo.size.height))
        }
        .actionSheet($songMenu)
        .accessibilityIdentifier("lyricsView")
    }

    private func header(player: Playback) -> some View {
        let menuTrack = player.track ?? track
        return HStack(spacing: 0) {
            IconButton(symbol: "chevron.down", size: 22, tint: Theme.text, label: "Close") {
                Haptics.tap()
                close()
            }
            .frame(width: 44, height: 44)
            Spacer(minLength: 4)
            VStack(spacing: 2) {
                Text(track.title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(track.artistLine)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text.opacity(0.8))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                presentSongMenu(menuTrack)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
    }

    private func presentSongMenu(_ song: Track) {
        Haptics.tap()
        let place = [song.artistLine, song.album?.title ?? ""].filter { !$0.isEmpty }.joined(separator: " • ")
        songMenu = PresentedActionSheet(
            header: ActionSheetHeader(artwork: song.artworkUrl, title: song.title, subtitle: place.isEmpty ? nil : place),
            items: model.songMenu(song, SongMenuOptions(extra: [model.sleepItem()]))
        )
    }

    @ViewBuilder private func lyricsScroll(synced: [LyricLine], current: Int) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if synced.isEmpty {
                        Text(lyrics.plain ?? "")
                            .font(.system(size: 24, weight: .bold))
                            .lineSpacing(2)
                            .foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ForEach(Array(synced.enumerated()), id: \.offset) { i, line in
                            let style = LyricAppearance.style(index: i, current: current)
                            Text(line.text.isEmpty ? "♪" : line.text)
                                .font(.system(size: 24, weight: .bold))
                                .lineSpacing(1)
                                .foregroundStyle(style.0.opacity(style.1))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(i)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    Playback(model: model).seek(to: Double(line.ms) / 1000)
                                    Haptics.selection()
                                }
                                .accessibilityAddTraits(.isButton)
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 32)
                .padding(.bottom, 48)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            .mask(
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.06),
                    .init(color: .black, location: 0.9),
                    .init(color: .clear, location: 1),
                ], startPoint: .top, endPoint: .bottom)
            )
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, offset in
                let top = offset <= 1
                if atTop != top { atTop = top }
            }
            .onAppear {
                if current >= 0 { proxy.scrollTo(current, anchor: UnitPoint(x: 0.5, y: 0.44)) }
            }
            .onChange(of: current) { _, line in
                guard line >= 0 else { return }
                withAnimation(.easeInOut(duration: 0.45)) { proxy.scrollTo(line, anchor: UnitPoint(x: 0.5, y: 0.44)) }
            }
        }
    }

    private func dismissGesture(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                let d = drag
                guard !d.isDismissing else { return }
                if !d.dragDecided {
                    d.dragDecided = true
                    let dx = abs(value.translation.width)
                    let dy = abs(value.translation.height)
                    d.dismissingDrag = dy > dx && value.translation.height > 0 && atTop
                }
                guard d.dismissingDrag else { return }
                d.offset = max(0, value.translation.height)
            }
            .onEnded { value in
                let d = drag
                let active = d.dismissingDrag
                d.dragDecided = false
                d.dismissingDrag = false
                guard active, !d.isDismissing else { return }
                let threshold = max(110, height * 0.16)
                let flick = d.offset > 30 && value.predictedEndTranslation.height > max(threshold * 1.7, 240)
                if d.offset > threshold || flick {
                    d.isDismissing = true
                    Haptics.tap()
                    withAnimation(.easeIn(duration: 0.2)) { d.offset = height + 160 }
                    Task {
                        try? await Task.sleep(for: .milliseconds(180))
                        guard !Task.isCancelled else { return }
                        close()
                    }
                } else {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) { d.offset = 0 }
                }
            }
    }
}

/// Only the drag offset wrapper observes the swipe-down offset, so dragging the full-screen
/// lyrics doesn't rebuild the lyric list every frame.
private struct DragOffsetModifier: ViewModifier {
    let state: PlayerDragObserver

    func body(content: Content) -> some View {
        content
            .offset(y: state.offset)
            .scrollDisabled(state.offset > 0 || state.isDismissing)
    }
}

/// The compact scrubber, times, play button and share menu under the full-screen lyrics.
struct LyricsBottomControls: View {
    @Environment(AppModel.self) private var model
    let track: Track
    @State private var scrubbing: Double?
    @State private var scrubCommit: Task<Void, Never>?

    var body: some View {
        let player = Playback(model: model)
        if player.isRemote {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in controls(player) }
        } else {
            controls(player)
        }
    }

    private func controls(_ player: Playback) -> some View {
        let duration = max(player.duration, 1)
        let position = min(scrubbing ?? player.position, duration)
        return VStack(spacing: 10) {
            VStack(spacing: 0) {
                ThinSlider(
                    value: Binding(
                        get: { position },
                        set: { v in
                            scrubbing = v
                            scrubCommit?.cancel()
                            scrubCommit = Task {
                                try? await Task.sleep(for: .seconds(0.8))
                                guard !Task.isCancelled, let s = scrubbing else { return }
                                player.seek(to: s)
                                scrubbing = nil
                            }
                        }
                    ),
                    range: 0...duration,
                    trackHeight: 3,
                    knobSize: 10,
                    fill: Theme.text,
                    track: Color.white.opacity(0.28),
                    label: "Position",
                    hitHeight: 16
                ) { editing in
                    if !editing, let s = scrubbing {
                        scrubCommit?.cancel()
                        player.seek(to: s)
                        scrubbing = nil
                        Haptics.selection()
                    }
                }
                HStack {
                    Text(Format.time(position)).monospacedDigit()
                    Spacer()
                    Text("-" + Format.time(max(0, duration - position))).monospacedDigit()
                }
                .font(.system(size: 12))
                .foregroundStyle(Theme.text.opacity(0.78))
            }
            ZStack {
                PlayerPlayButton(
                    playing: player.isPlaying,
                    buffering: player.isBuffering,
                    size: 64,
                    identifier: "lyricsPlayPause"
                ) { player.toggle() }
                HStack {
                    Spacer()
                    Menu {
                        MenuItemsView(items: model.shareItems("track", track.id))
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 21, weight: .medium))
                            .foregroundStyle(Theme.text)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Share \(track.title)")
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .transaction { $0.disablesAnimations = true }
    }
}
