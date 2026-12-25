import SwiftUI

/// Scroll state is observed by a tiny object, so scrolling updates the compact header instead of
/// rebuilding the whole Now playing screen.
@Observable
final class PlayerScrollObserver {
    private(set) var atTop = true
    /// How far the page is pulled past its top.
    private(set) var pulled: CGFloat = 0
    /// The Canvas has scrolled off the screen (it pauses).
    private(set) var pastCanvas = false
    var showCompact = false

    func update(offset: CGFloat, screen: CGFloat) {
        let top = offset <= 1
        if atTop != top { atTop = top }
        let over = max(0, -offset)
        if pulled != over { pulled = over }
        let past = offset > screen + 60
        if pastCanvas != past { pastCanvas = past }
    }

    /// Set from the big progress bar's position: the compact header shows only once that bar has
    /// scrolled up to where the header's own line is, so there are never two.
    func setCompact(_ compact: Bool) {
        if showCompact != compact { showCompact = compact }
    }
}

/// The swipe-down-to-close drag is kept here; only the offset wrapper observes it per frame.
@Observable
final class PlayerDragObserver {
    var offset: CGFloat = 0
    var dragDecided = false
    var dismissingDrag = false
    var isDismissing = false
}

struct PlayerOffset<Content: View>: View {
    let state: PlayerDragObserver
    let content: Content

    init(state: PlayerDragObserver, @ViewBuilder content: () -> Content) {
        self.state = state
        self.content = content()
    }

    var body: some View {
        content
            .offset(y: state.offset)
            .scrollDisabled(state.offset > 0 || state.isDismissing)
    }
}

/// The position slider and times. Observes playback position here, so only this view refreshes
/// four times a second, not the whole screen.
struct PlayerScrubber: View {
    @Environment(AppModel.self) private var model
    let scroll: PlayerScrollObserver
    /// Where the compact header's line is on the screen.
    let headerLine: CGFloat
    @State private var scrubbing: Double?
    @State private var scrubCommit: Task<Void, Never>?

    var body: some View {
        let now = Playback(model: model)
        if now.isRemote {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in row(now) }
        } else {
            row(now)
        }
    }

    private func row(_ now: Playback) -> some View {
        let duration = max(now.duration, 1)
        let value = min(scrubbing ?? now.position, duration)
        return VStack(spacing: 4) {
            ThinSlider(
                value: Binding(get: { value }, set: { v in
                    scrubbing = v
                    scrubCommit?.cancel()
                    scrubCommit = Task {
                        try? await Task.sleep(for: .seconds(0.8))
                        guard !Task.isCancelled, let s = scrubbing else { return }
                        now.seek(to: s)
                        scrubbing = nil
                    }
                }),
                range: 0...duration,
                trackHeight: 4,
                knobSize: 10,
                fill: Theme.text,
                track: Color.white.opacity(0.2),
                label: "Position",
                hitHeight: 16
            ) { editing in
                if !editing, let s = scrubbing {
                    scrubCommit?.cancel()
                    now.seek(to: s)
                    scrubbing = nil
                    Haptics.selection()
                }
            }
            .modifier(CompactHeaderTrigger(scroll: scroll, headerLine: headerLine))
            HStack {
                Text(Format.time(value)).monospacedDigit()
                Spacer()
                RemainingTime(position: value, duration: duration)
            }
            .font(.system(size: 12)).foregroundStyle(Theme.text2)
        }
        .padding(.top, 18)
        .padding(.bottom, 12)
        // Inset like the title row; the split from NowPlayingView had lost this, so the bar and
        // times ran into the screen edges.
        .padding(.horizontal, 24)
        .transaction { $0.disablesAnimations = true }
    }
}

/// The time on the right: the song's length, or what's left of it. A tap switches between them
/// on every device (web `Timeline`, the `time_remaining` preference).
struct RemainingTime: View {
    @Environment(AppModel.self) private var model
    let position: Double
    let duration: Double
    @AppStorage("timeRemaining") private var remaining = false

    var body: some View {
        Button {
            Haptics.selection()
            remaining.toggle()
            model.preferences.setTimeRemaining(remaining)
        } label: {
            Text(remaining ? "-" + Format.time(max(0, duration - position)) : Format.time(duration))
                .monospacedDigit()
                // Bigger to the finger than to the eye, without moving anything.
                .padding(.leading, 36)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -12)
        .accessibilityLabel(remaining ? "Show total duration" : "Show time remaining")
        .accessibilityIdentifier("remainingTime")
    }
}

/// Shuffle, previous, play/pause, next and repeat. Toggles switch instantly, with no symbol
/// crossfade or implicit animation.
struct PlayerTransportControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let now = Playback(model: model)
        HStack(spacing: 0) {
            Button {
                Haptics.selection()
                now.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(now.shuffle ? Theme.accent : Color.white.opacity(0.55))
                    .contentTransition(.identity)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .transaction { $0.animation = nil; $0.disablesAnimations = true }
            .accessibilityLabel(now.shuffle ? "Shuffle on" : "Shuffle off")
            Spacer(minLength: 0)
            Button {
                Haptics.tap()
                now.previous()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Previous")
            Spacer(minLength: 0)
            PlayerPlayButton(
                playing: now.isPlaying,
                buffering: now.isBuffering,
                size: 64,
                identifier: "nowPlayingPlayPause"
            ) { now.toggle() }
            Spacer(minLength: 0)
            Button {
                Haptics.tap()
                now.next()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next")
            Spacer(minLength: 0)
            Button {
                Haptics.selection()
                now.cycleRepeat()
            } label: {
                Image(systemName: now.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(now.repeatMode == .off ? Color.white.opacity(0.55) : Theme.accent)
                    .contentTransition(.identity)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .transaction { $0.animation = nil; $0.disablesAnimations = true }
            .accessibilityLabel("Repeat \(now.repeatMode.rawValue)")
        }
        .frame(height: 64)
    }
}

/// The device button, AirPlay picker, share menu and queue button under the transport row.
struct PlayerBottomRow: View {
    @Environment(AppModel.self) private var model
    let openQueue: () -> Void

    var body: some View {
        let now = Playback(model: model)
        HStack(spacing: 0) {
            Button {
                Haptics.tap()
                model.showDevices = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: playerDeviceSymbol(now)).font(.system(size: 20, weight: .regular))
                    Text(playerDeviceName(now)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                }
                .foregroundStyle(Theme.accent)
                .frame(height: 44)
                .padding(.leading, 24)
                .padding(.trailing, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Devices")
            .accessibilityIdentifier("devicesButton")
            Spacer(minLength: 4)
            HStack(spacing: 4) {
                if !now.isRemote {
                    AirPlayButton().frame(width: 44, height: 44).accessibilityLabel("AirPlay and Bluetooth")
                }
                if let t = now.track {
                    Menu {
                        MenuItemsView(items: model.shareItems("track", t.id))
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(Theme.text)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Share \(t.title)")
                }
                Button {
                    Haptics.tap()
                    openQueue()
                } label: {
                    QueueGlyph()
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Queue")
                .accessibilityIdentifier("queueButton")
            }
            .padding(.trailing, 6)
        }
    }
}

/// The thin progress line that stays behind when the Canvas controls are hidden, and in the
/// compact pinned header. It refreshes on its own without rebuilding its parent.
struct LiveProgressLine: View {
    @Environment(AppModel.self) private var model
    var height: CGFloat = 3

    var body: some View {
        let now = Playback(model: model)
        if now.isRemote {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in line(now) }
        } else {
            line(now)
        }
    }

    private func line(_ now: Playback) -> some View {
        ProgressLine(
            progress: now.duration > 0 ? now.position / now.duration : 0,
            trackColor: Color.white.opacity(0.22),
            height: height
        )
    }
}

/// The artwork cover in the non-Canvas layout, with the horizontal swipe to skip songs isolated
/// in its own state so dragging it doesn't re-render Now playing.
struct ArtworkSwipeView: View {
    @Environment(AppModel.self) private var model
    let track: Track?
    let screenWidth: CGFloat
    @State private var swipe: CGFloat = 0

    var body: some View {
        ArtworkView(path: track?.artworkUrl, size: max(screenWidth - 48, 1), shape: .square)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 18, y: 8)
            .offset(x: swipe)
            .rotationEffect(.degrees(Double(swipe) / 60))
            // Not a SwiftUI drag: with one the page couldn't be scrolled from the cover.
            .gesture(SidewaysPan(right: true, left: true, changed: { swipe = $0 }) { x, speed, cancelled in
                if !cancelled, abs(x) > screenWidth * 0.28 || abs(x + speed * 0.2) > screenWidth * 0.6 {
                    Haptics.tap()
                    let now = Playback(model: model)
                    if x < 0 { now.next() } else { now.previous() }
                }
                withAnimation(.snappy) { swipe = 0 }
            })
            .accessibilityIdentifier("nowPlayingArtwork")
    }
}

/// The compact pinned header shown once the big progress bar has scrolled away. It has the page's
/// colour and fades out below its line, so the cards melt away under it.
struct CompactPlayerHeader: View {
    /// The song and the device, and the space under them down to the line.
    private static let row: CGFloat = 46
    private static let gap: CGFloat = 9
    /// The line's middle below the status bar: it takes over from the big bar at this height.
    static let line: CGFloat = row + gap + 1.5
    private static let fade: CGFloat = 34
    @Environment(AppModel.self) private var model
    let state: PlayerScrollObserver
    let hidden: Bool

    var body: some View {
        ZStack(alignment: .top) {
            if state.showCompact && !hidden {
                content
                    .safeAreaPadding(.top)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: state.showCompact)
    }

    private var content: some View {
        let now = Playback(model: model)
        let track = now.track
        return VStack(spacing: 0) {
            HStack(spacing: 2) {
                VStack(alignment: .leading, spacing: 2) {
                    (Text(track?.title ?? "").foregroundColor(Theme.text) +
                     Text(track.map { $0.artistLine.isEmpty ? "" : " · \($0.artistLine)" } ?? "").foregroundColor(Theme.text2))
                        .font(.system(size: 17))
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Image(systemName: playerDeviceSymbol(now)).font(.system(size: 12, weight: .semibold))
                        Text(playerDeviceName(now)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    }
                    .foregroundStyle(Theme.accent)
                }
                Spacer(minLength: 8)
                if let track {
                    SaveButton(track: track, size: 22)
                        .frame(width: 44, height: 44)
                }
                Button {
                    Haptics.tap()
                    now.toggle()
                } label: {
                    ZStack {
                        if now.isBuffering {
                            ProgressView().controlSize(.small).tint(Theme.text)
                        } else {
                            Image(systemName: now.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 19, weight: .bold))
                                .foregroundStyle(Theme.text)
                                .contentTransition(.identity)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .transaction { $0.animation = nil; $0.disablesAnimations = true }
                .accessibilityLabel(now.isPlaying ? "Pause" : "Play")
            }
            .padding(.leading, 16)
            .padding(.trailing, 11)
            .frame(height: Self.row)
            LiveProgressLine(height: 3)
                .padding(.horizontal, PlayerStyle.sidePadding)
                .padding(.top, Self.gap)
        }
        .background(alignment: .top) {
            VStack(spacing: 0) {
                PlayerStyle.page
                LinearGradient(colors: [PlayerStyle.page, PlayerStyle.page.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: Self.fade)
            }
            .padding(.bottom, -Self.fade)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
        }
    }
}

/// Watches playback position in a zero-size view and reports the current lyric line, so the
/// lyrics cards and full-screen lyrics only re-render when the line changes, not every tick.
struct LyricPositionTracker: View {
    @Environment(AppModel.self) private var model
    let lines: [LyricLine]
    let onChange: (Int) -> Void

    var body: some View {
        let now = Playback(model: model)
        if now.isRemote {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in mark(now) }
        } else {
            mark(now)
        }
    }

    private func mark(_ now: Playback) -> some View {
        let ms = Int((now.position + LyricAppearance.lead) * 1000)
        let current = lines.lastIndex(where: { $0.ms <= ms }) ?? -1
        return Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: current, initial: true) { _, line in onChange(line) }
    }
}

/// Reports whether the progress bar it's attached to has scrolled up to the compact header's
/// line. Only the yes/no answer is published, so scrolling doesn't re-render.
struct CompactHeaderTrigger: ViewModifier {
    let scroll: PlayerScrollObserver
    let headerLine: CGFloat

    func body(content: Content) -> some View {
        content.onGeometryChange(for: Bool.self) { proxy in
            proxy.frame(in: .global).midY < headerLine
        } action: { under in
            scroll.setCompact(under)
        }
    }
}

/// Keeps the Canvas at the top of the screen while the page is pulled past its top.
struct StaysOnBounce: ViewModifier {
    let scroll: PlayerScrollObserver

    func body(content: Content) -> some View { content.offset(y: -scroll.pulled) }
}
