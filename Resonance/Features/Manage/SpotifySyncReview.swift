import SwiftUI

nonisolated struct SyncLinkOption: Codable, Hashable, Sendable {
    var playlistId: String
    var name: String
    var similarity: Double
    var addedCount: Int
    var removedCount: Int
}

nonisolated struct SyncPlaylistPreview: Codable, Hashable, Sendable {
    var spotifyId: String
    var name: String
    var playlistId: String?
    var playlistName: String?
    var addedCount: Int
    var removedCount: Int
    var movedCount: Int
    var linkOptions: [SyncLinkOption]

    /// Resonance found the playlist it joins itself: that isn't up for choice, it is said.
    var joins: String? { playlistId == nil ? nil : (playlistName ?? "a playlist you already have") }
    var canChoose: Bool { playlistId == nil && !linkOptions.isEmpty }
}

nonisolated struct SyncNamed: Codable, Hashable, Sendable { var name: String; var spotifyId: String?; var playlistId: String?; var reason: String? }
nonisolated struct SyncEntry: Codable, Hashable, Sendable { var name: String; var uri: String }

nonisolated struct SyncPreview: Codable, Sendable {
    var id: String
    var playlists: [SyncPlaylistPreview]
    var likes: [SyncEntry]
    var savedAlbums: [SyncEntry]
    var followedArtists: [SyncEntry]
    var skippedPlaylists: [SyncNamed]?
}

nonisolated struct SyncStatusAnswer: Codable, Sendable {
    var preview: SyncPreview?
    var linkedPlaylists: [SyncNamed]?
    var stoppedPlaylists: [SyncNamed]?
    var skippedPlaylists: [SyncNamed]?
}

/// Review the first sync with Spotify (web `SpotifySyncReview`): what it adds, links and changes,
/// which existing playlist each Spotify playlist joins, then Confirm or Not now.
struct SpotifySyncReview: View {
    let account: SpotifyAccount
    @Environment(AppModel.self) private var model
    @State private var status: SyncStatusAnswer?
    @State private var error: Error?
    @State private var links: [String: String] = [:]
    @State private var working = false

    var body: some View {
        List {
            if let status {
                if let p = status.preview {
                    Section {
                        Text("Before anything changes, check what the first sync does. Spotify’s playlists become synced playlists here; ones that match a playlist you already have can join it instead.")
                            .font(.footnote).foregroundStyle(Theme.text2)
                        LabeledContent("Liked songs", value: "\(p.likes.count)")
                        LabeledContent("Saved albums", value: "\(p.savedAlbums.count)")
                        LabeledContent("Followed artists", value: "\(p.followedArtists.count)")
                    }
                    Section("Playlists") {
                        ForEach(p.playlists, id: \.spotifyId) { pl in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(pl.name).font(.system(size: 15, weight: .semibold))
                                Text("\(pl.addedCount) to add · \(pl.removedCount) to remove · \(pl.movedCount) moved").font(.footnote).foregroundStyle(Theme.text2)
                                if let joined = pl.joins {
                                    Text("Joins \(joined)").font(.footnote).foregroundStyle(Theme.text2)
                                } else if pl.canChoose {
                                    Picker("Goes to", selection: Binding(get: { links[pl.spotifyId] ?? "" }, set: { links[pl.spotifyId] = $0 })) {
                                        Text("A new playlist").tag("")
                                        ForEach(pl.linkOptions, id: \.playlistId) { o in
                                            Text("\(o.name) (\(Int(o.similarity * 100))% the same)").tag(o.playlistId)
                                        }
                                    }
                                    .font(.footnote)
                                }
                            }
                        }
                    }
                    if let skipped = p.skippedPlaylists, !skipped.isEmpty {
                        Section("Not synced") {
                            ForEach(skipped, id: \.name) { s in LabeledContent(s.name, value: s.reason?.replacingOccurrences(of: "_", with: " ") ?? "") }
                        }
                    }
                    Section {
                        Button("Confirm sync") { Task { await confirm(p) } }.disabled(working).buttonStyle(.glassProminent)
                        Button("Not now") { Task { await notNow() } }.disabled(working)
                    }
                } else {
                    Section("Synced playlists") {
                        if (status.linkedPlaylists ?? []).isEmpty { Text("Nothing synced yet.").foregroundStyle(Theme.text2) }
                        ForEach(status.linkedPlaylists ?? [], id: \.name) { l in
                            Button(l.name) { if let id = l.playlistId { model.open(.playlist(id)) } }
                        }
                    }
                    if let stopped = status.stoppedPlaylists, !stopped.isEmpty {
                        Section("Stopped") {
                            ForEach(stopped, id: \.name) { s in
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(s.name)
                                        Text(s.reason?.replacingOccurrences(of: "_", with: " ") ?? "").font(.footnote).foregroundStyle(Theme.text2)
                                    }
                                    Spacer()
                                    if let sid = s.spotifyId {
                                        Button("Sync again") {
                                            model.act("Syncing again", { try await $0.call("POST", "/api/spotify/accounts/\(account.id)/sync/playlists/\(sid.queryEscaped)/again") }) { await load() }
                                        }
                                        .buttonStyle(.glass)
                                    }
                                }
                            }
                        }
                    }
                }
            } else if let error {
                ErrorView(error: error) { await load() }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Spotify sync")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard let api = model.api else { return }
        do {
            status = try await api.send("GET", "/api/spotify/accounts/\(account.id)/sync", as: SyncStatusAnswer.self)
            error = nil
        } catch is CancellationError {} catch { if status == nil { self.error = error } }
    }

    private func confirm(_ p: SyncPreview) async {
        working = true
        defer { working = false }
        // Spotify ids are case-sensitive: built by hand so the snake_case key encoding can't touch them.
        let chosen = links.filter { !$0.value.isEmpty }
        var body: [String: Any] = ["preview_id": p.id]
        if !chosen.isEmpty { body["links"] = chosen }
        let data = try? JSONSerialization.data(withJSONObject: body)
        model.act("Sync confirmed", { _ = try await $0.raw("POST", "/api/spotify/accounts/\(account.id)/sync/confirm", body: data) }) {
            await load()
            model.libraryVersion += 1
        }
    }

    private func notNow() async {
        model.act("Sync paused", { try await $0.call("POST", "/api/spotify/accounts/\(account.id)/sync/not-now") }) { await load() }
    }
}
