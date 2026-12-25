import SwiftUI

/// Spotify's "Let’s find something for your playlist" (web `PlaylistFinder`): search your
/// library and YouTube Music, and add songs without leaving the playlist.
struct PlaylistFinder: View {
    let playlistId: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var q = ""
    @State private var results: [FinderSong]?
    @State private var busy = false
    @State private var failed = false
    @State private var adding: String?
    @State private var added: Set<String> = []

    struct FinderSong: Identifiable, Hashable {
        var id: String { videoId ?? track?.id ?? title }
        var videoId: String?
        var track: Track?
        var title: String
        var artists: String
        var artwork: String?
        var explicit: Bool
    }

    var body: some View {
        NavigationStack {
            List {
                if let results {
                    ForEach(results) { song in
                        HStack(spacing: 12) {
                            ArtworkView(path: song.artwork, size: 44, shape: .square)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.title).font(.rowTitle).lineLimit(1)
                                HStack(spacing: 4) {
                                    if song.explicit { ExplicitBadge() }
                                    Text(song.artists).font(.rowSubtitle).foregroundStyle(Theme.text2).lineLimit(1)
                                }
                            }
                            Spacer()
                            Button {
                                Task { await add(song) }
                            } label: {
                                if adding == song.id { ProgressView() }
                                else if added.contains(song.id) { Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)) }
                                else { Text("Add").font(.system(size: 14, weight: .semibold)) }
                            }
                            .buttonStyle(.glass)
                            .disabled(adding != nil || added.contains(song.id))
                            .accessibilityLabel("Add \(song.title)")
                        }
                        .listRowBackground(Color.clear)
                    }
                    if results.isEmpty && !busy {
                        Text(failed ? "The search didn’t get through. Please try again in a moment." : "No songs found for “\(q)”.").foregroundStyle(Theme.text2).listRowBackground(Color.clear)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .overlay { if busy && results == nil { ProgressView() } }
            .searchable(text: $q, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search for songs")
            .task(id: q) { await search() }
            .navigationTitle("Let’s find something for your playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
        .accessibilityIdentifier("playlistFinder")
    }

    private func search() async {
        let query = q.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { results = nil; return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled, let api = model.api else { return }
        busy = true
        defer { busy = false }
        async let lib = try? api.librarySearch(query)
        async let yt = try? api.search(query)
        let (library, youtube) = (await lib, await yt)
        let own = library?.tracks.filter { !$0.isUnavailable }.prefix(5).map {
            FinderSong(videoId: nil, track: $0, title: $0.title, artists: $0.artistLine, artwork: $0.artworkUrl, explicit: $0.isExplicit)
        } ?? []
        let seen = Set(own.compactMap { $0.track?.id })
        let found: [FinderSong] = youtube?.results.items.compactMap { item -> FinderSong? in
            guard case .song(let s) = item, !(s.trackId.map(seen.contains) ?? false) else { return nil }
            return FinderSong(videoId: s.videoId, track: nil, title: s.title, artists: s.artistLine, artwork: s.artworkUrl, explicit: s.explicit ?? false)
        } ?? []
        guard !Task.isCancelled else { return }
        failed = library == nil || youtube == nil
        results = Array((own + found).prefix(10))
    }

    private func add(_ song: FinderSong) async {
        guard let api = model.api else { return }
        adding = song.id
        defer { adding = nil }
        do {
            let track: Track
            if let t = song.track { track = t } else if let v = song.videoId { track = try await api.resolve(videoId: v) } else { return }
            if await model.addToPlaylist(playlistId, [track]) { added.insert(song.id) }
        } catch {
            model.say("Couldn’t add that song. Please try again.")
        }
    }
}
