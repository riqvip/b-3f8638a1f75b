import SwiftUI
import UniformTypeIdentifiers

// MARK: Shared bits

/// Loads a value for an owner screen, with loading, error and retry.
struct ManageLoader<Value, Content: View>: View {
    @Environment(AppModel.self) private var model
    let load: (API) async throws -> Value
    @ViewBuilder let content: (Value, @escaping () async -> Void) -> Content
    @State private var value: Value?
    @State private var error: Error?

    var body: some View {
        Group {
            if let value { content(value, reload) }
            else if let error { ErrorView(error: error) { await reload() } }
            else { LoadingView() }
        }
        .task { await reload() }
        .refreshable { await reload() }
    }

    private func reload() async {
        guard let api = model.api else { return }
        do { value = try await load(api); error = nil } catch is CancellationError {} catch { if value == nil { self.error = error } }
    }
}

extension AppModel {
    /// Runs an owner action and says how it went.
    func act(_ done: String, _ action: @escaping (API) async throws -> Void, then: (() async -> Void)? = nil) {
        guard let api else { return }
        Task {
            do {
                if api.demo == nil { try await action(api) }
                Haptics.success()
                say(done)
                await then?()
            } catch {
                say("Couldn't do that: \(error.localizedDescription)")
            }
        }
    }
}

private func relative(_ iso: String?) -> String? {
    guard let iso, let d = EditLog.date(iso) else { return nil }
    return d.formatted(.relative(presentation: .named))
}

private func bytes(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }

// MARK: Spotify

struct SpotifyView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var importFor: SpotifyAccount?
    @State private var picking = false
    @State private var uploading = false
    @State private var newLabel = ""
    @State private var adding = false
    @State private var confirm: (title: String, message: String, button: String, run: () -> Void)?

    struct Data { var accounts: [SpotifyAccount]; var batches: [ImportBatch] }

    var body: some View {
        ManageLoader(load: { api in
            if api.demo != nil { return Data(accounts: DemoManage.accounts, batches: DemoManage.batches) }
            async let a: SpotifyAccounts = api.send("GET", "/api/spotify/accounts")
            async let b: ImportBatches = api.send("GET", "/api/imports")
            return try await Data(accounts: a.accounts, batches: b.batches)
        }) { data, reload in
            List {
                ForEach(data.accounts) { account in
                    Section(account.label) { accountRows(account, reload) }
                }
                Section {
                    Button { adding = true } label: { Label("Add an account", systemImage: "plus") }
                }
                if !model.isDemo { SpotifyAppSection(changed: reload) }
                Section("Imports") {
                    if data.batches.isEmpty { Text("No imports yet.").foregroundStyle(Theme.text2) }
                    ForEach(data.batches) { batch in batchRow(batch, reload) }
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.zip, .json], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result, let account = importFor else { return }
                Task { await upload(urls, to: account); await reload() }
            }
            .alert("New Spotify account", isPresented: $adding) {
                TextField("Label, like “Main”", text: $newLabel)
                Button("Add") {
                    struct Body: Encodable { let label: String }
                    let label = newLabel.trimmingCharacters(in: .whitespaces)
                    newLabel = ""
                    guard !label.isEmpty else { return }
                    model.act("Account added", { try await $0.call("POST", "/api/spotify/accounts", body: Body(label: label)) }, then: reload)
                }
                Button("Cancel", role: .cancel) {}
            }
            .overlay { if uploading { ProgressView("Reading the export…").padding(24).glassEffect(.regular, in: .rect(cornerRadius: 18)) } }
            .confirmationDialog(confirm?.title ?? "", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
                if let c = confirm { Button(c.button, role: .destructive) { c.run() } }
            } message: {
                Text(confirm?.message ?? "")
            }
        }
        .navigationTitle("Spotify")
        .accessibilityIdentifier("spotifyPage")
    }

    @ViewBuilder private func accountRows(_ a: SpotifyAccount, _ reload: @escaping () async -> Void) -> some View {
        LabeledContent("Connected", value: a.connected ? (a.displayName ?? "Yes") : "No")
        LabeledContent("Plays", value: a.plays.formatted())
        if a.connected {
            Toggle("Keep listening in sync", isOn: Binding(get: { a.bridgeEnabled }, set: { on in
                model.act(on ? "Listening syncs from Spotify" : "Listening sync off", { try await $0.call("PATCH", "/api/spotify/accounts/\(a.id)", body: ["bridge_enabled": on]) }, then: reload)
            }))
            .tint(Theme.accent)
            Toggle("Keep playlists and likes in sync", isOn: Binding(get: { a.syncEnabled }, set: { on in
                model.act(on ? "Playlists and likes sync with Spotify" : "Library sync off", { try await $0.call("PATCH", "/api/spotify/accounts/\(a.id)", body: ["sync_enabled": on]) }, then: reload)
            }))
            .tint(Theme.accent)
            LabeledContent("Recently played", value: a.bridgeLastError.map { "Error: \($0)" } ?? relative(a.bridgeLastOkAt).map { "Checked \($0)" } ?? "Waiting")
            LabeledContent("Library sync", value: !a.syncEnabled ? "Off" : a.syncLastError.map { "Error: \($0)" } ?? relative(a.syncLastOkAt).map { "Synced \($0)" } ?? "Waiting")
            Button { model.act("Checking recently played", { try await $0.call("POST", "/api/spotify/accounts/\(a.id)/bridge") }, then: reload) } label: {
                Label("Check recently played now", systemImage: "clock.arrow.circlepath")
            }
            if a.syncEnabled {
                NavigationLink { SpotifySyncReview(account: a) } label: { Label("Review the sync", systemImage: "checklist") }
                Button { model.act("Sync queued", { try await $0.call("POST", "/api/spotify/accounts/\(a.id)/sync") }, then: reload) } label: {
                    Label("Sync library now", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            Button { model.act("Fetching the library; review it under Imports", { try await $0.call("POST", "/api/spotify/accounts/\(a.id)/library") }, then: reload) } label: {
                Label("Fetch library as an import", systemImage: "tray.and.arrow.down")
            }
        } else {
            Button {
                Task {
                    struct Answer: Decodable { let authorizeUrl: String }
                    guard let api = model.api, api.demo == nil,
                          let r: Answer = try? await api.send("POST", "/api/spotify/accounts/\(a.id)/connect"),
                          let url = URL(string: r.authorizeUrl) else { return model.say("Couldn't start connecting") }
                    openURL(url)
                }
            } label: { Label("Connect to Spotify", systemImage: "link") }
        }
        Button { importFor = a; picking = true } label: { Label("Import an export (.zip or .json)", systemImage: "doc.zipper") }
        Menu {
            Button("Rename") {
                Task {
                    guard let name = await model.dialogs.prompt(title: "Rename account", label: "Label", value: a.label) else { return }
                    model.act("Renamed", { try await $0.call("PATCH", "/api/spotify/accounts/\(a.id)", body: ["label": name]) }, then: reload)
                }
            }
            if a.connected {
                Button("Disconnect from Spotify", role: .destructive) {
                    model.act("Disconnected", { try await $0.call("DELETE", "/api/spotify/accounts/\(a.id)/connection") }, then: reload)
                }
            }
            Button("Remove account", role: .destructive) {
                Task {
                    guard await model.dialogs.confirm(title: "Remove “\(a.label)”?", message: "Its imported plays stay in your history.", confirmLabel: "Remove", danger: true) else { return }
                    model.act("Account removed", { try await $0.call("DELETE", "/api/spotify/accounts/\(a.id)") }, then: reload)
                }
            }
        } label: { Label("More for this account", systemImage: "ellipsis.circle") }
    }

    @ViewBuilder private func batchRow(_ b: ImportBatch, _ reload: @escaping () async -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(b.account.label).font(.system(size: 15, weight: .semibold))
                Text(b.status.replacingOccurrences(of: "_", with: " ").capitalized).font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 8).padding(.vertical, 2).background(Capsule().fill(Theme.surface3))
                Spacer()
                Text(relative(b.createdAt) ?? "").font(.footnote).foregroundStyle(Theme.text2)
            }
            if let p = b.preview.plays, p.total > 0 {
                Text("\(p.new.formatted()) new plays of \(p.total.formatted()) · \(p.newTracks.formatted()) new songs").font(.footnote).foregroundStyle(Theme.text2)
            }
            if let l = b.preview.library, l.tracks + l.albums + l.artists > 0 {
                Text("Library: \(l.tracks) songs, \(l.albums) albums, \(l.artists) artists").font(.footnote).foregroundStyle(Theme.text2)
            }
            if let pl = b.preview.playlists, pl.total > 0 {
                Text("\(pl.total) playlists (\(pl.new) new)").font(.footnote).foregroundStyle(Theme.text2)
            }
            if let g = b.progress, g.total > 0 { ProgressView(value: Double(g.done), total: Double(g.total)) }
            if let e = b.error { Text(e).font(.footnote).foregroundStyle(.red) }
            HStack {
                if b.status == "staged" || b.status == "failed" {
                    Button("Import") { model.act("Importing", { try await $0.call("POST", "/api/imports/\(b.id)/commit") }, then: reload) }
                        .buttonStyle(.glassProminent)
                }
                if b.status == "staged" || b.status == "rolled_back" {
                    Button("Discard", role: .destructive) {
                        confirm = ("Discard this import?", "Nothing from it is added.", "Discard", {
                            model.act("Discarded", { try await $0.call("DELETE", "/api/imports/\(b.id)") }, then: reload)
                        })
                    }
                    .buttonStyle(.glass)
                }
                if b.status == "committed" {
                    Button("Undo import", role: .destructive) {
                        confirm = ("Undo this import?", "Its plays, likes and playlists are removed again. Songs and matches stay.", "Undo import", {
                            model.act("Undoing the import", { try await $0.call("POST", "/api/imports/\(b.id)/rollback") }, then: reload)
                        })
                    }
                    .buttonStyle(.glass)
                }
            }
            .controlSize(.small)
        }
        .padding(.vertical, 4)
    }

    private func upload(_ urls: [URL], to account: SpotifyAccount) async {
        guard let api = model.api else { return }
        uploading = true
        defer { uploading = false }
        var parts = [API.Part(name: "account_id", data: Foundation.Data(account.id.utf8))]
        for url in urls.prefix(10) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Foundation.Data(contentsOf: url) else { continue }
            parts.append(API.Part(name: "file", fileName: url.lastPathComponent,
                                  mimeType: url.pathExtension.lowercased() == "zip" ? "application/zip" : "application/json", data: data))
        }
        do {
            if api.demo == nil { let _: ImportBatch = try await api.multipart("/api/imports", parts) }
            model.say("Export read. Check the preview, then tap Import.")
        } catch {
            model.say("Couldn't read the export: \(error.localizedDescription)")
        }
    }
}

// MARK: Uploads

struct UploadsView: View {
    @Environment(AppModel.self) private var model
    @State private var picking = false
    @State private var sending = 0

    var body: some View {
        ManageLoader(load: { api -> [Upload] in
            if api.demo != nil { return DemoManage.uploads }
            return try await api.send("GET", "/api/uploads?limit=100", as: UploadPage.self).items
        }) { uploads, reload in
            List {
                Section {
                    Button { picking = true } label: { Label("Upload music files", systemImage: "plus") }
                    if sending > 0 { Label("Uploading \(sending) files…", systemImage: "arrow.up.circle").foregroundStyle(Theme.text2) }
                } footer: {
                    Text("MP3, AAC, FLAC, Opus, WAV and more. Songs that match one you have play from your file.")
                }
                Section("Recent uploads") {
                    if uploads.isEmpty { Text("Nothing uploaded yet.").foregroundStyle(Theme.text2) }
                    ForEach(uploads) { u in
                        HStack(spacing: 12) {
                            ArtworkView(path: u.track?.artworkUrl, size: 44, shape: .rounded)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(u.track?.title ?? u.fileName).lineLimit(1)
                                Text([u.track?.artistLine, bytes(u.sizeBytes)].compactMap { $0 }.joined(separator: " · "))
                                    .font(.footnote).foregroundStyle(Theme.text2).lineLimit(1)
                                if let e = u.errorMessage { Text(e).font(.footnote).foregroundStyle(.red).lineLimit(2) }
                            }
                            Spacer()
                            Text(statusName(u)).font(.caption.weight(.semibold)).foregroundStyle(u.status == "failed" ? .red : Theme.text2)
                        }
                        .swipeActions {
                            Button("Remove", role: .destructive) {
                                model.act("Removed", { try await $0.call("DELETE", "/api/uploads/\(u.id)") }, then: reload)
                            }
                        }
                    }
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                Task { await upload(urls); await reload() }
            }
        }
        .navigationTitle("Uploads")
        .accessibilityIdentifier("uploadsPage")
    }

    private func statusName(_ u: Upload) -> String {
        switch u.status {
        case "ready": u.attached ? "Linked" : "Ready"
        case "processing": "Working…"
        case "duplicate": "Already here"
        default: "Failed"
        }
    }

    /// Sends the files one after another.
    private func upload(_ urls: [URL]) async {
        guard let api = model.api else { return }
        sending = urls.count
        defer { sending = 0 }
        var done = 0
        var failed = 0
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                if api.demo == nil { let _: Uploads = try await api.upload("/api/uploads", file: url) }
                done += 1
            } catch {
                // Also one that can't be read: left out without a word before.
                failed += 1
            }
            sending = urls.count - done - failed
        }
        model.say(failed == 0 ? "Uploaded \(done == 1 ? "1 file" : "\(done) files")" : "Uploaded \(done), \(failed) failed")
        model.libraryVersion += 1
    }
}

// MARK: Matching

struct MatchingView: View {
    @Environment(AppModel.self) private var model
    @State private var status = "review"
    @State private var query = ""
    @State private var open: MatchItem?
    @State private var summary: MatchingSummary?
    @State private var items: [MatchItem] = []
    @State private var cursor: String?
    @State private var total = 0
    @State private var error: Error?
    @State private var loading = false
    @State private var conflicts: [ArtistConflict] = []

    /// Artists MusicBrainz says are one, whose names differ too much to merge by themselves.
    nonisolated struct ArtistConflict: Codable, Hashable, Sendable { var artist: ArtistSummary; var conflictsWith: ArtistSummary }
    nonisolated struct ArtistConflicts: Codable, Sendable { var items: [ArtistConflict] }

    var body: some View {
        List {
            if !conflicts.isEmpty { conflictSection }
            if let s = summary {
                Section {
                    LabeledContent("Matched", value: (s.matched + s.manual).formatted())
                    LabeledContent("To review", value: s.review.formatted())
                    LabeledContent("No match", value: s.unmatched.formatted())
                    if s.pending > 0 {
                        LabeledContent("Still matching", value: "\(s.pending.formatted())" + (s.etaSeconds.map { " · about \(Format.length(ms: $0 * 1000)) left" } ?? ""))
                    }
                }
            }
            Section {
                if let error, items.isEmpty { ErrorView(error: error) { await load(more: false) } }
                if items.isEmpty && !loading && error == nil { Text("Nothing here.").foregroundStyle(Theme.text2) }
                ForEach(items) { item in
                    Button { open = item } label: {
                        HStack(spacing: 12) {
                            ArtworkView(path: item.candidates.first?.artworkUrl ?? item.track?.artworkUrl, size: 44, shape: .rounded)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).foregroundStyle(Theme.text).lineLimit(1)
                                Text("\(item.artist) · \(item.plays) plays").font(.footnote).foregroundStyle(Theme.text2).lineLimit(1)
                            }
                            Spacer()
                            if let s = item.score { Text("\(Int(s * 100))%").font(.footnote.monospacedDigit()).foregroundStyle(Theme.text2) }
                        }
                    }
                    .buttonStyle(.plain)
                }
                if cursor != nil {
                    ProgressView().frame(maxWidth: .infinity).task { await load(more: true) }
                } else if total > items.count {
                    Text("and \((total - items.count).formatted()) more").foregroundStyle(Theme.text2)
                }
            } header: {
                Picker("Show", selection: $status) {
                    Text("Review").tag("review")
                    Text("No match").tag("unmatched")
                    Text("Ignored").tag("ignored")
                }
                .pickerStyle(.segmented)
                .textCase(nil)
                .padding(.bottom, 6)
            }
        }
        .searchable(text: $query, prompt: "Songs or artists")
        .task(id: "\(status)|\(query)") {
            if !query.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            await load(more: false)
        }
        .refreshable { await load(more: false) }
        .sheet(item: $open) { item in
            MatchDetail(item: item) {
                items.removeAll { $0.uri == item.uri }
                Task { await loadSummary() }
            }
            .presentationDetents([.medium, .large])
        }
        .navigationTitle("Matching")
        .accessibilityIdentifier("matchingPage")
    }

    private var conflictSection: some View {
        Section {
            ForEach(conflicts, id: \.artist.id) { c in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        who(c.artist)
                        Image(systemName: "arrow.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text2)
                        who(c.conflictsWith)
                    }
                    HStack(spacing: 10) {
                        Button("Merge") { Task { await merge(c) } }.buttonStyle(.glassProminent)
                        Button("Keep apart") {
                            settle(c, "Kept as two artists") { try await $0.call("POST", "/api/artists/\(c.artist.id)/conflict/dismiss") }
                        }
                        .buttonStyle(.glass)
                    }
                    .controlSize(.small)
                }
                .padding(.vertical, 4)
            }
        } header: { Text("Same artist?") } footer: {
            Text("MusicBrainz says these are one artist, but the names differ. Merging moves their songs, plays and likes onto one page.")
        }
    }

    private func who(_ a: ArtistSummary) -> some View {
        Button { model.open(.artist(a.id)) } label: {
            HStack(spacing: 8) {
                ArtworkView(path: a.artworkUrl, size: 36, shape: .circle, symbol: "person.fill")
                Text(a.name).foregroundStyle(Theme.text).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }

    private func merge(_ c: ArtistConflict) async {
        guard await model.dialogs.confirm(title: "Merge \(c.artist.name) into \(c.conflictsWith.name)?",
                                          message: "\(c.conflictsWith.name) keeps its name and photo. You can unmerge them under Settings → Library → Merged artists.",
                                          confirmLabel: "Merge") else { return }
        settle(c, "Merged into \(c.conflictsWith.name)") {
            try await $0.call("POST", "/api/artists/\(c.artist.id)/merge",
                              body: ["into": c.conflictsWith.id, "keep_name_of": c.conflictsWith.id, "keep_photo_of": c.conflictsWith.id])
        }
    }

    private func settle(_ c: ArtistConflict, _ done: String, _ run: @escaping (API) async throws -> Void) {
        model.act(done, run) { conflicts.removeAll { $0 == c } }
    }

    private func loadSummary() async {
        guard let api = model.api else { return }
        if api.demo == nil, let found: ArtistConflicts = try? await api.send("GET", "/api/matching/artist-conflicts") { conflicts = found.items }
        summary = api.demo != nil ? DemoManage.summary : try? await api.send("GET", "/api/matching/summary")
    }

    private func load(more: Bool) async {
        guard let api = model.api, !(more && loading) else { return }
        if !more { await loadSummary() }
        if api.demo != nil { let p = DemoManage.matches; items = p.items; total = p.total; return }
        loading = true
        defer { loading = false }
        var path = "/api/matching/tracks?status=\(status)&limit=50"
        if !query.isEmpty { path += "&q=\(query.queryEscaped)" }
        if more, let cursor { path += "&cursor=\(cursor.queryEscaped)" }
        do {
            let page: MatchPage = try await api.send("GET", path)
            items = more ? items + page.items : page.items
            cursor = page.nextCursor
            total = page.total
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = error
            cursor = nil
        }
    }
}

struct MatchDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: MatchItem
    var changed: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.headline)
                        Text([item.artist, item.album].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(Theme.text2)
                        if let ms = item.durationMs { Text(Format.time(Double(ms) / 1000)).font(.footnote).foregroundStyle(Theme.text3) }
                    }
                }
                Section("Candidates") {
                    if item.candidates.isEmpty { Text("No candidates found.").foregroundStyle(Theme.text2) }
                    ForEach(item.candidates, id: \.videoId) { c in
                        HStack(spacing: 12) {
                            ArtworkView(path: c.artworkUrl, size: 48, shape: .rounded)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.title).lineLimit(1)
                                Text(c.artists.joined(separator: ", ") + (c.durationMs.map { " · " + Format.time(Double($0) / 1000) } ?? ""))
                                    .font(.footnote).foregroundStyle(Theme.text2).lineLimit(1)
                                if !c.reasons.isEmpty { Text(c.reasons.joined(separator: ", ")).font(.caption).foregroundStyle(Theme.text3).lineLimit(2) }
                            }
                            Spacer()
                            Button("Use") { run("Matched", "accept", ["video_id": c.videoId]) }
                                .buttonStyle(.glassProminent).controlSize(.small)
                        }
                    }
                }
                Section {
                    Button("Keep it Spotify-only") { run("Ignored; its plays still count", "ignore", nil) }
                    Button("Search again") { run("Searching again", "retry", nil) }
                }
            }
            .navigationTitle("Match")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
    }

    private func run(_ done: String, _ action: String, _ body: [String: String]?) {
        let uri = item.uri.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: ":/"))) ?? item.uri
        model.act(done, { api in try await api.call("POST", "/api/matching/tracks/\(uri)/\(action)", body: body) }) {
            dismiss()
            changed()
        }
    }
}

// MARK: Automatic changes

struct AutoChangesView: View {
    @Environment(AppModel.self) private var model
    @State private var category = "all"
    static let categories: [(String, String)] = [("all", "All"), ("songs_merged", "Songs merged"), ("albums_merged", "Albums merged"),
                                                 ("artists", "Artists"),
                                                 ("sources", "Sources"), ("albums", "Albums"), ("titles", "Titles"), ("yours", "Yours")]

    var body: some View {
        ManageLoader(load: { api -> AutoChangePage in
            if api.demo != nil { return DemoManage.autoChanges }
            return try await api.send("GET", "/api/matching/auto-changes?limit=100" + (category == "all" ? "" : "&category=\(category)"))
        }) { page, reload in
            List {
                Section {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(Self.categories, id: \.0) { c in
                                let n = c.0 == "all" ? nil : (page.counts[c.0] ?? page.counts[Self.camel(c.0)])
                                Chip(title: n.map { "\(c.1) \($0)" } ?? c.1, selected: category == c.0) { category = c.0 }
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                Section {
                    if page.items.isEmpty { Text("Nothing changed automatically.").foregroundStyle(Theme.text2) }
                    ForEach(page.items) { c in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(c.summary).font(.system(size: 15)).strikethrough(c.undoneAt != nil)
                            HStack {
                                Text(relative(c.createdAt) ?? "").font(.footnote).foregroundStyle(Theme.text2)
                                Spacer()
                                if c.undoneAt != nil {
                                    Text("Undone").font(.footnote.weight(.semibold)).foregroundStyle(Theme.text2)
                                } else if c.canUndo {
                                    Button("Undo") { model.act("Undone", { try await $0.call("POST", "/api/matching/auto-changes/\(c.id)/undo") }, then: reload) }
                                        .buttonStyle(.glass).controlSize(.small)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .onChange(of: category) { Task { await reload() } }
        }
        .navigationTitle("Automatic changes")
        .accessibilityIdentifier("autoChangesPage")
    }

    /// The decoder turns the counts' keys into camelCase too.
    static func camel(_ s: String) -> String {
        let parts = s.split(separator: "_")
        return parts.enumerated().map { $0.offset == 0 ? String($0.element) : $0.element.capitalized }.joined()
    }
}

// MARK: Duplicates

struct DuplicatesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ManageLoader(load: { api -> DuplicatePage in
            if api.demo != nil { return DemoManage.duplicates }
            return try await api.send("GET", "/api/duplicates?limit=50")
        }) { page, reload in
            List {
                if page.items.isEmpty {
                    ContentUnavailableView("No duplicates to review", systemImage: "checkmark.circle",
                                           description: Text("Copies are combined automatically unless you edited both."))
                }
                ForEach(page.items) { pair in
                    Section {
                        side(pair.a, plays: pair.aPlays, suggested: pair.suggestedKeep == pair.a.id, pair: pair, reload: reload)
                        side(pair.b, plays: pair.bPlays, suggested: pair.suggestedKeep == pair.b.id, pair: pair, reload: reload)
                        Button("They're different songs") {
                            model.act("Kept apart", { try await $0.call("POST", "/api/duplicates/\(pair.id)/dismiss") }, then: reload)
                        }
                    } header: {
                        Text(pair.kind == "same_upload" ? "Same uploaded file" : "Same song twice")
                    }
                }
            }
        }
        .navigationTitle("Duplicates")
        .accessibilityIdentifier("duplicatesPage")
    }

    private func side(_ t: Track, plays: Int, suggested: Bool, pair: DuplicatePair, reload: @escaping () async -> Void) -> some View {
        HStack(spacing: 12) {
            ArtworkView(path: t.artworkUrl, size: 48, shape: .rounded)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title).lineLimit(1)
                Text([t.artistLine, t.album?.title, "\(plays) plays"].compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(Theme.text2).lineLimit(2)
            }
            Spacer()
            let keep = Button(suggested ? "Keep ✓" : "Keep") {
                struct Body: Encodable { let keep: String }
                model.act("Combined. Undo it in Automatic changes → Yours.", { try await $0.call("POST", "/api/duplicates/\(pair.id)/combine", body: Body(keep: t.id)) }, then: reload)
            }
            Group {
                if suggested { keep.buttonStyle(.glassProminent) } else { keep.buttonStyle(.glass) }
            }
            .controlSize(.small)
        }
    }
}

// MARK: System

struct SystemView: View {
    @Environment(AppModel.self) private var model

    struct Data {
        var status: SystemStatus
        var jobs: Jobs
        var errors: [LogLine]
        var backups: Backups?
        var storage: SystemStorage?
        var resources: SystemResources?
    }

    var body: some View {
        ManageLoader(load: { api -> Data in
            if api.demo != nil { return DemoManage.system }
            async let s: SystemStatus = api.send("GET", "/api/system")
            async let j: Jobs = api.send("GET", "/api/system/jobs")
            async let e: ErrorLog = api.send("GET", "/api/system/errors")
            async let b: Backups = api.send("GET", "/api/system/backups")
            async let d: SystemStorage = api.send("GET", "/api/system/storage")
            async let r: SystemResources = api.send("GET", "/api/system/resources")
            // These three can be missing without hiding the rest.
            let (backups, storage, resources) = (try? await b, try? await d, try? await r)
            return try await Data(status: s, jobs: j, errors: e.items, backups: backups, storage: storage, resources: resources)
        }) { d, reload in
            List {
                Section("Server") {
                    LabeledContent("Version", value: d.status.version)
                    LabeledContent("YouTube worker", value: d.status.worker.ok ? "OK" : "Down")
                    if let b = d.backups {
                        LabeledContent("Backups", value: b.status == "ok" ? (relative(b.lastSuccessAt).map { "Last \($0)" } ?? "OK") : b.status.capitalized)
                    }
                    ForEach(d.status.warnings, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                }
                if let storage = d.storage { SystemStorageSection(storage: storage) }
                if let resources = d.resources { SystemResourcesSection(resources: resources) }
                Section {
                    ForEach(d.jobs.kinds.filter { $0.queued + $0.running + $0.failed > 0 || ($0.done24H ?? 0) > 0 }, id: \.kind) { k in
                        LabeledContent(k.kind.replacingOccurrences(of: "_", with: " "),
                                       value: "\(k.running) running · \(k.queued) queued" + (k.failed > 0 ? " · \(k.failed) failed" : ""))
                    }
                    if d.jobs.failures.contains(where: { _ in true }) {
                        Button("Retry all failed jobs") {
                            struct Body: Encodable { let kind: String? }
                            model.act("Retrying", { try await $0.call("POST", "/api/system/jobs/retry-failed", body: Body(kind: nil)) }, then: reload)
                        }
                    }
                } header: { Text("Jobs") }
                if !d.jobs.failures.isEmpty {
                    Section("Failed jobs") {
                        ForEach(d.jobs.failures.prefix(30)) { f in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(f.kind) · \(f.payloadSummary)").font(.footnote.weight(.semibold)).lineLimit(1)
                                if let e = f.error { Text(e).font(.caption).foregroundStyle(Theme.text2).lineLimit(3) }
                            }
                            .swipeActions {
                                Button("Retry") { model.act("Retrying", { try await $0.call("POST", "/api/system/jobs/\(f.id)/retry") }, then: reload) }
                            }
                        }
                    }
                }
                if !d.errors.isEmpty {
                    Section("Recent warnings and errors") {
                        ForEach(Array(d.errors.prefix(40).enumerated()), id: \.offset) { _, line in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(line.message).font(.caption).foregroundStyle(line.level == "error" ? .red : Theme.text).lineLimit(4)
                                Text("\(line.target) · \(relative(line.at) ?? "")").font(.caption2).foregroundStyle(Theme.text3)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Server")
        .accessibilityIdentifier("systemPage")
    }
}
