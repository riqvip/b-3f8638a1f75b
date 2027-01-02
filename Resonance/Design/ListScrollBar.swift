import SwiftUI
import UIKit

/// What the scroll bar of a long song list says while it's held: the date, letter or artist the
/// list is at, following the list's sort. Pure, so every sort can be unit-tested.
nonisolated enum ListScrubLabel {
    static func label(sort: String?, row: SongRowItem, locale: Locale = .current, timeZone: TimeZone = .current) -> String? {
        let t = row.track
        switch sort {
        case "title": return LibraryScrubber.initial(t.title)
        case "album": return LibraryScrubber.initial(t.album?.title ?? "")
        case "artist":
            let name = t.artists.first?.name ?? ""
            return name.isEmpty ? "#" : name
        case "released": return t.album?.year.map(String.init)
        case "duration": return t.durationMs.map { Format.time(Double($0) / 1000) }
        case "plays":
            let n = t.playCount ?? 0
            return "\(n.formatted(.number.locale(locale))) \(n == 1 ? "play" : "plays")"
        default: return LibraryScrubber.monthYear(row.addedAt, locale: locale, timeZone: timeZone)
        }
    }
}

/// Where the thin bar sits: between `top` and `bottom` of a `height` tall page.
nonisolated struct ScrollBarTrack: Equatable, Sendable {
    var height: CGFloat
    var top: CGFloat
    var bottom: CGFloat
    /// The share of the list on screen.
    var visible: CGFloat

    var length: CGFloat { max(1, height - top - bottom) }
    var thumb: CGFloat { min(length, max(44, length * min(1, max(0, visible)))) }
    var room: CGFloat { max(1, length - thumb) }
    func y(_ progress: CGFloat) -> CGFloat { top + room * min(1, max(0, progress)) }
}

/// Finds the list's own scroll view from a view inside it, so the bar can move the list exactly.
struct ScrollViewFinder: UIViewRepresentable {
    let found: (UIScrollView) -> Void

    func makeUIView(context: Context) -> Probe { Probe(found) }
    func updateUIView(_ view: Probe, context: Context) {}

    final class Probe: UIView {
        private let found: (UIScrollView) -> Void

        init(_ found: @escaping (UIScrollView) -> Void) {
            self.found = found
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var view = superview
            while let v = view {
                if let scroll = v as? UIScrollView { return found(scroll) }
                view = v.superview
            }
        }
    }
}

/// The scroll bar of playlists and Liked Songs: iOS's thin bar while scrolling, kept between the
/// top buttons and the bottom bar. Held, it gets thicker, moves the list and says where it is.
struct ListScrollBar: View {
    let scroll: PageScroll
    /// The label for the song at the top of the list.
    let label: (Int) -> String?
    /// How many rows come before the first song.
    let leading: Int
    let count: Int

    @State private var held = false
    @State private var start: CGFloat = 0
    @State private var text: String?

    var body: some View {
        GeometryReader { geo in
            let track = ScrollBarTrack(height: geo.size.height, top: CollectionStyle.pinnedHeight + 6, bottom: 10,
                                       visible: scroll.visibleShare)
            if scroll.barVisible || held {
                HStack(spacing: 14) {
                    if held, let text {
                        Text(text)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .frame(maxWidth: 240)
                            .fixedSize(horizontal: true, vertical: false)
                            .glassEffect(.regular, in: .capsule)
                            .allowsHitTesting(false)
                    }
                    Capsule()
                        .fill(Theme.text.opacity(held ? 0.82 : 0.5))
                        .frame(width: held ? 8 : 3, height: track.thumb)
                        .padding(.trailing, 3)
                        .frame(width: 22, height: track.thumb + 24, alignment: .trailing)
                        .contentShape(Rectangle())
                        .gesture(drag(track))
                        .accessibilityLabel("Scroll bar")
                        .accessibilityIdentifier("listScrollBar")
                }
                .frame(height: track.thumb + 24)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .offset(y: track.y(scroll.progress) - 12)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: scroll.barVisible)
        .animation(.easeOut(duration: 0.15), value: held)
        .allowsHitTesting(scroll.barVisible || held)
    }

    private func drag(_ track: ScrollBarTrack) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                if !held {
                    held = true
                    start = scroll.progress
                    scroll.holdBar(true)
                    Haptics.tap()
                }
                scroll.scroll(to: start + value.translation.height / track.room)
                say()
            }
            .onEnded { _ in
                held = false
                text = nil
                scroll.holdBar(false)
            }
    }

    private func say() {
        guard count > 0 else { return }
        let row = (scroll.topRow() ?? leading) - leading
        let next = label(min(count - 1, max(0, row)))
        if next != text {
            text = next
            Haptics.selection()
        }
    }
}
