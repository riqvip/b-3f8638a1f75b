import SwiftUI

/// Charts (web `/charts`): your country (kept as your Charts country), a chip per chart, the
/// chosen chart's songs with search, and Top artists with their trend.
struct ChartsPage: View {
    let initial: String?
    @Environment(AppModel.self) private var model
    @State private var data: SongCharts?
    @State private var pick: String?
    @State private var find = ""
    @State private var changing = false
    @State private var failed = false

    var body: some View {
        Group {
            if let data { content(data) }
            else if failed { ContentUnavailableView("The charts couldn’t be loaded.", systemImage: "chart.bar") }
            else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .background(Theme.bg)
        .navigationTitle("Charts")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load(nil) }
        .accessibilityIdentifier("chartsPage")
    }

    /// Whether it loaded.
    @discardableResult
    private func load(_ country: String?) async -> Bool {
        guard let api = model.api else { return false }
        do {
            let c: SongCharts = api.demo != nil ? try await api.charts()
                : try await api.send("GET", "/api/charts" + (country.map { "?country=\($0)" } ?? ""), as: SongCharts.self)
            data = c
            if pick == nil || !c.charts.contains(where: { $0.id == pick }) { pick = initial.flatMap { i in c.charts.first { $0.id == i }?.id } ?? c.charts.first?.id }
            return true
        } catch {
            if data == nil { failed = true }
            return false
        }
    }

    private func content(_ c: SongCharts) -> some View {
        let chart = c.charts.first { $0.id == pick }
        let context = PlayContext(type: "chart", id: "\(c.country):\(pick ?? "")")
        let tracks = chart?.tracks ?? []
        let songs = tracks.filter { !$0.isUnavailable }
        let needle = find.trimmingCharacters(in: .whitespaces)
        let visible = tracks.enumerated().filter { needle.isEmpty || TrackSorting.matches($0.element, needle) }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Charts").font(.system(size: 30, weight: .bold))
                    Spacer()
                    if let countries = c.countries, !countries.isEmpty {
                        Menu {
                            Picker("Country", selection: Binding(get: { c.country }, set: { code in Task { await choose(code) } })) {
                                ForEach(countries, id: \.code) { Text($0.name).tag($0.code) }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(countries.first { $0.code == c.country }?.name ?? c.country)
                                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                            }
                            .font(.system(size: 14, weight: .semibold)).padding(.horizontal, 12).frame(height: 32)
                            .glassEffect(.regular.interactive(), in: .capsule)
                        }
                        .disabled(changing)
                        .accessibilityLabel("Country")
                    }
                }
                .padding(.horizontal, Theme.pagePadding)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(c.charts) { ch in
                            GlassChip(title: ch.title, selected: ch.id == pick, holdable: true) { pick = ch.id; find = "" }
                                .holdMenu(ActionSheetHeader(artwork: ch.tracks.first?.artworkUrl, title: ch.title, subtitle: "Chart")) {
                                    let list = ch.tracks.filter { !$0.isUnavailable }
                                    let ctx = PlayContext(type: "chart", id: "\(c.country):\(ch.id)")
                                    let playing = Playback(model: model).isPlaying(ctx)
                                    return model.collectionMenu(.chart(list), title: ch.title, songs: list,
                                        play: MenuItem(playing ? "Pause" : "Play", icon: playing ? "pause" : "play", disabled: list.isEmpty) {
                                            if Playback(model: model).context == ctx { Playback(model: model).toggle() } else { model.player.play(list, at: 0, context: ctx, title: ch.title) }
                                        })
                                }
                        }
                    }
                    .padding(.horizontal, Theme.pagePadding)
                }
                .scrollClipDisabled()
                if let chart {
                    HStack(spacing: 18) {
                        SheetMenuButton(header: ActionSheetHeader(artwork: songs.first?.artworkUrl, title: chart.title, subtitle: "Chart"),
                                        items: { model.collectionMenu(.chart(songs), title: chart.title, songs: songs) },
                                        label: "More options for \(chart.title)")
                        Spacer()
                        ShuffleButton()
                        PlayButton(playing: Playback(model: model).isPlaying(context)) {
                            if Playback(model: model).context == context { Playback(model: model).toggle() } else { model.player.play(songs, at: nil, context: context, title: chart.title) }
                        }
                        .disabled(songs.isEmpty)
                    }
                    .padding(.horizontal, Theme.pagePadding)
                    TextField("Search in chart", text: $find)
                        .padding(.horizontal, 12).frame(height: 36)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface2))
                        .padding(.horizontal, Theme.pagePadding)
                    if visible.isEmpty && !needle.isEmpty {
                        Text("No songs match “\(find)”.").foregroundStyle(Theme.text2).padding(.horizontal, Theme.pagePadding)
                    }
                    ForEach(visible, id: \.offset) { i, t in
                        let index = songs.firstIndex(of: t) ?? 0
                        TrackRow(track: t, number: i + 1, showArtwork: true, menu: SongMenuTarget(track: t, continueFrom: {
                            model.player.continueFrom(songs, at: index, context: context, title: chart.title)
                        })) {
                            model.player.play(songs, at: index, context: context, title: chart.title)
                        }
                    }
                }
                if let artists = c.artists, !artists.isEmpty {
                    Text("Top artists").font(.sectionTitle).padding(.horizontal, Theme.pagePadding).padding(.top, 12)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 16) {
                        ForEach(artists.prefix(20), id: \.browseId) { a in
                            Button {
                                if let id = a.artistId { model.open(.artist(id)) }
                                else { model.attempt("open the artist") { if let id = try await model.api?.resolveArtist(browseId: a.browseId) { model.open(.artist(id)) } } }
                            } label: {
                                VStack(spacing: 6) {
                                    ArtworkView(path: a.artworkUrl, size: 80, shape: .circle, symbol: "person.fill")
                                    HStack(spacing: 3) {
                                        Text("\(a.rank)").monospacedDigit().foregroundStyle(Theme.text2)
                                        if a.trend == "up" { Image(systemName: "arrow.up").foregroundStyle(Theme.text).accessibilityLabel("Moving up") }
                                        if a.trend == "down" { Image(systemName: "arrow.down").foregroundStyle(Theme.danger).accessibilityLabel("Moving down") }
                                    }
                                    .font(.system(size: 12, weight: .bold))
                                    Text(a.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                                }
                            }
                            .buttonStyle(.holdable)
                            .holdMenu(ActionSheetHeader(artwork: a.artworkUrl, title: a.name, subtitle: "Artist")) {
                                a.artistId.map { model.collectionMenu(.artist(id: $0, name: a.name), title: a.name) } ?? []
                            }
                        }
                    }
                    .padding(.horizontal, Theme.pagePadding)
                }
            }
            .padding(.vertical, 12)
            .padding(.bottom, 32)
        }
        .refreshable { await load(nil) }
    }

    private func choose(_ code: String) async {
        guard let api = model.api, code != data?.country, !changing else { return }
        changing = true
        defer { changing = false }
        find = ""
        do {
            // Saved only once it is on screen, so the next visit doesn't open something else.
            guard await load(code) else { return model.say("Couldn’t load that country’s charts. Please try again.") }
            try await api.call("PUT", "/api/settings/charts", body: ["country": code])
        } catch {
            model.say("Couldn’t change the country. Please try again.")
        }
    }
}
