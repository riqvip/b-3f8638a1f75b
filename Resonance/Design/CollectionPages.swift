import SwiftUI
import UIKit

/// Scroll-driven state for a collection page, kept in its own observable so a scroll tick only
/// re-renders the small header pieces that read a property — never the page body or its list.
@Observable
final class PageScroll {
    /// Content offset from the top of the list content (0 at the list's content top; negative
    /// while pulling past it). Pages with the hidden Find row rest at `topOffset` instead.
    var offset: CGFloat = 0
    /// How far the top bar's solid tint has filled in, 0...1.
    var solid: Double = 0
    /// Title and compact play button appear once the big play button has scrolled under the bar.
    var compact = false
    /// The in-flow chips row reached the top bar and its pinned copy is showing.
    var chipsPinned = false
    /// Opacity/slide progress of the hidden "Find on this page" field, 0...1.
    var findReveal: Double = 0

    /// The offset that corresponds to the page's landing position: the hidden find row height
    /// on pages with Find, 0 otherwise. Keeps the tint anchored while the field opens.
    @ObservationIgnored let topOffset: CGFloat
    /// Height of the hidden find row above the header (0 on pages without Find).
    @ObservationIgnored let findOffset: CGFloat

    @ObservationIgnored var barBottom: CGFloat = 0
    @ObservationIgnored private var coverMaxY: CGFloat = 0
    @ObservationIgnored private var coverHeight: CGFloat = 0
    @ObservationIgnored private var playMaxY: CGFloat = 0
    @ObservationIgnored private var hasCover = false
    @ObservationIgnored private var hasPlay = false
    @ObservationIgnored private var titleMaxY: CGFloat = 0
    @ObservationIgnored private var titleHeight: CGFloat = 0
    @ObservationIgnored private var hasTitle = false

    init(topOffset: CGFloat = 0, findOffset: CGFloat = 0) {
        self.topOffset = topOffset
        self.findOffset = findOffset
    }

    func setOffset(_ next: CGFloat) {
        if next != offset { offset = next }
        guard findOffset > 0 else { return }
        let reveal = Double(max(0, min(1, 1 - next / findOffset)))
        if abs(reveal - findReveal) > 0.002 { findReveal = reveal }
    }

    func measureBar(bottom: CGFloat) {
        if bottom != barBottom {
            barBottom = bottom
            refreshBar()
        }
    }

    func measureCover(_ frame: CGRect) {
        coverMaxY = frame.maxY
        coverHeight = frame.height
        hasCover = true
        refreshBar()
    }

    func measurePlay(_ frame: CGRect) {
        playMaxY = frame.maxY
        hasPlay = true
        refreshBar()
    }

    func measureTitle(_ frame: CGRect) {
        titleMaxY = frame.maxY
        titleHeight = frame.height
        hasTitle = true
        refreshBar()
    }

    /// The bar fills from when the cover is half hidden behind it until the big play button
    /// has just gone under it. Pages without cover/play (Made for you) use their title instead.
    private func refreshBar() {
        guard barBottom > 0 else { return }
        let coverY: CGFloat
        let coverH: CGFloat
        let playY: CGFloat
        if hasCover, hasPlay, coverHeight > 0 {
            coverY = coverMaxY
            coverH = coverHeight
            playY = playMaxY
        } else if hasTitle, titleHeight > 0 {
            coverY = titleMaxY
            coverH = titleHeight
            playY = titleMaxY
        } else {
            return
        }
        let gap = max(0, playY - coverY)
        let span = max(1, gap + coverH / 2)
        let raw = (playY - barBottom) / span
        let nextSolid = Double(min(1, max(0, 1 - raw)))
        if abs(nextSolid - solid) > 0.001 { solid = nextSolid }
        let nextCompact = playY <= barBottom
        if nextCompact != compact { compact = nextCompact }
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

    /// In light mode the header wash is the tint at 42% over the pale surface; the solid bar
    /// uses the same blended colour so it doesn't jump dark once it finishes filling.
    static func barFill(_ tint: Color, scheme: ColorScheme) -> Color {
        guard scheme == .light else { return tint }
        let ui = UIColor(tint)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        let base = UIColor(Color(hex: "#f6f6f6"))
        var br: CGFloat = 0, bg: CGFloat = 0, bb: CGFloat = 0, ba: CGFloat = 0
        base.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
        let f: CGFloat = 0.42
        return Color(.sRGB, red: Double(r * f + br * (1 - f)), green: Double(g * f + bg * (1 - f)),
                     blue: Double(b * f + bb * (1 - f)), opacity: 1)
    }
}

extension View {
    /// Tracks the list's content offset for the tint, bar fill, find field and chips pin.
    func trackCollectionScroll(_ scroll: PageScroll) -> some View {
        coordinateSpace(.named("collectionScroll"))
            .scrollEdgeEffectHidden(true, for: .top)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, offset in
                scroll.setOffset(offset)
            }
    }

    /// Tracks the page cover's screen frame, so the bar fill starts when half of it is gone.
    func trackCollectionCover(_ scroll: PageScroll) -> some View {
        onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { _, frame in
            scroll.measureCover(frame)
        }
    }

    /// Fallback anchor for pages without a cover/play header (Made for you).
    func trackCollectionTitle(_ scroll: PageScroll) -> some View {
        onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { _, frame in
            scroll.measureTitle(frame)
        }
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

/// The page's solid bar fill behind the status area and top bar. Opacity follows scroll, no blur;
/// at 1 it is a fully opaque tint matching the header's darkened artwork colour.
private struct CollectionBarFill: View {
    let tint: Color
    let scroll: PageScroll
    var selecting: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Rectangle()
            .fill(CollectionStyle.barFill(tint, scheme: scheme))
            .opacity(selecting ? 1 : scroll.solid)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
    }
}

/// The page's floating header: native glass back circle, compact centred title and compact
/// play button. The title and compact play only exist once the big play button has scrolled
/// completely under the opaque bar, so two play buttons are never visible together.
struct CollectionTopBar: View {
    let title: String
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
            CollectionBarFill(tint: tint, scroll: scroll, selecting: selecting)
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.frame(in: .global).maxY
        } action: { _, maxY in
            scroll.measureBar(bottom: maxY)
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

/// A row of glass chips. In flow it reports when it reaches the top bar; the page draws a
/// pinned copy under the bar so it stays visible while songs scroll beneath it.
struct CollectionChipsRow<Content: View>: View {
    let scroll: PageScroll
    var overlay = false
    var background: Color = CollectionStyle.bg
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                content
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 16)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        .background {
            if overlay {
                Rectangle().fill(background)
            }
        }
        .modifier(ChipsPinModifier(scroll: scroll, inFlow: !overlay))
    }
}

private struct ChipsPinModifier: ViewModifier {
    let scroll: PageScroll
    let inFlow: Bool

    func body(content: Content) -> some View {
        if inFlow {
            content
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.frame(in: .global).minY
                } action: { _, y in
                    guard scroll.barBottom > 0 else { return }
                    let pinned = y <= scroll.barBottom + 0.5
                    if pinned != scroll.chipsPinned { scroll.chipsPinned = pinned }
                }
                .accessibilityHidden(scroll.chipsPinned)
                .allowsHitTesting(!scroll.chipsPinned)
        } else {
            content
        }
    }
}

/// The pinned copy of the chips row, shown directly under the top bar once the in-flow row
/// reaches it. Opaque bar tint behind it hides the songs scrolling underneath.
struct PinnedChipsOverlay<Content: View>: View {
    let scroll: PageScroll
    let tint: Color
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .top) {
            if scroll.chipsPinned {
                CollectionChipsRow(scroll: scroll, overlay: true, background: CollectionStyle.barFill(tint, scheme: scheme)) {
                    content
                }
                .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
        }
        .animation(.easeInOut(duration: 0.15), value: scroll.chipsPinned)
    }
}

/// The action row: save/download/⋯ on the left, shuffle and the 48 pt play button on the right.
struct PageActionRow<Leading: View>: View {
    let playing: Bool
    var playEnabled = true
    var scroll: PageScroll?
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
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .global)
                    } action: { _, frame in
                        scroll?.measurePlay(frame)
                    }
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
            let on = try await model.downloads.toggle(kind, id)
            model.say(on ? "Downloading \(title)" : "Removed from this iPhone")
        } catch {
            model.say("Couldn't change the download: \(error.localizedDescription)")
        }
    }
}
