import SwiftUI

/// How a lyric line looks, in the player's card and full screen, exactly as on the web: sung
/// lines light grey, the current one white, later ones dark. Every line can be read.
nonisolated enum LyricAppearance {
    static func color(index: Int, current: Int) -> Color {
        if index == current { return .white }
        return index < current ? .white.opacity(0.7) : .black.opacity(0.6)
    }

    /// Which line is being sung: a hair early reads better than late (as the web).
    static let lead = 0.15

    /// How far through line `index` the song is, 0...1 (web `lineProgress`).
    static func progress(_ lines: [LyricLine], index: Int, ms: Double) -> Double {
        guard lines.indices.contains(index) else { return 0 }
        let start = Double(lines[index].ms)
        let end = index + 1 < lines.count ? Double(lines[index + 1].ms) : start + 4000
        return min(1, max(0, (ms - start) / max(1, end - start)))
    }
}

/// A few lines around the current one on the cover's colour; tap for the full lyrics.
struct LyricsCard: View {
    @Environment(AppModel.self) private var model
    let lyrics: Lyrics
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
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                        .padding(.trailing, 76)
                    lyricsWindow
                }
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: 340, maxHeight: 340, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: PlayerStyle.cardRadius, style: .continuous)
                    .fill(LyricTint.color(track?.artworkColor)))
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
                            .foregroundStyle(.white)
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
                        .foregroundStyle(.white)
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

    /// The line before the current one, then as many whole lines as fit: none fades out or is
    /// cut in half.
    @ViewBuilder private var lyricsWindow: some View {
        let synced = lyrics.synced ?? []
        let lines = synced.isEmpty
            ? (lyrics.plain ?? "").split(separator: "\n").prefix(8).map(String.init)
            : synced.map(\.text)
        // `current` can still be the previous song's for a moment.
        let start = synced.isEmpty ? 0 : min(max(0, current - 1), max(0, lines.count - 1))
        WholeLines(spacing: 12) {
            ForEach(start..<min(lines.count, start + 8), id: \.self) { i in
                Text(lines[i].isEmpty ? "♪" : lines[i])
                    .font(.system(size: 24, weight: .bold))
                    .lineSpacing(1)
                    .foregroundStyle(synced.isEmpty ? .white : LyricAppearance.color(index: i, current: current))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Room for letters that reach out of their line, none for the next one.
        .clipShape(Rectangle().inset(by: -4))
        .animation(.easeOut(duration: 0.2), value: current)
    }
}

/// As many whole lines as fit, one under the other. The first that doesn't waits right under the
/// edge, where it is cut off, and comes up from there. Each line is measured once: trying eight
/// lines, then seven, then six … laid out thirty-six at every new one.
struct WholeLines: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let line = ProposedViewSize(width: bounds.width, height: nil)
        let places = Self.places(subviews.map { $0.sizeThatFits(line).height }, room: bounds.height, spacing: spacing)
        for (subview, y) in zip(subviews, places) {
            subview.place(at: CGPoint(x: bounds.minX, y: bounds.minY + y), anchor: .topLeading, proposal: line)
        }
    }

    /// Where lines of these heights start.
    nonisolated static func places(_ heights: [CGFloat], room: CGFloat, spacing: CGFloat) -> [CGFloat] {
        var y: CGFloat = 0
        var full = false
        return heights.enumerated().map { i, height in
            // One line always shows, however long it is.
            if !full, i > 0, y + height > room + 0.5 {
                full = true
                y = max(y, room + 8)
            }
            defer { y += height + spacing }
            return y
        }
    }
}

/// Draws a lyric line filled with white up to `progress`, in reading order: a line that wraps
/// fills its first row before its second, as on the web.
nonisolated struct LyricFill: TextRenderer {
    var progress: Double

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        let total = layout.reduce(0) { $0 + $1.typographicBounds.width }
        var left = total * progress
        for line in layout {
            let bounds = line.typographicBounds
            var dim = context
            dim.opacity = 0.7
            dim.draw(line)
            if left > 0 {
                var lit = context
                let rect = bounds.rect
                lit.clip(to: Path(CGRect(x: rect.minX - 2, y: rect.minY - 4, width: min(left, bounds.width) + 2, height: rect.height + 8)))
                lit.draw(line)
            }
            left -= bounds.width
        }
    }
}

/// The line being sung, filling as the song goes. Only this one view draws every frame.
private struct SungLine: View {
    @Environment(AppModel.self) private var model
    let lines: [LyricLine]
    let index: Int

    var body: some View {
        let now = Playback(model: model)
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !now.isPlaying)) { _ in
            let ms = (now.livePosition + LyricAppearance.lead) * 1000
            Text(lines[index].text.isEmpty ? "♪" : lines[index].text)
                .foregroundStyle(.white)
                .textRenderer(LyricFill(progress: LyricAppearance.progress(lines, index: index, ms: ms)))
        }
    }
}

/// Full-screen lyrics on the cover's colour: big bold lines, the current one filling as it's
/// sung, and the compact player controls at the bottom. Dragging the top down slides it back to
/// the player, wherever the lyrics are scrolled. Scrolling by hand pauses the following.
struct LyricsView: View {
    @Environment(AppModel.self) private var model
    let lyrics: Lyrics
    let track: Track
    var close: () -> Void

    @State private var drag = PlayerDragObserver()
    @State private var atTop = true
    @State private var current = -1
    @State private var songMenu: PresentedActionSheet?
    /// Off for a few seconds after a scroll by hand: the listener is reading ahead.
    @State private var following = true
    @State private var resume: Task<Void, Never>?

    var body: some View {
        let player = Playback(model: model)
        let synced = lyrics.synced ?? []
        GeometryReader { geo in
            ZStack {
                LyricTint.color(track.artworkColor).ignoresSafeArea()
                VStack(spacing: 0) {
                    header(player: player)
                        .safeAreaPadding(.top)
                    lyricsScroll(synced: synced, current: current, room: geo.size.height)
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
        .padding(.bottom, 6)
        .contentShape(Rectangle())
    }

    private func presentSongMenu(_ song: Track) {
        Haptics.tap()
        let place = [song.artistLine, song.album?.title ?? ""].filter { !$0.isEmpty }.joined(separator: " • ")
        songMenu = PresentedActionSheet(
            header: ActionSheetHeader(artwork: song.artworkUrl, title: song.title, subtitle: place.isEmpty ? nil : place),
            items: model.songMenu(song, SongMenuOptions(extra: [model.sleepItem()]))
        )
    }

    private func lyricsScroll(synced: [LyricLine], current: Int, room: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if synced.isEmpty {
                        Text(lyrics.plain ?? "")
                            .lineSpacing(6)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ForEach(Array(synced.enumerated()), id: \.offset) { i, line in
                            Group {
                                if i == current {
                                    SungLine(lines: synced, index: i)
                                } else {
                                    Text(line.text.isEmpty ? "♪" : line.text)
                                        .foregroundStyle(LyricAppearance.color(index: i, current: current))
                                }
                            }
                            .lineSpacing(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(i)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                Playback(model: model).seek(to: Double(line.ms) / 1000)
                                Haptics.selection()
                                follow()
                            }
                            .accessibilityAddTraits(.isButton)
                        }
                    }
                }
                .font(.system(size: 24, weight: .bold))
                .padding(.horizontal, 24)
                .padding(.top, 20)
                // Room for the last line to come up to where the current one sits.
                .padding(.bottom, synced.isEmpty ? 48 : room * 0.45)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            // Only takes the hard edge off where lines go under the header and the controls.
            .mask(
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 12)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 12)
                }
            )
            .overlay(alignment: .bottom) {
                if !following {
                    Button {
                        Haptics.tap()
                        follow()
                        withAnimation(.easeInOut(duration: 0.45)) { proxy.scrollTo(max(0, current), anchor: Self.place) }
                    } label: {
                        Label("Back to the current line", systemImage: "chevron.down")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 18)
                            .frame(height: 38)
                            .background(Capsule().fill(.white))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 14)
                    .transition(.opacity.combined(with: .offset(y: 8)))
                }
            }
            .animation(.easeOut(duration: 0.2), value: following)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, offset in
                let top = offset <= 1
                if atTop != top { atTop = top }
            }
            .onScrollPhaseChange { _, phase in
                guard !synced.isEmpty else { return }
                if phase == .interacting {
                    resume?.cancel()
                    following = false
                } else if phase == .idle, !following {
                    resume?.cancel()
                    resume = Task {
                        try? await Task.sleep(for: .seconds(5))
                        guard !Task.isCancelled else { return }
                        following = true
                    }
                }
            }
            .onAppear {
                if current >= 0 { proxy.scrollTo(current, anchor: Self.place) }
            }
            .onChange(of: current) { old, line in
                guard line >= 0, following else { return }
                // The first placing is a jump: the lyrics open on the current line.
                if old < 0 { return proxy.scrollTo(line, anchor: Self.place) }
                withAnimation(.easeInOut(duration: 0.45)) { proxy.scrollTo(line, anchor: Self.place) }
            }
            .onDisappear { resume?.cancel() }
        }
    }

    /// The current line sits a third of the way down, as on the web.
    private static let place = UnitPoint(x: 0.5, y: 0.33)

    private func follow() {
        resume?.cancel()
        following = true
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
                    // From the song's name at the top it closes wherever the lyrics are scrolled.
                    let fromHeader = value.startLocation.y < 64
                    d.dismissingDrag = dy > dx && value.translation.height > 0 && (atTop || fromHeader)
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
                    RemainingTime(position: position, duration: duration)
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
