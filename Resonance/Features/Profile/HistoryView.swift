import SwiftUI

/// Everything played, newest first, grouped by day, with search.
struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var items: [HistoryItem] = []
    @State private var next: String?
    @State private var total: Int?
    @State private var loading = false
    @State private var moreFailed = false
    /// Numbers the requests: only the last one's answer counts.
    @State private var run = 0
    @State private var error: Error?
    @State private var query = ""

    var body: some View {
        let groups = Dictionary(grouping: items) { Self.day($0.startedAt) }
        let days = items.reduce(into: [String]()) { out, item in
            let d = Self.day(item.startedAt)
            if out.last != d { out.append(d) }
        }
        List {
            if let total {
                Text("\(total.formatted()) plays").font(.footnote).foregroundStyle(Theme.text2).listRowBackground(Color.clear)
            }
            ForEach(days, id: \.self) { day in
                Section(day) {
                    ForEach(groups[day] ?? []) { item in
                        row(item)
                    }
                }
            }
            if next != nil {
                if moreFailed {
                    Button("Couldn’t load older plays. Try again") { Task { await load(more: true) } }
                        .font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).listRowBackground(Color.clear)
                } else {
                    ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
                        .task { await load(more: true) }
                }
            }
            if items.isEmpty && !loading {
                if let error { ErrorView(error: error) { await load(more: false) }.listRowBackground(Color.clear) }
                else { ContentUnavailableView(query.isEmpty ? "Nothing played yet" : "No plays match", systemImage: "clock").listRowBackground(Color.clear) }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle("History")
        .searchable(text: $query, prompt: "Songs, artists or albums")
        .task(id: query) {
            if !query.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            await load(more: false)
        }
        .refreshable { await load(more: false) }
        .accessibilityIdentifier("historyPage")
    }

    private func row(_ item: HistoryItem) -> some View {
        HStack(spacing: 12) {
            ArtworkView(path: item.track.artworkUrl, size: 44, shape: .square)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.track.title).font(.rowTitle).lineLimit(1)
                Text(item.track.artistLine).font(.rowSubtitle).foregroundStyle(Theme.text2).lineLimit(1)
                Text([Self.time(item.startedAt), item.device, item.origin == "native" ? nil : "Spotify"].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11)).foregroundStyle(Theme.text3).lineLimit(1)
            }
            Spacer()
            Text(Format.time(Double(item.msPlayed) / 1000)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.text2)
        }
        .contentShape(Rectangle())
        .onTapGesture { Haptics.tap(); model.player.play([item.track], at: 0, context: PlayContext(type: "history"), title: "History") }
        .holdMenu(ActionSheetHeader(artwork: item.track.artworkUrl, title: item.track.title, subtitle: item.track.artistLine)) { model.songMenu(item.track) }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .swipeRow(add: item.track.isUnavailable ? nil : { model.queueSwiped(item.track) })
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    private func load(more: Bool) async {
        // A new search replaces what is still loading; more of the same list waits.
        guard let api = model.api, !(more && loading) else { return }
        if api.demo != nil {
            items = DemoData().history
            total = items.count
            return
        }
        run += 1
        let mine = run
        loading = true
        moreFailed = false
        defer { if mine == run { loading = false } }
        var path = "/api/history?limit=100"
        if !query.isEmpty { path += "&q=\(query.queryEscaped)" }
        if more, let next { path += "&before=\(next.queryEscaped)" }
        do {
            let page: HistoryPage = try await api.sendOffMain("GET", path)
            guard mine == run else { return }
            items = more ? items + page.items : page.items
            next = page.items.isEmpty ? nil : page.nextBefore
            if let t = page.total { total = t }
            error = nil
        } catch is CancellationError {
        } catch {
            guard mine == run else { return }
            if more { moreFailed = true } else { self.error = error; next = nil }
        }
    }

    static func day(_ iso: String) -> String {
        guard let date = EditLog.date(iso) else { return "" }
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
    }

    static func time(_ iso: String) -> String? {
        EditLog.date(iso)?.formatted(date: .omitted, time: .shortened)
    }
}

/// Playlists, folders, albums and songs deleted in the last 30 days, with Restore.
struct DeletedView: View {
    @Environment(AppModel.self) private var model
    @State private var items: [DeletedItem]?
    @State private var error: Error?
    @State private var confirm: DeletedItem?

    var body: some View {
        List {
            if let items {
                if items.isEmpty {
                    ContentUnavailableView("Nothing deleted", systemImage: "trash", description: Text("Deleted playlists, folders, albums and songs stay here for 30 days."))
                        .listRowBackground(Color.clear)
                }
                ForEach(items, id: \.key) { item in
                    HStack(spacing: 12) {
                        ArtworkView(path: item.artworkUrl ?? item.artworkUrls?.first, size: 52, shape: .rounded,
                                    symbol: item.kind == "folder" ? "folder" : "music.note")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.rowTitle).lineLimit(1)
                            Text([kindName(item), item.subtitle].compactMap { $0 }.joined(separator: " · "))
                                .font(.rowSubtitle).foregroundStyle(Theme.text2).lineLimit(1)
                            if let purge = EditLog.date(item.purgeAt) {
                                Text("Gone for good \(purge.formatted(.relative(presentation: .named)))").font(.system(size: 11)).foregroundStyle(Theme.text3)
                            }
                        }
                        Spacer()
                        Button("Restore") { Task { await restore(item) } }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                    }
                    .listRowBackground(Color.clear)
                    .swipeActions {
                        Button("Delete for good", role: .destructive) { confirm = item }
                    }
                }
            } else if let error {
                ErrorView(error: error) { await load() }.listRowBackground(Color.clear)
            } else {
                LoadingView().listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle("Recently deleted")
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog("Delete for good?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
            Button("Delete for good", role: .destructive) { if let c = confirm { Task { await purge(c) } } }
        } message: {
            Text("This can't be undone.")
        }
        .accessibilityIdentifier("deletedPage")
    }

    private func kindName(_ item: DeletedItem) -> String {
        switch item.kind {
        case "playlist": "Playlist"
        case "folder": "Folder"
        case "album": "Album"
        default: item.trackKind == "local" ? "Uploaded song" : item.trackKind == "clip" ? "Clip" : "Song"
        }
    }

    private func load() async {
        guard let api = model.api else { return }
        if api.demo != nil { items = DemoData().deleted; return }
        do { items = try await api.send("GET", "/api/deleted", as: DeletedItems.self).items; error = nil } catch { self.error = error }
    }

    private func restore(_ item: DeletedItem) async {
        guard let api = model.api else { return }
        Haptics.success()
        do {
            switch item.kind {
            case "playlist", "folder":
                _ = try await model.edits.run(Edit(method: "POST", path: "/api/\(item.kind)s/\(item.id)/restore", acted: .query, label: "Restored “\(item.title)”"))
            case "album":
                try await api.call("POST", "/api/albums/\(item.id)/restore")
            default:
                struct Body: Encodable { let ids: [String] }
                try await api.call("POST", "/api/tracks/restore", body: Body(ids: [item.id]))
            }
            model.say("Restored \(item.title)")
            items?.removeAll { $0.key == item.key }
            model.libraryVersion += 1
        } catch {
            model.say("Couldn't restore: \(error.localizedDescription)")
        }
    }

    private func purge(_ item: DeletedItem) async {
        guard let api = model.api else { return }
        do {
            try await api.call("DELETE", "/api/deleted/\(item.kind)/\(item.id)")
            items?.removeAll { $0.key == item.key }
        } catch {
            model.say("Couldn't delete: \(error.localizedDescription)")
        }
    }
}
