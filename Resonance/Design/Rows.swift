import SwiftUI

/// One song in a list: 48 pt cover (or number), title, artists, the green saved check and the
/// ⋯ sheet button. 64 pt tall, as in the Spotify recordings.
struct TrackRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.editMode) private var editMode
    @AppStorage("serverMarks") private var serverMarks = true
    let track: Track
    var number: Int?
    var showArtwork = true
    /// Shown before the ⋯ button (Home's Recently played: length).
    var trailing: AnyView?
    var menu: SongMenuTarget?
    /// "clip" or "file" on their own pages, when it is only a backup for this song.
    var linked: String?
    var onTap: () -> Void
    /// Swiping left: takes the song out of the list it's in (see `removable`).
    var onRemove: (() -> Void)?
    @State private var shownMenu: PresentedActionSheet?

    var body: some View {
        // Whichever device plays it (batch 25).
        let now = Playback(model: model)
        let current = now.isCurrent(track.id)
        let stored = model.downloads.isStored(track.id)
        let failed = model.downloads.failed[track.id] != nil
        let saved = model.isSaved(track.id)
        // Offline, songs that aren't on the phone can't play.
        let unplayable = track.isUnavailable || (model.offline && !stored)
        HStack(spacing: 0) {
            HStack(spacing: 12) {
                if let number, !showArtwork {
                    Group {
                        if current && now.isPlaying {
                            Image(systemName: "waveform").symbolEffect(.variableColor.iterative, isActive: true).foregroundStyle(Theme.accent)
                        } else {
                            Text("\(number)").foregroundStyle(current ? Theme.accent : Theme.text2)
                        }
                    }
                    .font(.system(size: 15)).frame(width: 24)
                }
                if showArtwork { ArtworkView(path: track.artworkUrl, size: 48, shape: .rounded) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.system(size: 15))
                        .foregroundStyle(current ? Theme.accent : (unplayable ? Theme.text3 : Theme.text))
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        if stored {
                            Image(systemName: "arrow.down.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.accent)
                                .accessibilityLabel("Downloaded")
                        }
                        if failed {
                            Image(systemName: "exclamationmark.circle.fill").font(.system(size: 12)).foregroundStyle(.red)
                                .accessibilityLabel("Download failed")
                        }
                        if track.isExplicit { ExplicitBadge() }
                        if let linked {
                            Image(systemName: "link")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.text2.opacity(0.85))
                                .accessibilityLabel("Your \(linked) is linked: a backup for this song")
                        }
                        if serverMarks, track.cached == true {
                            // Web `CachedMark`: small grey server icon before the artist line.
                            Image(systemName: "server.rack")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.text2.opacity(0.85))
                                .accessibilityLabel("Stored on your server")
                        }
                        Text(track.artistLine).font(.system(size: 13)).foregroundStyle(Theme.text2).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
            }
            .contentShape(Rectangle())
            .onTapGesture { guard !unplayable else { return }; Haptics.tap(); onTap() }
            HStack(spacing: 8) {
                if saved {
                    // Web `AddButton` in a track list: the green check sits before the ⋯ menu and
                    // opens the same add-to-playlist sheet. Touch web hides the unsaved "+".
                    Button {
                        Haptics.tap()
                        model.sheet = .addTo(track)
                    } label: {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(Color.black, Theme.accent)
                            .frame(width: 40, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add \(track.title) to playlist")
                }
                if let trailing { trailing }
                Button {
                    Haptics.tap()
                    openMenu()
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 18, weight: .regular)).foregroundStyle(Theme.text2)
                        .frame(width: 36, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("More options for \(track.title)")
            }
        }
        .opacity(unplayable ? 0.5 : 1)
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.45) {
            guard !editing else { return }
            Haptics.firm()
            openMenu()
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 64)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .swipeRow(add: editing || track.isUnavailable ? nil : { model.queueSwiped(track) }, remove: editing ? nil : onRemove)
        .actionSheet($shownMenu)
    }

    /// The row of a list the song can be taken out of: swiping left does it.
    func removable(_ action: (() -> Void)?) -> TrackRow {
        var row = self
        row.onRemove = action
        return row
    }

    private var editing: Bool { editMode?.wrappedValue.isEditing == true }

    private func openMenu() {
        shownMenu = PresentedActionSheet(header: sheetHeader, items: menuItems)
    }

    private var sheetHeader: ActionSheetHeader {
        let place = [track.artistLine, track.album?.title ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        return ActionSheetHeader(artwork: track.artworkUrl, title: track.title, subtitle: place.isEmpty ? nil : place)
    }

    /// The web's song menu for this row, with the page's own items.
    private var menuItems: [MenuItem] {
        var options = SongMenuOptions()
        options.playlistId = menu?.playlistId
        if let pid = menu?.playlistId, let item = menu?.playlistItemId {
            options.extra = [MenuItem("Remove from this playlist", icon: "trash", danger: true, rowRemove: true) { [model] in
                model.perform(Edits.removeFromPlaylist(pid, itemIds: [item], label: "Removed “\(track.title)” from a playlist"),
                              done: "Removed from this playlist")
                model.library.dropMembers([item])
            }]
        }
        if let continueFrom = menu?.continueFrom { options.continueFrom = continueFrom }
        return model.songMenu(track, options)
    }
}

struct SongPreview: View {
    let track: Track
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ArtworkView(path: track.artworkUrl, size: 240, shape: .rounded)
            Text(track.title).font(.headline).lineLimit(2)
            Text(track.artistLine).font(.subheadline).foregroundStyle(Theme.text2).lineLimit(1)
        }
        .padding(16)
        .frame(width: 272)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }
}

/// A square card for carousels (albums, playlists, mixes) or a round one for artists.
struct Card: View {
    let title: String
    var subtitle: String?
    let artwork: String?
    var round = false
    var size: CGFloat = 150
    var action: () -> Void

    var body: some View {
        Button(action: { Haptics.tap(); action() }) {
            VStack(alignment: round ? .center : .leading, spacing: 8) {
                ArtworkView(path: artwork, size: size, shape: round ? .circle : .rounded, symbol: round ? "person.fill" : "music.note")
                    .clipShape(round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 4, style: .continuous)))
                VStack(alignment: round ? .center : .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text).lineLimit(round ? 1 : 2)
                        .multilineTextAlignment(round ? .center : .leading)
                    if let subtitle {
                        Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.text2).lineLimit(2)
                            .multilineTextAlignment(round ? .center : .leading)
                    }
                }
                .frame(width: size, alignment: round ? .center : .leading)
            }
        }
        .buttonStyle(.plain)
    }
}

struct Shelf<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if let subtitle { Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.text2) }
                Text(title).font(.sectionTitle)
            }
            .padding(.horizontal, Theme.pagePadding)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) { content }
                    .padding(.horizontal, Theme.pagePadding)
            }
            .scrollIndicators(.hidden)
        }
    }
}
