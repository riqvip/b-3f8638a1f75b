import Charts
import SwiftUI

/// Listening stats, like the web's Stats page: a range, the totals, top songs, artists and
/// albums, listening over time, the listening clock, streaks and devices.
struct StatsView: View {
    @Environment(AppModel.self) private var model
    /// Opened for one month (its first day); picking a range leaves it.
    @State private var month: String?
    @State private var range: StatsRange?
    @State private var topKind = "tracks"
    @State private var data: StatsData?
    @State private var error: Error?
    /// Days and hours are counted in it, on every device.
    @State private var timeZone: String?
    /// Server 1.1.0. Nil while loading, and on an older server.
    @State private var records: StatsRecords?
    @State private var countries: StatsCountries?
    /// The day opened in the calendar.
    @State private var day: String?

    init(month: String? = nil) {
        _month = State(initialValue: month)
        _range = State(initialValue: month == nil ? .weeks4 : nil)
    }

    private var query: String { range?.query ?? Self.monthQuery(month ?? "") }
    private var bucket: String { range?.bucket ?? "day" }
    private var tasteBucket: String { range?.tasteBucket ?? "week" }

    /// The days of the month that starts on `first`.
    nonisolated static func monthQuery(_ first: String) -> String {
        let parts = first.split(separator: "-").compactMap { Int($0) }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .gmt
        guard parts.count == 3, let date = cal.date(from: DateComponents(year: parts[0], month: parts[1], day: 1)),
              let days = cal.range(of: .day, in: .month, for: date)?.count else { return "" }
        return "from=\(first)&to=\(first.prefix(8))\(days)"
    }

    enum StatsRange: String, CaseIterable, Identifiable {
        case weeks4 = "4 weeks", months6 = "6 months", year = "This year", all = "All time"
        var id: String { rawValue }

        var query: String {
            let cal = Calendar.current
            let today = Date()
            let f = DateFormatter()
            f.calendar = cal
            f.dateFormat = "yyyy-MM-dd"
            let from: Date? = switch self {
            case .weeks4: cal.date(byAdding: .day, value: -27, to: today)
            case .months6: cal.date(byAdding: .month, value: -6, to: today)
            case .year: cal.date(from: cal.dateComponents([.year], from: today))
            case .all: nil
            }
            guard let from else { return "" }
            return "from=\(f.string(from: from))&to=\(f.string(from: today))"
        }

        /// Steps of the taste chart: enough to see a change, few enough that each holds some plays.
        var tasteBucket: String {
            switch self {
            case .weeks4, .months6: "week"
            case .year: "month"
            case .all: "quarter"
            }
        }

        var bucket: String {
            switch self {
            case .weeks4: "day"
            case .months6: "week"
            case .year: "month"
            case .all: "year"
            }
        }
    }

    struct StatsData {
        var overview: StatsOverview
        var top: [String: [TopItem]]
        var timeline: Timeline
        var clock: ListeningClock
        var streaks: Streaks
        var devices: DeviceStats
    }

    var body: some View {
        ScrollViewReader { scroll in
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if range == nil, let first = month.flatMap(Self.parseDay) {
                    Text(first.formatted(.dateTime.month(.wide).year())).font(.sectionTitle).foregroundStyle(Theme.text)
                        .padding(.horizontal, Theme.pagePadding)
                }
                Picker("Range", selection: $range) {
                    ForEach(StatsRange.allCases) { Text($0.rawValue).tag(Optional($0)) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Theme.pagePadding)
                if let data {
                    overview(data.overview)
                    topSection(data.top)
                    if let records {
                        StatsCalendar(day: $day).id("calendar")
                        StatsRecordTiles(records: records) { picked in
                            day = picked
                            withAnimation { scroll.scrollTo("calendar", anchor: .top) }
                        }
                    }
                    timeline(data.timeline)
                    if records != nil { StatsTasteChart(range: query, bucket: tasteBucket) }
                    clock(data.clock)
                    streaks(data.streaks)
                    devices(data.devices)
                    if let countries { StatsWorldMap(countries: countries) }
                    if let timeZone { zone(timeZone) }
                } else if let error {
                    ErrorView(error: error) { await load() }
                } else {
                    LoadingView().frame(height: 300)
                }
            }
            .padding(.vertical, 12)
        }
        }
        .background(Theme.bg)
        .navigationTitle("Stats")
        .task(id: range) { await load() }
        .task {
            struct Zone: Decodable { let homeTz: String }
            timeZone = (try? await model.api?.send("GET", "/api/settings/analytics", as: Zone.self))?.homeTz
        }
        .refreshable { await load() }
        .accessibilityIdentifier("statsPage")
    }

    private func load() async {
        guard let api = model.api else { return }
        if api.demo != nil { (data, records, countries) = (DemoData().stats, DemoData().records, DemoData().countries); return }
        let q = query
        let amp = q.isEmpty ? "" : "&\(q)"
        do {
            async let overview: StatsOverview = api.sendOffMain("GET", "/api/stats/overview?\(q)")
            async let tracks: TopList = api.sendOffMain("GET", "/api/stats/top?kind=tracks&by=plays&limit=10\(amp)")
            async let artists: TopList = api.sendOffMain("GET", "/api/stats/top?kind=artists&by=plays&limit=10\(amp)")
            async let albums: TopList = api.sendOffMain("GET", "/api/stats/top?kind=albums&by=plays&limit=10\(amp)")
            async let timeline: Timeline = api.sendOffMain("GET", "/api/stats/timeline?bucket=\(bucket)\(amp)")
            async let clock: ListeningClock = api.sendOffMain("GET", "/api/stats/clock?\(q)")
            async let streaks: Streaks = api.sendOffMain("GET", "/api/stats/streaks?\(q)")
            async let devices: DeviceStats = api.sendOffMain("GET", "/api/stats/devices?\(q)")
            data = try await StatsData(overview: overview, top: ["tracks": tracks.items, "artists": artists.items, "albums": albums.items],
                                       timeline: timeline, clock: clock, streaks: streaks, devices: devices)
            error = nil
            // On their own: an older server doesn't have them.
            async let newRecords = try? api.sendOffMain("GET", "/api/stats/records?\(q)", as: StatsRecords.self)
            async let newCountries = try? api.sendOffMain("GET", "/api/stats/countries?\(q)", as: StatsCountries.self)
            let (r, c) = await (newRecords, newCountries)
            if !Task.isCancelled { (records, countries) = (r, c) }
        } catch is CancellationError {
        } catch {
            // The numbers on screen are another range's by now.
            data = nil
            self.error = error
        }
    }

    private func zone(_ now: String) -> some View {
        HStack {
            Text("Days and hours are counted in").font(.system(size: 13)).foregroundStyle(Theme.text2)
            Picker("Home time zone", selection: Binding(get: { now }, set: { setZone($0, before: now) })) {
                ForEach(Set(TimeZone.knownTimeZoneIdentifiers + [now, "UTC"]).sorted(), id: \.self) {
                    Text($0.replacingOccurrences(of: "_", with: " ")).tag($0)
                }
            }
            .labelsHidden().tint(Theme.text)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.pagePadding)
    }

    private func setZone(_ next: String, before: String) {
        timeZone = next
        model.change("change the time zone", undo: { timeZone = before }) {
            try await model.api?.call("PUT", "/api/settings/analytics", body: ["home_tz": next])
            await load()
        }
    }

    // MARK: Sections

    private func overview(_ o: StatsOverview) -> some View {
        let hours = Double(o.msPlayed) / 3_600_000
        let tiles: [(String, String, String?)] = [
            ("Minutes listened", (o.msPlayed / 60000).formatted(), change(o.msPlayed, o.previous?.msPlayed)),
            ("Plays", o.plays.formatted(), change(o.plays, o.previous?.plays)),
            ("Songs", o.tracks.formatted(), o.newTracks > 0 ? "\(o.newTracks.formatted()) new" : nil),
            ("Artists", o.artists.formatted(), o.newArtists > 0 ? "\(o.newArtists.formatted()) new" : nil),
            ("Albums", o.albums.formatted(), nil),
            ("Active days", "\(o.activeDays) of \(o.days)", hours > 0 ? String(format: "%.1f h a day", hours / Double(max(o.activeDays, 1))) : nil),
        ]
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(tiles, id: \.0) { tile in
                VStack(alignment: .leading, spacing: 4) {
                    Text(tile.0).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text2)
                    Text(tile.1).font(.system(size: 24, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
                    if let sub = tile.2 { Text(sub).font(.system(size: 12)).foregroundStyle(Theme.text2) }
                }
                .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface2))
            }
        }
        .padding(.horizontal, Theme.pagePadding)
    }

    private func change(_ now: Int, _ before: Int?) -> String? {
        guard let before, before > 0 else { return nil }
        let pct = Int(((Double(now) - Double(before)) / Double(before) * 100).rounded())
        return pct >= 0 ? "+\(pct)% on the period before" : "\(pct)% on the period before"
    }

    private func topSection(_ top: [String: [TopItem]]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Top").font(.sectionTitle).padding(.horizontal, Theme.pagePadding)
            Picker("Kind", selection: $topKind) {
                Text("Songs").tag("tracks")
                Text("Artists").tag("artists")
                Text("Albums").tag("albums")
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, Theme.pagePadding)
            let items = top[topKind] ?? []
            if items.isEmpty {
                Text("Nothing played in this range.").foregroundStyle(Theme.text2).padding(.horizontal, Theme.pagePadding)
            }
            ForEach(items, id: \.rank) { item in topRow(item) }
        }
    }

    private func topRow(_ item: TopItem) -> some View {
        let title = item.track?.title ?? item.artist?.name ?? item.album?.title ?? item.genre ?? ""
        let subtitle = item.track?.artistLine ?? item.album?.artistLine ?? ""
        let art = item.track?.artworkUrl ?? item.artist?.artworkUrl ?? item.album?.artworkUrl
        return Button {
            Haptics.tap()
            if let t = item.track { model.player.play([t], at: 0, context: PlayContext(type: "stats"), title: "Stats") }
            else if let a = item.artist { model.open(.artist(a.id)) }
            else if let a = item.album { model.open(.album(a.id)) }
        } label: {
            HStack(spacing: 12) {
                Text("\(item.rank)").font(.system(size: 15, weight: .bold)).monospacedDigit().frame(width: 26)
                ArtworkView(path: art, size: 48, shape: item.artist != nil ? .circle : .square)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.rowTitle).foregroundStyle(Theme.text).lineLimit(1)
                    if !subtitle.isEmpty { Text(subtitle).font(.rowSubtitle).foregroundStyle(Theme.text2).lineLimit(1) }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(Int(item.plays).formatted()) plays").font(.system(size: 12)).foregroundStyle(Theme.text2)
                    movement(item)
                }
            }
            .padding(.horizontal, Theme.pagePadding)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func movement(_ item: TopItem) -> some View {
        if let prev = item.previousRank {
            if prev > item.rank { Label("\(prev - item.rank)", systemImage: "arrow.up").font(.system(size: 11)).foregroundStyle(Theme.text) }
            else if prev < item.rank { Label("\(item.rank - prev)", systemImage: "arrow.down").font(.system(size: 11)).foregroundStyle(Theme.text3) }
        } else {
            Text("New").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text)
        }
    }

    private func timeline(_ t: Timeline) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Listening over time").font(.sectionTitle)
            Chart(t.items, id: \.start) { p in
                BarMark(x: .value("When", Self.parseDay(p.start) ?? .now, unit: unit), y: .value("Minutes", p.msPlayed / 60000))
                    .foregroundStyle(Theme.text.gradient)
                    .cornerRadius(3)
            }
            .chartYAxis { AxisMarks(position: .leading) }
            .frame(height: 180)
        }
        .padding(.horizontal, Theme.pagePadding)
    }

    private var unit: Calendar.Component {
        switch bucket {
        case "day": .day
        case "week": .weekOfYear
        case "month": .month
        default: .year
        }
    }

    nonisolated static func parseDay(_ s: String) -> Date? {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: String(s.prefix(10)))
    }

    private func clock(_ c: ListeningClock) -> some View {
        let peak = max(1, c.cells.map(\.msPlayed).max() ?? 1)
        let byKey = Dictionary(c.cells.map { ("\($0.weekday)-\($0.hour)", $0) }, uniquingKeysWith: { a, _ in a })
        let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        return VStack(alignment: .leading, spacing: 10) {
            Text("When you listen").font(.sectionTitle)
            VStack(spacing: 3) {
                ForEach(0..<7, id: \.self) { d in
                    HStack(spacing: 3) {
                        Text(days[d]).font(.system(size: 10)).foregroundStyle(Theme.text2).frame(width: 28, alignment: .leading)
                        ForEach(0..<24, id: \.self) { h in
                            let cell = byKey["\(d)-\(h)"]
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Theme.text.opacity(0.08 + 0.92 * Double(cell?.msPlayed ?? 0) / Double(peak)))
                                .frame(height: 12)
                        }
                    }
                }
                HStack {
                    Spacer().frame(width: 28)
                    ForEach(["0", "6", "12", "18", "23"], id: \.self) { h in
                        Text(h).font(.system(size: 9)).foregroundStyle(Theme.text3)
                        if h != "23" { Spacer() }
                    }
                }
            }
        }
        .padding(.horizontal, Theme.pagePadding)
    }

    private func streaks(_ s: Streaks) -> some View {
        HStack(spacing: 10) {
            streakTile("Current streak", s.current)
            streakTile("Longest streak", s.longest)
        }
        .padding(.horizontal, Theme.pagePadding)
    }

    private func streakTile(_ title: String, _ s: Streak?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text2)
            Text(s.map { $0.days == 1 ? "1 day" : "\($0.days) days" } ?? "—").font(.system(size: 22, weight: .bold))
            if let s, let from = Self.parseDay(s.from), let to = Self.parseDay(s.to) {
                Text("\(from.formatted(.dateTime.day().month())) – \(to.formatted(.dateTime.day().month().year()))")
                    .font(.system(size: 11)).foregroundStyle(Theme.text3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface2))
    }

    private func devices(_ d: DeviceStats) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Devices").font(.sectionTitle)
            let total = max(1, d.items.reduce(0) { $0 + $1.msPlayed })
            ForEach(d.items.prefix(6), id: \.name) { item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(item.name).font(.system(size: 14, weight: .medium))
                        Spacer()
                        Text("\(Int((Double(item.msPlayed) / Double(total) * 100).rounded()))%").font(.system(size: 13)).foregroundStyle(Theme.text2)
                    }
                    GeometryReader { geo in
                        Capsule().fill(Theme.surface3)
                            .overlay(alignment: .leading) {
                                Capsule().fill(Theme.text).frame(width: geo.size.width * Double(item.msPlayed) / Double(total))
                            }
                    }
                    .frame(height: 6)
                }
            }
        }
        .padding(.horizontal, Theme.pagePadding)
    }
}
