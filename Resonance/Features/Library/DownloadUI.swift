import SwiftUI

/// The download toggle on a playlist, album or Liked Songs: an outlined arrow, a ring while
/// the songs come in, a filled green arrow once they're all on the phone.
struct DownloadButton: View {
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
                    Circle().stroke(Theme.text3, lineWidth: 2.5).frame(width: 24, height: 24)
                    Circle().trim(from: 0, to: s.total > 0 ? Double(s.stored) / Double(s.total) : 0.02)
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90)).frame(width: 24, height: 24)
                    Image(systemName: "arrow.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.accent)
                } else {
                    Image(systemName: done ? "arrow.down.circle.fill" : "arrow.down.circle")
                        .font(.system(size: 24)).foregroundStyle(done ? Theme.accent : Theme.text2)
                }
            }
            .frame(width: 32, height: 32)
            .opacity(busy ? 0.5 : 1)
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
            let waitWifi = on && !Downloads.allowCellular() && Connectivity.shared.onCellular
            model.say(on ? (waitWifi ? "Will download \(title) on Wi-Fi" : "Downloading \(title)") : "Removed from this iPhone")
        } catch {
            model.say("Couldn't change the download: \(error.localizedDescription)")
        }
    }
}

/// What's on this phone: each downloaded collection with its progress, the space used.
struct DownloadsPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let d = model.downloads
        List {
            Section {
                DownloadInfoRow(title: "Songs on this iPhone", value: "\(d.stored.count) of \(d.wantedCount)").spotifyListRow()
                DownloadInfoRow(title: "Space used", value: ByteCountFormatter.string(fromByteCount: Int64(d.bytes), countStyle: .file)).spotifyListRow()
                if d.waitingForWifi {
                    DownloadInfoRow(title: "Status", value: "Waiting for Wi-Fi").spotifyListRow()
                    Text("Waiting for Wi-Fi. Turn on Download over cellular in Settings → This iPhone to download on mobile data.")
                        .font(.system(size: 13)).foregroundStyle(Theme.text2)
                        .padding(.horizontal, 16).padding(.bottom, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
                } else if d.downloading {
                    DownloadInfoRow(title: "Downloading", value: "\(d.progress.count) now").spotifyListRow()
                }
                if let e = d.lastError {
                    Text(e).font(.system(size: 13)).foregroundStyle(.red)
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
                }
            }
            if !d.failedDownloads.isEmpty {
                Section {
                    ForEach(d.failedDownloads) { failure in
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(failure.title ?? "Song \(failure.trackId.prefix(8))")
                                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                                Text(failure.message).font(.system(size: 13)).foregroundStyle(.red).lineLimit(3)
                            }
                            Spacer(minLength: 8)
                            Button("Retry") { Task { await d.retry(failure.trackId) } }
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, 14).frame(height: 30)
                                .background(Capsule().stroke(Theme.text2, lineWidth: 1))
                                .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
                    }
                    if d.failedDownloads.count > 1 {
                        Button("Retry all") { Task { await d.retryFailed() } }
                            .buttonStyle(.plain)
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                            .padding(.horizontal, 16).frame(height: 44)
                            .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
                    }
                } header: {
                    DownloadSectionHeader("Failed")
                } footer: {
                    Text("Songs that couldn't be saved to this iPhone. Retry when you're online.")
                        .font(.system(size: 13)).foregroundStyle(Theme.text2)
                }
            }
            Section {
                if d.collections.isEmpty {
                    Text("Tap the arrow on a playlist, album or Liked Songs to keep it on this iPhone.")
                        .font(.system(size: 13)).foregroundStyle(Theme.text2)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
                }
                ForEach(d.collections) { c in
                    Button { open(c) } label: {
                        HStack(spacing: 12) {
                            ArtworkView(path: c.kind == "liked" ? "liked:" : c.artworkUrl, size: 64, shape: .rounded)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(c.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                                Text("\(c.storedCount) of \(c.downloadable) songs · \(ByteCountFormatter.string(fromByteCount: Int64(c.bytes), countStyle: .file))\(c.downloadable < c.trackCount ? " · \(c.trackCount - c.downloadable) can't download" : "")")
                                    .font(.system(size: 13)).foregroundStyle(Theme.text2).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            if c.storedCount >= c.readyCount && c.readyCount > 0 {
                                Image(systemName: "arrow.down.circle.fill").font(.system(size: 18)).foregroundStyle(Theme.accent)
                            } else {
                                ProgressView(value: Double(c.storedCount), total: Double(max(1, c.downloadable)))
                                    .tint(Theme.accent).frame(width: 52)
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 80)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
                    .swipeActions {
                        Button("Remove", role: .destructive) { Task { _ = try? await model.downloads.toggle(c.kind, c.id) } }
                    }
                }
            } header: {
                DownloadSectionHeader("Downloaded")
            }
            if !d.stored.isEmpty {
                Section {
                    Button("Remove all downloads", role: .destructive) { Task { await removeAll() } }
                        .buttonStyle(.plain)
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).frame(height: 52)
                        .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.surface.ignoresSafeArea())
        .environment(\.defaultMinListRowHeight, 1)
        .navigationTitle("Downloads")
        .task { await model.downloads.sync() }
        .refreshable { await model.downloads.sync() }
        .accessibilityIdentifier("downloadsPage")
    }

    private func removeAll() async {
        guard await model.dialogs.confirm(
            title: "Remove all downloads?",
            message: "\(Format.songs(model.downloads.stored.count)) will be deleted from this iPhone. They stay in your library and on your server.",
            confirmLabel: "Remove all", danger: true) else { return }
        do { try await model.downloads.clear() } catch {
            model.say("Couldn’t remove the downloads. \(error.localizedDescription)")
        }
    }

    private func open(_ c: DownloadCollection) {
        switch (c.kind, c.id) {
        case ("playlist", let id?): model.open(.playlist(id))
        case ("album", let id?): model.open(.album(id))
        case ("liked", _): model.open(.liked)
        default: break
        }
    }
}

private struct DownloadInfoRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack {
            Text(title).font(.system(size: 16)).foregroundStyle(Theme.text)
            Spacer(minLength: 8)
            Text(value).font(.system(size: 16)).foregroundStyle(Theme.text2).monospacedDigit()
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }
}

private extension View {
    func spotifyListRow() -> some View {
        listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
    }
}

private struct DownloadSectionHeader: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(Theme.text)
            .textCase(nil)
            .padding(.top, 12)
    }
}

/// Songs uploaded from files, newest first.
struct LocalFilesPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Loader(load: { api in try await Self.load(api) }) { (list: OwnTracks) in
            let tracks = list.tracks
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Local files").font(.system(size: 24, weight: .bold))
                        Text(Format.songs(tracks.count)).font(.system(size: 13)).foregroundStyle(Theme.text2)
                        ListActions(tracks: tracks, context: PlayContext(type: "local"), title: "Local files")
                    }
                    .padding(.horizontal, Theme.pagePadding)
                    .padding(.top, 20)
                    SongList(tracks: tracks, context: PlayContext(type: "local"), title: "Local files", linked: (list.linked, "file"))
                }
                .padding(.bottom, 24)
            }
            .background(Theme.surface.ignoresSafeArea())
            .navigationTitle("Local files")
            .navigationBarTitleDisplayMode(.inline)
        }
        .accessibilityIdentifier("localPage")
    }

    static func load(_ api: API) async throws -> OwnTracks {
        if let demo = api.demo { return OwnTracks(tracks: Array(demo.tracks.prefix(4))) }
        var tracks: [Track] = []
        var sources: [OwnSource] = []
        var cursor: String?
        repeat {
            let page: LocalTracks = try await api.sendOffMain("GET", "/api/local/tracks?sort=newest&limit=500" + (cursor.map { "&cursor=\($0.queryEscaped)" } ?? ""))
            tracks += page.tracks
            sources += page.sources ?? []
            cursor = page.nextCursor
        } while cursor != nil
        return OwnTracks(tracks: tracks, linked: OwnSource.linked(sources))
    }
}

/// Clips you made from songs, newest first.
struct ClipsPage: View {
    static func load(_ api: API) async throws -> OwnTracks {
        if let demo = api.demo { return OwnTracks(tracks: Array(demo.tracks.suffix(3)), linked: Set(demo.tracks.suffix(1).map(\.id))) }
        struct Answer: Decodable { let tracks: Lenient<Track>; let sources: [OwnSource]? }
        let answer = try await api.send("GET", "/api/clips", as: Answer.self)
        return OwnTracks(tracks: answer.tracks.items, linked: OwnSource.linked(answer.sources ?? []))
    }

    var body: some View {
        Loader(load: { api in try await Self.load(api) }) { (list: OwnTracks) in
            let tracks = list.tracks
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Clips").font(.system(size: 24, weight: .bold))
                        Text(Format.songs(tracks.count)).font(.system(size: 13)).foregroundStyle(Theme.text2)
                        ListActions(tracks: tracks, context: PlayContext(type: "clips"), title: "Clips")
                    }
                    .padding(.horizontal, Theme.pagePadding)
                    .padding(.top, 20)
                    SongList(tracks: tracks, context: PlayContext(type: "clips"), title: "Clips", linked: (list.linked, "clip"))
                }
                .padding(.bottom, 24)
            }
            .background(Theme.surface.ignoresSafeArea())
            .navigationTitle("Clips")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
