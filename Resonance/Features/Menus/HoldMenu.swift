import SwiftUI

// Holding a card, row or tile opens the same bottom sheet as its ⋯ button and as holding a song
// (owner, 2026-12-25): iOS's own menu lifted the row over the list and looked like another app.

/// A button that can also be held: every one inside a `holdMenu` needs it. A normal `Button` keeps the
/// touch to itself, so holding it did the same as a tap (seen on the iPhone, build 123). With a plain tap
/// gesture the hold wins and lists still scroll, as in `TrackRow`.
struct HoldableButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Tappable(configuration: configuration) }

    private struct Tappable: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .opacity(enabled ? 1 : 0.5)
                .contentShape(Rectangle())
                .onTapGesture { if enabled { configuration.trigger() } }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { if enabled { configuration.trigger() } }
        }
    }
}

extension PrimitiveButtonStyle where Self == HoldableButtonStyle {
    static var holdable: HoldableButtonStyle { HoldableButtonStyle() }
}

private struct HoldMenu: ViewModifier {
    let header: ActionSheetHeader
    let items: () -> [MenuItem]
    @State private var shown: PresentedActionSheet?

    func body(content: Content) -> some View {
        content
            .onLongPressGesture(minimumDuration: 0.45, perform: open)
            .accessibilityAction(named: "More options", open)
            .actionSheet($shown)
    }

    private func open() {
        let list = items()
        guard !list.isEmpty else { return }
        Haptics.firm()
        shown = PresentedActionSheet(header: header, items: list)
    }
}

/// The menu of an album, artist, playlist, mix or folder, read when it opens.
private struct CollectionHoldMenu: ViewModifier {
    @Environment(AppModel.self) private var model
    let target: CollectionTarget
    let title: String
    var songs: [Track]?
    var play: (() -> MenuItem)?
    var extra: [MenuItem]

    func body(content: Content) -> some View {
        content.modifier(HoldMenu(header: target.sheetHeader(title: title)) {
            model.collectionMenu(target, title: title, songs: songs, play: play?()) + extra
        })
    }
}

extension CollectionTarget {
    /// The cover, name and kind at the top of its sheet.
    func sheetHeader(title: String) -> ActionSheetHeader {
        switch self {
        case .album(let a):
            ActionSheetHeader(artwork: a.artworkUrl, title: title,
                              subtitle: [a.kindLabel, a.artistLine].filter { !$0.isEmpty }.joined(separator: " · "))
        case .artist(_, _, let artwork): ActionSheetHeader(artwork: artwork, title: title, subtitle: "Artist")
        case .playlist(let p): ActionSheetHeader(artwork: p.artwork, title: title, subtitle: "Playlist")
        case .mix(let m): ActionSheetHeader(artwork: m.artworkUrls.first, title: title, subtitle: "Mix")
        case .liked: ActionSheetHeader(artwork: "liked:", title: title, subtitle: "Playlist")
        case .local, .clips: ActionSheetHeader(artwork: nil, title: title, subtitle: "Playlist")
        case .chart(let list): ActionSheetHeader(artwork: list.first?.artworkUrl, title: title, subtitle: "Chart")
        case .folder: ActionSheetHeader(artwork: nil, title: title, subtitle: "Folder")
        }
    }
}

extension View {
    /// Holding the view opens the app's sheet with these items (none: nothing happens).
    func holdMenu(_ header: ActionSheetHeader, items: @escaping () -> [MenuItem]) -> some View {
        modifier(HoldMenu(header: header, items: items))
    }

    /// Holding the view opens the collection's menu, as its ⋯ does on its own page.
    func holdMenu(_ target: CollectionTarget, title: String, songs: [Track]? = nil,
                  play: (() -> MenuItem)? = nil, extra: [MenuItem] = []) -> some View {
        modifier(CollectionHoldMenu(target: target, title: title, songs: songs, play: play, extra: extra))
    }
}
