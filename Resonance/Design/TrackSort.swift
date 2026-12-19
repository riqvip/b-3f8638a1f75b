import SwiftUI

/// One row of a song list; `key` is unique (a playlist can hold a song twice).
nonisolated struct SongRowItem: Identifiable, Hashable, Sendable {
    var key: String
    var track: Track
    var addedAt: String?
    var id: String { key }
}

/// A list's sort (web `track-sort.ts`); `nil` is the list's own (custom) order.
nonisolated struct ListSort: Equatable, Codable, Sendable {
    var key: String
    var dir: String

    static let descFirst: Set<String> = ["added", "released", "plays", "time", "first", "views"]
    static func first(_ key: String) -> ListSort { ListSort(key: key, dir: descFirst.contains(key) ? "desc" : "asc") }
}

nonisolated enum TrackSorting {
    static func sorted(_ rows: [SongRowItem], by sort: ListSort?) -> [SongRowItem] {
        guard let sort else { return rows }
        let asc = sort.dir == "asc"
        // Decorate once instead of parsing dates and comparing strings inside the comparator:
        // big playlists (thousands of rows) sort in a fraction of the time.
        let iso = sort.key == "added" ? isoFormatter(fractional: true) : nil
        let isoPlain = sort.key == "added" ? isoFormatter(fractional: false) : nil
        var keyed: [(row: SongRowItem, text: String?, number: Double, index: Int)] = []
        keyed.reserveCapacity(rows.count)
        for (index, row) in rows.enumerated() {
            var text: String?
            var number = 0.0
            switch sort.key {
            case "title": text = row.track.title
            case "artist": text = row.track.artists.first?.name ?? ""
            case "album": text = row.track.album?.title ?? ""
            case "added":
                number = row.addedAt.flatMap { iso?.date(from: $0) ?? isoPlain?.date(from: $0) }?.timeIntervalSince1970 ?? 0
            case "released": number = Double(row.track.album?.year ?? 0)
            case "plays": number = Double(row.track.playCount ?? 0)
            case "time": number = Double(row.track.msPlayed ?? 0)
            case "views": number = Double(row.track.views ?? 0)
            case "duration": number = Double(row.track.durationMs ?? 0)
            default: text = ""
            }
            keyed.append((row, text, number, index))
        }
        keyed.sort { a, b in
            var c = 0
            if let xs = a.text, let ys = b.text {
                let r = xs.compare(ys, options: [.caseInsensitive, .numeric, .diacriticInsensitive])
                c = r == .orderedAscending ? -1 : r == .orderedDescending ? 1 : 0
            } else if a.text == nil, b.text == nil {
                c = a.number < b.number ? -1 : a.number > b.number ? 1 : 0
            }
            if c != 0 { return asc ? c < 0 : c > 0 }
            // Ties keep the list's order, turned around when sorting downwards.
            return asc ? a.index < b.index : a.index > b.index
        }
        return keyed.map { $0.row }
    }

    private static func isoFormatter(fractional: Bool) -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        if fractional { f.formatOptions = [.withInternetDateTime, .withFractionalSeconds] }
        return f
    }

    /// Search within a list: every word must appear in the title, artists or album.
    static func matches(_ t: Track, _ needle: String) -> Bool {
        matches(t, words: words(needle))
    }

    static func words(_ needle: String) -> [String] {
        needle.lowercased().split(separator: " ").map { $0.folding(options: .diacriticInsensitive, locale: nil) }
    }

    static func matches(_ t: Track, words: [String]) -> Bool {
        guard !words.isEmpty else { return true }
        let hay = "\(t.title) \(t.artistLine) \(t.album?.title ?? "")".lowercased()
            .folding(options: .diacriticInsensitive, locale: nil)
        return words.allSatisfy { hay.contains($0) }
    }
}

/// Inputs for a collection page's derived rows. Built on the main actor and then sorted,
/// filtered and counted off it when the list is big.
nonisolated struct CollectionListInput: Sendable {
    var all: [SongRowItem] = []
    var sort: ListSort?
    var needle = ""
    /// Liked Songs plays the filtered/sorted rows; playlists play the custom order.
    var playFromShown = false
}

/// A collection page's list, filtered rows and header counts in one value.
nonisolated struct CollectionListResult: Sendable {
    var all: [SongRowItem] = []
    var shown: [SongRowItem] = []
    var songs: [Track] = []
    /// Row key → index in `songs`, so a row tap never searches the whole list.
    var playIndex: [String: Int] = [:]
    var durationMs = 0
    var onServer = 0
    var playableCount = 0
    var firstArtworkColor: String?
    var needle = ""

    var isFiltered: Bool { !needle.isEmpty }
}

nonisolated enum CollectionListBuilder {
    static func build(_ input: CollectionListInput) -> CollectionListResult {
        let needle = input.needle.trimmingCharacters(in: .whitespacesAndNewlines)
        let sorted = TrackSorting.sorted(input.all, by: input.sort)
        let shown: [SongRowItem]
        if needle.isEmpty {
            shown = sorted
        } else {
            let words = TrackSorting.words(needle)
            shown = sorted.filter { TrackSorting.matches($0.track, words: words) }
        }
        let playableRows = input.playFromShown ? shown : input.all
        var songs: [Track] = []
        songs.reserveCapacity(playableRows.count)
        var playIndex: [String: Int] = [:]
        playIndex.reserveCapacity(playableRows.count)
        for row in playableRows where !row.track.isUnavailable {
            playIndex[row.key] = songs.count
            songs.append(row.track)
        }
        var playableCount = 0
        var onServer = 0
        var durationMs = 0
        var firstArtworkColor: String?
        for row in input.all {
            let track = row.track
            durationMs += track.durationMs ?? 0
            if !track.isUnavailable {
                playableCount += 1
                if track.cached == true { onServer += 1 }
            }
            if firstArtworkColor == nil, let color = track.artworkColor { firstArtworkColor = color }
        }
        return CollectionListResult(all: input.all, shown: shown, songs: songs, playIndex: playIndex,
                                    durationMs: durationMs, onServer: onServer, playableCount: playableCount,
                                    firstArtworkColor: firstArtworkColor, needle: needle)
    }
}

/// Keeps a collection page's derived rows, and recomputes them only when the songs, sort,
/// filter or pending edits change — never on scroll. Big lists sort and filter off the main
/// actor; small ones (album-sized) stay synchronous so they render in the same frame.
@Observable
final class CollectionListModel {
    var find = ""
    private(set) var result: CollectionListResult?
    @ObservationIgnored private var input = CollectionListInput()
    @ObservationIgnored private var rebuildTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    private static let offMainThreshold = 250

    func update(all: [SongRowItem], sort: ListSort?, playFromShown: Bool) {
        input = CollectionListInput(all: all, sort: sort, needle: find, playFromShown: playFromShown)
        schedule(delay: nil)
    }

    func setFind(_ text: String) {
        find = text
        input.needle = text
        let big = input.all.count > Self.offMainThreshold
        schedule(delay: big && !text.isEmpty ? .milliseconds(60) : nil)
    }

    func clearFind() { setFind("") }

    private func schedule(delay: Duration?) {
        rebuildTask?.cancel()
        generation += 1
        let gen = generation
        let current = input
        if current.all.count <= Self.offMainThreshold && delay == nil {
            result = CollectionListBuilder.build(current)
            return
        }
        rebuildTask = Task { [weak self] in
            if let delay {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
            }
            let built = await Task.detached(priority: .userInitiated) {
                CollectionListBuilder.build(current)
            }.value
            guard !Task.isCancelled, let self, self.generation == gen else { return }
            self.result = built
        }
    }
}

/// Saved sorts, synced with the server (`/api/views`), as the web's `listViews`.
@Observable
final class ListViews {
    private(set) var server: [String: ListSort?]?

    func load(_ api: API) async {
        struct Saved: Decodable { let sortKey: String; let sortDir: String }
        struct Views: Decodable { let views: [String: Saved?] }
        guard let v = try? await api.send("GET", "/api/views", as: Views.self) else { return }
        server = v.views.mapValues { $0.map { ListSort(key: $0.sortKey, dir: $0.sortDir) } }
    }

    func sort(_ list: String, fallback: ListSort? = nil) -> ListSort? {
        if let server, let entry = server[list] { return entry }
        if let data = UserDefaults.standard.data(forKey: "sort.\(list)"), let s = try? JSONDecoder().decode(ListSort?.self, from: data) { return s }
        return fallback
    }

    func set(_ list: String, _ sort: ListSort?, api: API?) {
        if server != nil { server?[list] = .some(sort) }
        UserDefaults.standard.set(try? JSONEncoder().encode(sort), forKey: "sort.\(list)")
        guard let api else { return }
        struct Body: Encodable { let sortKey: String; let sortDir: String }
        Task {
            if let sort { try? await api.call("PUT", "/api/views/\(list.queryEscaped)", body: Body(sortKey: sort.key, sortDir: sort.dir)) }
            else { _ = try? await api.raw("PUT", "/api/views/\(list.queryEscaped)", body: Data("null".utf8)) }
        }
    }
}

/// The sort chip ("Recently added ≡"): a native menu of the list's sorts; picking the current
/// one again turns its direction around.
struct SortChip: View {
    let sorts: [(String, String)]
    @Binding var sort: ListSort?
    /// "View as" List or Compact (web `listViews.view`), when the list offers it.
    var compact: Binding<Bool>?

    var body: some View {
        Menu {
            Section("Sort by") {
                ForEach(sorts, id: \.0) { key, label in
                    Button {
                        Haptics.selection()
                        if key == "custom" { sort = nil }
                        else if sort?.key == key { sort = ListSort(key: key, dir: sort?.dir == "asc" ? "desc" : "asc") }
                        else { sort = .first(key) }
                    } label: {
                        let on = key == "custom" ? sort == nil : sort?.key == key
                        if on {
                            Label(label, systemImage: key == "custom" ? "checkmark" : (sort?.dir == "asc" ? "arrow.up" : "arrow.down"))
                        } else {
                            Text(label)
                        }
                    }
                }
            }
            if let compact {
                Section("View as") {
                    Picker("View as", selection: compact) {
                        Label("List", systemImage: "list.bullet").tag(false)
                        Label("Compact", systemImage: "list.dash").tag(true)
                    }
                }
            }
        } label: {
            GlassChipLabel(title: sorts.first { $0.0 == (sort?.key ?? "custom") }?.1 ?? "Custom order",
                           systemImage: "arrow.up.arrow.down")
        }
        .accessibilityLabel("Sort")
    }
}
