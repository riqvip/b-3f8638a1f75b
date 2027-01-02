import SwiftUI
import UIKit

/// Scroll-driven state for a collection page, kept in its own observable so a scroll tick only
/// re-renders the small header pieces that read a property — never the page body or its list.
///
/// Everything follows from the scroll offset and the header's height. Rows are not asked where
/// they are: a list throws its header row away when it is scrolled far quickly, and the bar then
/// kept the last answer (a half-drawn bar over the songs, seen on the phone 2026-12-23).
@Observable
final class PageScroll {
    /// Content offset from the top of the list content (0 at the list's content top; negative
    /// while pulling past it). Pages with the hidden Find row rest at `topOffset` instead.
    private(set) var offset: CGFloat = 0
    /// How far the dark fade behind the top bar has come in, 0...1.
    private(set) var solid: Double = 0
    /// Title and compact play button appear once the fade has covered the big play button.
    private(set) var compact = false
    /// The chips have reached their place under the title and float there.
    private(set) var chipsPinned = false
    /// How far the fade reaches down past the floating chips, 0...1.
    private(set) var tail: Double = 0
    /// Opacity/slide progress of the hidden "Find on this page" field, 0...1.
    private(set) var findReveal: Double = 0

    // The scroll bar (`ListScrollBar`).
    /// 0 at the top of the list, 1 at its end.
    private(set) var progress: CGFloat = 0
    /// The share of the list on screen.
    private(set) var visibleShare: CGFloat = 1
    private(set) var barVisible = false

    /// The offset that corresponds to the page's landing position: the hidden find row height
    /// on pages with Find, 0 otherwise. Keeps the tint anchored while the field opens.
    @ObservationIgnored let topOffset: CGFloat
    /// Height of the hidden find row above the header (0 on pages without Find).
    @ObservationIgnored let findOffset: CGFloat
    /// The list's own scroll view, for the scroll bar.
    @ObservationIgnored weak var scrollView: UIScrollView?

    /// The header, whose last thing is the big play button (or the title on pages without one).
    @ObservationIgnored private var headerHeight: CGFloat = 0
    /// Where in the header the fade starts: the middle of the cover.
    @ObservationIgnored private var fadeStart: CGFloat = 0
    @ObservationIgnored private var holding = false
    @ObservationIgnored private var hideBar: Task<Void, Never>?

    init(topOffset: CGFloat = 0, findOffset: CGFloat = 0) {
        self.topOffset = topOffset
        self.findOffset = findOffset
    }

    func setMetrics(_ m: LibraryScrollMetrics) {
        let next = m.offsetY + m.topInset
        let moved = abs(next - offset) > 0.5
        if next != offset { offset = next }
        if findOffset > 0 {
            let reveal = Double(max(0, min(1, 1 - next / findOffset)))
            if abs(reveal - findReveal) > 0.002 { findReveal = reveal }
        }
        let at = m.progress
        if at != progress { progress = at }
        let share = m.contentHeight > 0 ? min(1, m.containerHeight / m.contentHeight) : 1
        if abs(share - visibleShare) > 0.001 { visibleShare = share }
        refreshBar()
        if moved { showBar() }
    }

    func setHeader(height: CGFloat, fadeStart: CGFloat) {
        guard height != headerHeight || fadeStart != self.fadeStart else { return }
        headerHeight = height
        self.fadeStart = fadeStart
        refreshBar()
    }

    private func refreshBar() {
        guard headerHeight > 0 else { return }
        // Offsets at which the fade starts, and at which it has covered the play button.
        let from = max(topOffset, topOffset + fadeStart - CollectionStyle.topBarHeight)
        let covered = topOffset + headerHeight - CollectionStyle.coveredLine
        let nextSolid = Double(min(1, max(0, (offset - from) / max(1, covered - from))))
        if abs(nextSolid - solid) > 0.001 || (nextSolid != solid && (nextSolid == 0 || nextSolid == 1)) { solid = nextSolid }
        let nextCompact = offset >= covered
        if nextCompact != compact { compact = nextCompact }
        let pin = topOffset + headerHeight + CollectionStyle.chipsTop - CollectionStyle.chipsPinned
        let nextPinned = offset >= pin
        if nextPinned != chipsPinned { chipsPinned = nextPinned }
        let nextTail = Double(min(1, max(0, (offset - pin) / 40)))
        if nextTail != tail { tail = nextTail }
    }

    // MARK: Scroll bar

    private func showBar() {
        // Short lists don't need one.
        guard visibleShare < 0.5 else { return }
        if !barVisible { barVisible = true }
        moved = .now
        guard !holding, hideBar == nil else { return }
        hideBar = Task { [weak self] in
            while let rest = self.map({ 1.2 - $0.moved.duration(to: .now).seconds }), rest > 0 {
                try? await Task.sleep(for: .seconds(rest))
                guard !Task.isCancelled else { return }
            }
            self?.hideBar = nil
            if self?.holding == false { self?.barVisible = false }
        }
    }
    /// When the list last moved. A scroll says so with every picture: one timer waits for all of them.
    @ObservationIgnored private var moved = ContinuousClock.now

    func holdBar(_ on: Bool) {
        holding = on
        hideBar?.cancel()
        hideBar = nil
        if !on { showBar() }
    }

    /// Moves the list to a point between its top (0) and its end (1).
    func scroll(to progress: CGFloat) {
        guard let view = scrollView else { return }
        let inset = view.adjustedContentInset
        let room = max(0, view.contentSize.height + inset.top + inset.bottom - view.bounds.height)
        view.setContentOffset(CGPoint(x: view.contentOffset.x, y: room * min(1, max(0, progress)) - inset.top), animated: false)
    }

    /// The row right under the floating chips.
    func topRow() -> Int? {
        guard let list = scrollView as? UICollectionView else { return nil }
        let y = list.contentOffset.y + list.adjustedContentInset.top + CollectionStyle.pinnedHeight + 12
        return list.indexPathForItem(at: CGPoint(x: list.bounds.midX, y: y))?.item
    }
}

/// Shared pieces for playlist, album, Liked Songs, mix and YouTube playlist pages, sized from
/// the reference recordings (402 pt wide screen: 1 pt = 1.791 px).
nonisolated enum CollectionStyle {
    private static func dynamic(_ dark: String, _ light: String) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .light ? UIColor(Color(hex: light)) : UIColor(Color(hex: dark)) })
    }

    static let bg = Theme.surface
    /// Chips and round controls on the dark page (#242424 in the recording).
    static let chip = dynamic("#242424", "#e4e4e4")
    static let rowHeight: CGFloat = 64
    static let coverCorner: CGFloat = 4

    static let barHeight: CGFloat = 48
    static let barTopPadding: CGFloat = 2
    /// Height of the floating top bar below the safe area.
    static let topBarHeight: CGFloat = barHeight + barTopPadding
    /// Down to here the fade behind the top bar is solid: the big play button is out of sight
    /// once it has gone under this line.
    static let coveredLine: CGFloat = topBarHeight - 12
    /// The chips: space above them in the page, their height, and where they float once pinned.
    static let chipsTop: CGFloat = 16
    static let chipHeight: CGFloat = 32
    static let chipsPinned: CGFloat = topBarHeight + 8
    /// Everything that floats at the top once the page has scrolled.
    static let pinnedHeight: CGFloat = chipsPinned + chipHeight
    static let findFieldHeight: CGFloat = 40
    /// Hidden find row above the header: top clearance for the bar, the field, then a gap.
    static let findRowHeight: CGFloat = topBarHeight + findFieldHeight + 12

    /// The page cover: 248 pt on a 402 pt screen, scaled with the screen width.
    static func coverSide(_ width: CGFloat) -> CGFloat {
        min(280, max(200, (width * 0.617).rounded()))
    }

    static func tint(_ hex: String?, fallback: String = "#3a3a3a") -> Color {
        ArtworkTint.color(hex) ?? ArtworkTint.color(fallback) ?? Color(hex: fallback)
    }

    /// The top bar over the songs: the page's tint, a step darker so it stays behind them (in the
    /// light theme a pale one, under dark text).
    static func bar(_ tint: Color, light: Bool) -> Color {
        tint.mix(with: bg, by: light ? 0.62 : 0.3)
    }
}

extension View {
    /// Tracks the list's scrolling for the tint, the fade, the find field, the chips and the bar.
    func trackCollectionScroll(_ scroll: PageScroll) -> some View {
        coordinateSpace(.named("collectionScroll"))
            .scrollEdgeEffectHidden(true, for: .top)
            // iOS's scroll bar starts under the floating bar, not behind it.
            .contentMargins(.top, CollectionStyle.topBarHeight, for: .scrollIndicators)
            .onScrollGeometryChange(for: LibraryScrollMetrics.self) { geometry in
                LibraryScrollMetrics(geometry)
            } action: { _, metrics in
                scroll.setMetrics(metrics)
            }
    }

    /// On the page's header, whose last thing is the big play button: its height says when the
    /// fade has covered that button. `cover` is the picture's size (0 when there is none).
    func trackCollectionHeader(_ scroll: PageScroll, cover: CGFloat = 0) -> some View {
        onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { height in
            scroll.setHeader(height: height, fadeStart: cover > 0 ? 16 + cover / 2 : 0)
        }
        .background { ScrollViewFinder { scroll.scrollView = $0 } }
    }
}

/// The cover-coloured wash behind a page: scrolls up with the content while the solid bar
/// takes over at the top. Stays anchored while the Find field opens above the header.
struct PageTintLayer: View {
    let tint: Color
    let scroll: PageScroll
    var height: CGFloat = 560

    var body: some View {
        HeaderTint(tint: tint, height: height)
            .offset(y: -max(scroll.offset - scroll.topOffset, 0))
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
    }
}

/// The cover-coloured header wash: strongest near the top and gone by about 520 pt.
struct HeaderTint: View {
    let tint: Color
    var height: CGFloat = 560
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let strength: Double = scheme == .light ? 0.42 : 1
        LinearGradient(stops: [
            .init(color: tint.opacity(0.78 * strength), location: 0),
            .init(color: tint.opacity(1.0 * strength), location: 0.10),
            .init(color: tint.opacity(0.93 * strength), location: 0.25),
            .init(color: tint.opacity(0.62 * strength), location: 0.52),
            .init(color: tint.opacity(0.26 * strength), location: 0.78),
            .init(color: tint.opacity(0), location: 1),
        ], startPoint: .top, endPoint: .bottom)
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .allowsHitTesting(false)
    }
}

/// The fade behind the status bar and the top bar, in the cover's colour like the wash it takes
/// over from. It comes in while the header scrolls away, is solid behind the title, and ends above
/// the floating chips, so songs show through their glass.
private struct CollectionFade: View {
    let tint: Color
    let scroll: PageScroll
    var selecting: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let bg = CollectionStyle.bar(tint, light: scheme == .light)
        let line = CollectionStyle.coveredLine
        let tail = CGFloat(scroll.tail)
        VStack(spacing: 0) {
            bg.frame(height: line)
            LinearGradient(stops: [
                .init(color: bg, location: 0),
                .init(color: bg.opacity(0.84), location: 0.16),
                .init(color: bg.opacity(0.42), location: 0.38),
                .init(color: bg.opacity(0.22), location: 0.68),
                .init(color: bg.opacity(0), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            .frame(height: 26 + 50 * tail)
        }
        .background(alignment: .top) { bg.frame(height: 200).offset(y: -200) }
        .opacity(selecting ? 1 : scroll.solid)
        .allowsHitTesting(false)
    }
}

/// The page's floating header: native glass back circle, compact centred title and compact
/// play button. The title and compact play only exist once the fade has covered the big play
/// button, so two play buttons are never visible together.
struct CollectionTopBar: View {
    let title: String
    /// The page's colour, the same as its `PageTintLayer`.
    let tint: Color
    let scroll: PageScroll
    var playing = false
    var playEnabled = true
    var onPlay: (() -> Void)?
    var selecting = false
    var onDoneSelecting: (() -> Void)?
    let onBack: () -> Void

    var body: some View {
        ZStack {
            CompactBarTitle(title: title, scroll: scroll, selecting: selecting)
            HStack(spacing: 0) {
                Button {
                    Haptics.tap()
                    onBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .frame(width: 44, height: 44)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                Spacer(minLength: 0)
                if let onDoneSelecting, selecting {
                    Button {
                        Haptics.tap()
                        onDoneSelecting()
                    } label: {
                        Text("Done")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Theme.text)
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .glassEffect(.regular.interactive(), in: .capsule)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Done")
                } else if let onPlay {
                    CompactBarPlayButton(scroll: scroll, playing: playing, enabled: playEnabled, action: onPlay)
                }
            }
            .padding(.horizontal, 16)
        }
        .frame(height: CollectionStyle.barHeight)
        .padding(.top, CollectionStyle.barTopPadding)
        .background(alignment: .top) {
            CollectionFade(tint: tint, scroll: scroll, selecting: selecting)
        }
        .animation(.easeInOut(duration: 0.2), value: selecting)
    }
}

private struct CompactBarTitle: View {
    let title: String
    let scroll: PageScroll
    let selecting: Bool

    var body: some View {
        ZStack {
            if scroll.compact && !selecting {
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .padding(.horizontal, 72)
                    .frame(maxWidth: .infinity)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: scroll.compact)
        .animation(.easeInOut(duration: 0.2), value: selecting)
    }
}

private struct CompactBarPlayButton: View {
    let scroll: PageScroll
    let playing: Bool
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        ZStack {
            if scroll.compact {
                PlayButton(playing: playing, size: 44, action: action)
                    .disabled(!enabled)
                    // Fade in with the title, vanish immediately on scroll back so it can never
                    // overlap the big play button peeking out from under the bar.
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: scroll.compact)
    }
}

/// The page's row of glass chips. It scrolls up with the page until it's under the title; from
/// there `PinnedChipsOverlay` shows the same row in the same place, floating over the songs.
struct CollectionChipsRow<Content: View>: View {
    let scroll: PageScroll
    @ViewBuilder var content: Content

    var body: some View {
        ChipsStrip { content }
            .padding(.top, CollectionStyle.chipsTop)
            .padding(.bottom, 12)
            .modifier(HiddenWhen(scroll: scroll, pinned: true))
    }
}

/// The floating copy of the chips, always there but only shown once the row above has reached it:
/// the two swap in one frame, in the same place, so nothing jumps.
struct PinnedChipsOverlay<Content: View>: View {
    let scroll: PageScroll
    @ViewBuilder var content: Content

    var body: some View {
        ChipsStrip { content }
            .padding(.top, CollectionStyle.chipsPinned)
            .modifier(HiddenWhen(scroll: scroll, pinned: false))
    }
}

private struct ChipsStrip<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // Together in one container iOS works out the glass once, not for every chip.
            GlassEffectContainer(spacing: 0) {
                HStack(spacing: 8) { content }
            }
            .padding(.horizontal, 16)
            .frame(height: CollectionStyle.chipHeight)
        }
        // A pressed glass chip grows past the row: don't cut it off.
        .scrollClipDisabled()
        .frame(maxWidth: .infinity)
        .frame(height: CollectionStyle.chipHeight)
    }
}

private struct HiddenWhen: ViewModifier {
    let scroll: PageScroll
    let pinned: Bool

    func body(content: Content) -> some View {
        let hidden = scroll.chipsPinned == pinned
        content
            .opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden)
            .accessibilityHidden(hidden)
            .animation(nil, value: hidden)
    }
}

/// The action row: save/download/⋯ on the left, shuffle and the 48 pt play button on the right.
struct PageActionRow<Leading: View>: View {
    let playing: Bool
    var playEnabled = true
    let onPlay: () -> Void
    @ViewBuilder var leading: Leading

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) { leading }
            Spacer(minLength: 8)
            HStack(spacing: 12) {
                ShuffleButton()
                PlayButton(playing: playing, size: 48, action: onPlay)
                    .disabled(!playEnabled)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
    }
}

/// The hidden "Find on this page" row above a collection header: a top clearance equal to the
/// floating bar, the field, then a gap before the header. The page rests with it scrolled out
/// of view; pulling down brings it in (See `CollectionFindField`).
struct CollectionFindRow: View {
    let scroll: PageScroll
    @Binding var text: String
    let onCancel: () -> Void

    var body: some View {
        let reveal = scroll.findReveal
        VStack(spacing: 0) {
            Color.clear.frame(height: CollectionStyle.topBarHeight)
            CollectionFindField(text: $text, onCancel: onCancel)
                .padding(.horizontal, 16)
            Color.clear.frame(height: 12)
        }
        .frame(maxWidth: .infinity)
        .frame(height: CollectionStyle.findRowHeight)
        .opacity(reveal)
        .offset(y: CGFloat(1 - reveal) * -8)
        .allowsHitTesting(reveal > 0.5)
        .accessibilityHidden(reveal < 0.5)
    }
}

/// Spotify's "Find on this page" input in native glass. Focus shows Cancel; clearing with the
/// × restores the list, Cancel clears and hides the field.
struct CollectionFindField: View {
    @Binding var text: String
    let onCancel: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.text2)
                TextField("Find on this page", text: $text)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.text)
                    .tint(Theme.accent)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .submitLabel(.search)
                    .onSubmit { focused = false }
                    .accessibilityLabel("Find on this page")
                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(Theme.text2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 12)
            .frame(height: CollectionStyle.findFieldHeight)
            .glassEffect(.regular, in: .rect(cornerRadius: 10))
            if focused || !text.isEmpty {
                Button {
                    text = ""
                    focused = false
                    onCancel()
                } label: {
                    Text("Cancel")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel")
            }
        }
        .frame(height: CollectionStyle.findFieldHeight)
    }
}

/// The end of a playlist: how many songs, how long, and how many the server has (as albums do).
struct ListEndStats: View {
    let result: CollectionListResult
    let durationMs: Int
    @AppStorage("serverMarks") private var serverMarks = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Format.songsAndLength(result.all.count, ms: durationMs)).font(.system(size: 13)).foregroundStyle(Theme.text2)
            if serverMarks, result.playableCount > 0 {
                ServerCountLabel(have: result.onServer, total: result.playableCount)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 18)
        .padding(.bottom, 32)
    }
}

/// The back button while a page is still loading or couldn't load: these pages hide the system's
/// navigation bar, so they need their own.
struct LoadingBackButton: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ArtistBackButton { dismiss() }
            .padding(.leading, 16)
            .padding(.top, 4)
    }
}

/// "12 of 40 on server", matching the web's playlist and album count line.
struct ServerCountLabel: View {
    let have: Int
    let total: Int

    var body: some View {
        Label("\(have.formatted()) of \(total.formatted()) on server", systemImage: "server.rack")
            .font(.system(size: 12))
            .foregroundStyle(Theme.text2)
            .accessibilityLabel("\(have.formatted()) of \(total.formatted()) on server")
    }
}

/// The 24 pt round owner/artist/channel picture before an information-bearing owner line.
struct OwnerAvatar: View {
    var artwork: String? = nil
    var symbol = "person.fill"

    var body: some View {
        if let artwork {
            ArtworkView(path: artwork, size: 24, shape: .circle, symbol: symbol)
        } else {
            Circle()
                .fill(Theme.text.opacity(0.14))
                .frame(width: 24, height: 24)
                .overlay {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.text2)
                }
        }
    }
}

/// The download toggle on a page's action row (22 pt icon, 40 x 44 target), matching
/// `DownloadButton`'s behaviour and wording.
struct PageDownloadButton: View {
    @Environment(AppModel.self) private var model
    let kind: String
    let id: String?
    var title: String
    /// Puts something that isn't in the library there first; its ID, or nil when that failed.
    var add: (() async -> String?)?
    @State private var confirmRemove = false
    @State private var busy = false

    var body: some View {
        let s = model.downloads.state(kind, id)
        let done = s.wanted && s.total > 0 && s.stored >= s.total
        Button {
            Haptics.tap()
            if s.wanted { confirmRemove = true } else { Task { await toggle() } }
        } label: {
            ZStack {
                if s.wanted && !done {
                    Circle().stroke(Theme.text2.opacity(0.6), lineWidth: 2).frame(width: 20, height: 20)
                    Circle().trim(from: 0, to: s.total > 0 ? Double(s.stored) / Double(s.total) : 0.02)
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 20, height: 20)
                    Image(systemName: "arrow.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.accent)
                } else {
                    Image(systemName: done ? "arrow.down.circle.fill" : "arrow.down.circle")
                        .font(.system(size: 23, weight: .regular))
                        .foregroundStyle(done ? Theme.accent : Theme.text2)
                }
            }
            .frame(width: 40, height: 44)
            .opacity(busy ? 0.5 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityLabel(s.wanted ? (done ? "Downloaded" : "Downloading \(s.stored) of \(s.total)") : "Download")
        .accessibilityIdentifier("downloadButton")
        .confirmationDialog("Remove from this iPhone?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove download", role: .destructive) { Task { await toggle() } }
        } message: {
            Text("You won't be able to play \(title) offline.")
        }
    }

    private func toggle() async {
        busy = true
        defer { busy = false }
        do {
            var what = id
            if let add {
                what = await add()
                if what == nil { return }
            }
            let on = try await model.downloads.toggle(kind, what)
            let waitWifi = on && !Downloads.allowCellular() && Connectivity.shared.onCellular
            model.say(on ? (waitWifi ? "Will download \(title) on Wi-Fi" : "Downloading \(title)") : "Removed from this iPhone")
        } catch {
            model.say("Couldn't change the download: \(error.localizedDescription)")
        }
    }
}
