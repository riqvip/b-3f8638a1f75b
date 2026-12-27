import SwiftUI

/// Spotify's "Add to playlist" pop-up, as the web's `AddToPlaylistMenu`: tick or untick Liked
/// Songs and playlists, then Done. Nothing changes until Done.
struct AddToPlaylistSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let track: Track
    @State private var find = ""
    @State private var liked = false
    @State private var checked: Set<String> = []
    @State private var wasLiked = false
    @State private var was: Set<String> = []
    @State private var saving = false

    private var needle: String { find.trimmingCharacters(in: .whitespaces).lowercased() }
    private func matches(_ name: String) -> Bool { needle.isEmpty || name.lowercased().contains(needle) }
    private var playlists: [PlaylistSummary] { model.library.playlists.filter { $0.readOnly != true } }
    private var savedIn: [PlaylistSummary] { playlists.filter { was.contains($0.id) && matches($0.name) } }
    private var others: [PlaylistSummary] {
        playlists.filter { !was.contains($0.id) && matches($0.name) }
            .sorted { ($0.updatedAt ?? "") > ($1.updatedAt ?? "") }
    }
    private var showLiked: Bool { matches("Liked Songs") }
    private var changed: Bool { liked != wasLiked || checked != was }

    var body: some View {
        NavigationStack {
            List {
                Button {
                    Task {
                        // What was ticked before counts too.
                        await done()
                        await model.createPlaylist(with: [track.id], named: track.title)
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus").font(.system(size: 20, weight: .medium))
                            .frame(width: 44, height: 44).background(Theme.text, in: .rect(cornerRadius: 4)).foregroundStyle(Theme.bg)
                        Text("New playlist").font(.rowTitle).foregroundStyle(Theme.text)
                    }
                }
                .listRowBackground(Color.clear)
                if showLiked || !savedIn.isEmpty {
                    Section("Saved in") {
                        if showLiked {
                            row(name: "Liked Songs", detail: nil, on: liked, pinned: model.library.isPinned("liked", nil)) {
                                LikedCover(size: 44)
                            } toggle: { liked.toggle() }
                        }
                        ForEach(savedIn) { p in playlistRow(p) }
                    }
                }
                if !others.isEmpty {
                    Section(needle.isEmpty ? "Recently updated" : "Playlists") {
                        ForEach(others) { p in playlistRow(p) }
                    }
                }
                if !showLiked && savedIn.isEmpty && others.isEmpty {
                    Text("No playlists match “\(find)”.").foregroundStyle(Theme.text2).listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .searchable(text: $find, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a playlist")
            .navigationTitle("Add to playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { Task { await done() } }.disabled(saving).buttonStyle(.glassProminent)
                }
            }
        }
        .onAppear {
            wasLiked = model.isLiked(track.id)
            liked = wasLiked
            was = Set(model.library.playlistsWith(track.id))
            checked = was
        }
        .accessibilityIdentifier("addToPlaylist")
    }

    private func playlistRow(_ p: PlaylistSummary) -> some View {
        row(name: p.name, detail: Format.songs(p.trackCount ?? 0), on: checked.contains(p.id), pinned: model.library.isPinned("playlist", p.id)) {
            ArtworkView(path: p.artwork, size: 44, shape: .rounded)
        } toggle: {
            if checked.contains(p.id) { checked.remove(p.id) } else { checked.insert(p.id) }
        }
    }

    private func row<Art: View>(name: String, detail: String?, on: Bool, pinned: Bool, @ViewBuilder art: () -> Art,
                                toggle: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            toggle()
        } label: {
            HStack(spacing: 12) {
                art()
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.rowTitle).foregroundStyle(Theme.text).lineLimit(1)
                    HStack(spacing: 4) {
                        if pinned { Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(Theme.text2) }
                        if let detail { Text(detail) }
                        else { Text(Format.songs(model.likedTracks.count)) }
                    }
                    .font(.rowSubtitle).foregroundStyle(Theme.text2)
                }
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24)).foregroundStyle(on ? Theme.accent : Theme.text2)
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func done() async {
        guard !saving else { return }
        guard changed else { return dismiss() }
        saving = true
        let added = checked.subtracting(was)
        let removed = was.subtracting(checked)
        var ok = true
        if liked != wasLiked { model.setLiked(track.id, liked, title: track.title, quiet: true) }
        for p in added { ok = await model.addToPlaylist(p, [track], quiet: true) && ok }
        for p in removed { ok = await model.removeFromPlaylist(p, trackId: track.id) && ok }
        saving = false
        dismiss()
        guard ok else { return }
        let name = { (pid: String) in model.library.playlist(pid)?.name ?? "playlist" }
        let gained = added.count + (liked && !wasLiked ? 1 : 0)
        let lost = removed.count + (!liked && wasLiked ? 1 : 0)
        if gained == 1 && lost == 0 { model.say("Added to \(added.first.map(name) ?? "Liked Songs")") }
        else if lost == 1 && gained == 0 { model.say("Removed from \(removed.first.map(name) ?? "Liked Songs")") }
        else { model.say("Changes saved") }
    }
}

/// Liked Songs' cover: the purple-blue gradient with a white heart.
struct LikedCover: View {
    var size: CGFloat
    var body: some View {
        LinearGradient(colors: [Color(red: 0.27, green: 0.17, blue: 0.86), Color(red: 0.55, green: 0.79, blue: 0.82)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: 4))
            .overlay { Image(systemName: "heart.fill").font(.system(size: size * 0.38)).foregroundStyle(.white) }
    }
}

/// Spotify's add button: "+" until the song is saved (Liked Songs or any playlist), then a green
/// check. "+" saves where Settings says; the check opens Add to playlist (web `AddButton`).
struct SaveButton: View {
    @Environment(AppModel.self) private var model
    let track: Track
    var size: CGFloat = 24

    var body: some View {
        let saved = model.isSaved(track.id)
        let chosen = model.library.chosenSave
        let ask = model.library.saveTarget.target == "ask" || model.library.saveTarget.target == "none"
        Button {
            Task { await tap(saved: saved || ask, chosen: chosen) }
        } label: {
            Image(systemName: saved ? "checkmark.circle.fill" : "plus.circle")
                .font(.system(size: size, weight: saved ? .regular : .light))
                .symbolRenderingMode(saved ? .palette : .monochrome)
                .foregroundStyle(saved ? Color.black : Theme.text, saved ? Theme.accent : Theme.text)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size + 12, height: size + 12)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(saved || ask ? "Add \(track.title) to playlist" : (chosen.map { "Save \(track.title) to \($0.name)" } ?? "Save \(track.title) to Liked Songs"))
        .accessibilityIdentifier("saveButton")
    }

    private func tap(saved: Bool, chosen: (id: String, name: String)?) async {
        Haptics.tap()
        if saved { return model.sheet = .addTo(track) }
        if let chosen {
            Haptics.success()
            if await model.addToPlaylist(chosen.id, [track], quiet: true) {
                model.offer = AppModel.Offer(title: "Added to \(chosen.name)", label: "Change") { model.sheet = .addTo(track) }
            }
            return
        }
        model.setLiked(track.id, true, title: track.title, quiet: true)
        model.offer = AppModel.Offer(title: "Added to Liked Songs", label: "Change") { model.sheet = .addTo(track) }
    }
}
