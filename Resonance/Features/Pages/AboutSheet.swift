import SwiftUI

nonisolated struct ReleaseRef: Codable, Hashable, Sendable {
    var id: String?
    var title: String
    var kind: String?
    var year: Int?
    var releaseDate: String?
    var coverUrl: String?
}

nonisolated struct AboutCover: Codable, Hashable, Sendable {
    var url: String
    var width: Int?
    var height: Int?
    var releases: [ReleaseRef]?
    var video: Bool?
}

nonisolated struct AboutListening: Codable, Hashable, Sendable {
    var playCount: Int?
    var songPlays: Int?
    var msPlayed: Int?
    var songsPlayed: Int?
    var songCount: Int?
    var firstPlayedAt: String?
    var lastPlayedAt: String?
}

nonisolated struct AboutFacts: Codable, Hashable, Sendable {
    var releaseDate: String?
    var label: String?
    var copyrights: [Copyright]?
    var durationMs: Int?
    var songCount: Int?
}

/// `/api/tracks/{id}/about` and `/api/albums/{id}/about` in one shape.
nonisolated struct ItemAbout: Codable, Hashable, Sendable {
    var description: ShownDescription?
    var listening: AboutListening
    var genres: [String]?
    var tags: [String]?
    var covers: [AboutCover]?
    var releases: [ReleaseRef]?
    var facts: AboutFacts?
}

/// About this song / album / the artist (web `ItemAboutDialog` and `ArtistDialog`): photos or
/// covers, your plays and listening time, first and last played, genres and tags, the
/// description, facts and releases.
struct AboutSheet: View {
    let target: AboutTarget
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var about: ItemAbout?
    @State private var artist: Artist?
    @State private var failed = false
    @State private var showAll = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    photos
                    VStack(alignment: .leading, spacing: 6) {
                        Text(target.title).font(.system(size: 26, weight: .bold))
                        if let subtitle = target.subtitle, target.kind != "artist" {
                            Text(subtitle).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text2)
                        }
                    }
                    if failed {
                        Text("Your listening couldn’t be loaded.").foregroundStyle(Theme.text2)
                        ArtistPillButton(title: "Try again") { failed = false; Task { await load() } }
                    } else {
                        stats
                    }
                    links
                    chips
                    description
                    facts
                    releases
                }
                .padding(Theme.pagePadding)
            }
            .scrollIndicators(.hidden)
            .background(Theme.surface)
            .navigationTitle(target.kind == "artist" ? "About the artist" : "About this \(target.kind)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .presentationBackground(Theme.surface)
        .task { await load() }
        .accessibilityIdentifier("aboutSheet")
    }

    private func load() async {
        guard let api = model.api else { return }
        do {
            switch target.kind {
            case "artist": artist = try await api.artist(target.id)
            case "album": about = try await api.send("GET", "/api/albums/\(target.id)/about", as: ItemAbout.self)
            default: about = try await api.send("GET", "/api/tracks/\(target.id)/about", as: ItemAbout.self)
            }
            failed = false
        } catch {
            // A sheet still opening can start over: the request it dropped isn't a failure.
            if !Task.isCancelled { failed = true }
        }
    }

    @ViewBuilder private var photos: some View {
        if target.kind == "artist" {
            if let a = artist, let photo = a.aboutBig ?? a.bannerUrl ?? a.artworkUrl {
                GeometryReader { geo in
                    let width = max(geo.size.width, 1)
                    ArtworkView(path: photo, size: width, shape: .square, symbol: "person.fill")
                        .frame(width: width, height: 300)
                        .clipped()
                }
                .frame(height: 300)
                .clipShape(.rect(cornerRadius: 8))
            }
        } else if let covers = about?.covers, covers.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(covers, id: \.url) { c in
                        VStack(alignment: .leading, spacing: 4) {
                            ArtworkView(path: c.url, size: 220, shape: .rounded)
                            if let r = c.releases?.first { Text(r.title).font(.system(size: 12)).foregroundStyle(Theme.text2).lineLimit(1).frame(width: 220, alignment: .leading) }
                            if c.video == true { Text("From the video").font(.system(size: 11)).foregroundStyle(Theme.text3) }
                        }
                    }
                }
            }
        } else {
            ArtworkView(path: about?.covers?.first?.url ?? target.artwork, size: 220, shape: .rounded)
                .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var stats: some View {
        if target.kind == "artist", let a = artist {
            statGrid([("\((a.playCount ?? 0).formatted())", "Your plays"),
                      a.msPlayed.flatMap { $0 > 0 ? (Format.shortTime(ms: $0), "Listening time") : nil }].compactMap { $0 },
                     first: a.firstPlayedAt, last: a.lastPlayedAt)
        } else if let l = about?.listening {
            if target.kind == "album" {
                statGrid([("\((l.songPlays ?? 0).formatted())", "Plays"),
                          l.msPlayed.map { (Format.shortTime(ms: $0), "Listening time") },
                          ("\(l.songsPlayed ?? 0) of \(l.songCount ?? 0)", "Songs played")].compactMap { $0 },
                         first: l.firstPlayedAt, last: l.lastPlayedAt)
            } else {
                statGrid([("\((l.playCount ?? 0).formatted())", "Your plays"),
                          l.msPlayed.flatMap { $0 > 0 ? (Format.shortTime(ms: $0), "Listening time") : nil }].compactMap { $0 },
                         first: l.firstPlayedAt, last: l.lastPlayedAt)
            }
        } else if !failed {
            ProgressView()
        }
    }

    private func statGrid(_ items: [(String, String)], first: String? = nil, last: String? = nil) -> some View {
        // One line when everything fits at full size, else two in a row (an album has four).
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 24) {
                ForEach(items, id: \.1) { statCell($0.0, $0.1) }
                AboutPlayedStat(first: first, last: last)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24, alignment: .topLeading), count: 2),
                      alignment: .leading, spacing: 16) {
                ForEach(items, id: \.1) { statCell($0.0, $0.1) }
                AboutPlayedStat(first: first, last: last)
            }
        }
    }

    private func statCell(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 22, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.system(size: 12)).foregroundStyle(Theme.text2).lineLimit(1)
        }
    }
}

/// First played; tapping switches to Last played and back, synced across devices (web `AboutPlayed`).
struct AboutPlayedStat: View {
    @Environment(AppModel.self) private var model
    let first: String?
    let last: String?
    @AppStorage("aboutLastPlayed") private var preferLast = false

    var body: some View {
        let showLast = last != nil && (preferLast || first == nil)
        let lastText = Format.relative(last), firstText = first.map(Format.monthYear) ?? ""
        if first != nil || last != nil {
            Button {
                if first != nil && last != nil {
                    preferLast.toggle()
                    model.preferences.setAboutLastPlayed(preferLast)
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    // Both keep their room, so that switching doesn't move the other numbers.
                    ZStack(alignment: .leading) {
                        Text(lastText).opacity(showLast ? 1 : 0).accessibilityHidden(!showLast)
                        Text(firstText).opacity(showLast ? 0 : 1).accessibilityHidden(showLast)
                    }
                    .font(.system(size: 22, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                    HStack(spacing: 4) {
                        Text(showLast ? "Last played" : "First played").lineLimit(1)
                        if first != nil && last != nil { Image(systemName: "arrow.left.arrow.right").font(.system(size: 10)) }
                    }
                    .font(.system(size: 12)).foregroundStyle(Theme.text2)
                }
            }
            .buttonStyle(.plain)
        }
    }
}

extension AboutSheet {

    @ViewBuilder private var links: some View {
        HStack(spacing: 10) {
            switch target.kind {
            case "artist":
                if let a = artist {
                    let following = model.likedArtists.contains(a.id)
                    ArtistPillButton(title: following ? "Following" : "Follow") { model.toggleLike(artist: a.id, name: a.name) }
                    ArtistPillButton(title: "Open \(a.kind == "channel" ? "channel" : "artist")") { model.openFromSheet(.artist(a.id)) }
                }
            case "album":
                EmptyView()
            default:
                if let album = target.album ?? about?.releases?.lazy.compactMap(\.id).first.map(Route.album) {
                    ArtistPillButton(title: "Open album") { model.openFromSheet(album) }
                }
            }
        }
    }

    @ViewBuilder private var chips: some View {
        let genres = target.kind == "artist" ? (artist?.genres ?? []) : (about?.genres ?? [])
        let lower = Set(genres.map { $0.lowercased() })
        let all = genres + (about?.tags ?? []).filter { !lower.contains($0.lowercased()) }
        if !all.isEmpty {
            FlowChips(items: all)
        }
    }

    @ViewBuilder private var description: some View {
        let shown: ShownDescription? = target.kind == "artist"
            ? (artist?.descriptionDetails ?? artist?.description.map { ShownDescription(text: $0, language: "und", sources: []) })
            : about?.description
        if let d = shown, !d.text.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(d.text).font(.system(size: 15)).foregroundStyle(Theme.text2).lineSpacing(2).lineLimit(showAll ? nil : 12)
                if d.text.count > 600 {
                    Button(showAll ? "Show less" : "Show more") { withAnimation { showAll.toggle() } }.font(.system(size: 14, weight: .bold))
                }
                if !d.sources.isEmpty { Text(d.sourceLine).font(.system(size: 12)).foregroundStyle(Theme.text3) }
            }
        } else if target.kind == "artist", artist != nil {
            Text("No biography yet.").foregroundStyle(Theme.text2)
        }
    }

    @ViewBuilder private var facts: some View {
        if target.kind == "album", let f = about?.facts {
            VStack(alignment: .leading, spacing: 8) {
                if let d = Format.releaseDate(f.releaseDate) { fact("Released", d) }
                if let l = f.label { fact("Label", l) }
                if let n = f.songCount { fact("Songs", "\(n)") }
                if let ms = f.durationMs { fact("Length", Format.longLength(ms: ms)) }
            }
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.system(size: 13)).foregroundStyle(Theme.text2).frame(width: 80, alignment: .leading)
            Text(value).font(.system(size: 14, weight: .semibold))
        }
    }

    @ViewBuilder private var releases: some View {
        let list = about?.releases ?? []
        if list.count > (target.kind == "album" ? 1 : 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text(target.kind == "album" ? "Releases" : "On these releases").font(.system(size: 17, weight: .bold))
                ForEach(Array(list.enumerated()), id: \.offset) { _, r in
                    Button {
                        if let id = r.id { model.openFromSheet(.album(id)) }
                    } label: {
                        HStack(spacing: 12) {
                            ArtworkView(path: r.coverUrl, size: 44, shape: .rounded)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.title).font(.rowTitle).foregroundStyle(Theme.text).lineLimit(1)
                                Text([AlbumKind.label(r.kind), r.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                                    .font(.rowSubtitle).foregroundStyle(Theme.text2)
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.holdable)
                    .disabled(r.id == nil)
                    .holdMenu(ActionSheetHeader(artwork: r.coverUrl, title: r.title, subtitle: AlbumKind.label(r.kind))) {
                        guard let id = r.id else { return [] }
                        return model.collectionMenu(.album(AlbumSummary(id: id, title: r.title, artists: [], artworkUrl: r.coverUrl, kind: r.kind, year: r.year)), title: r.title)
                    }
                }
            }
        }
    }
}

/// Chips that wrap onto new lines (genres and tags).
struct FlowChips: View {
    let items: [String]
    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(items, id: \.self) { g in
                Text(g).font(.system(size: 13, weight: .medium)).padding(.horizontal, 12).frame(height: 30)
                    .background(Capsule().fill(ArtistStyle.chip))
            }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
        }
        return CGSize(width: width == .infinity ? x : width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}
