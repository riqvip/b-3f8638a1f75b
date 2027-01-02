import Charts
import SwiftUI

// What Stats says about the listener, like the web's (server 1.1.0): a calendar of the year, sessions and records, how taste
// changed, and where the artists come from. Each loads on its own, so an older server only misses these.

nonisolated struct StatsRecords: Decodable, Sendable {
    nonisolated struct Session: Decodable, Sendable { var from: String; var to: String; var msPlayed: Int; var plays: Int; var tracks: Int }
    nonisolated struct Day: Decodable, Sendable { var day: String; var msPlayed: Int; var plays: Int; var tracks: Int }
    nonisolated struct Month: Decodable, Sendable { var start: String; var msPlayed: Int; var plays: Int }
    nonisolated struct Song: Decodable, Sendable { var day: String; var plays: Int; var track: Track }
    nonisolated struct Artist: Decodable, Sendable { var day: String; var plays: Int; var artist: ArtistSummary }
    nonisolated struct NewSongs: Decodable, Sendable { var day: String; var tracks: Int }
    nonisolated struct Break: Decodable, Sendable { var from: String; var to: String; var days: Int }
    var sessions: Int
    var medianSessionMs: Int?
    var longestSession: Session?
    var biggestDay: Day?
    var biggestMonth: Month?
    var mostDifferentSongs: Day?
    var mostNewSongs: NewSongs?
    var songInADay: Song?
    var artistInADay: Artist?
    var longestBreak: Break?
}

nonisolated struct StatsTaste: Decodable, Sendable {
    nonisolated struct Bucket: Decodable, Sendable { var start: String; var plays: Double }
    nonisolated struct Series: Decodable, Sendable { var name: String; var plays: [Double] }
    var buckets: [Bucket]
    var series: [Series]
    var coverage: Double

    nonisolated struct Share: Identifiable, Sendable {
        var name: String
        var start: Date
        var share: Double
        /// Runs of steps with music: a gap in the listening is a gap in the chart.
        var run: Int
        var id: String { "\(name)|\(start.timeIntervalSince1970)" }
    }

    var names: [String] { series.map(\.name) + ["Others"] }

    /// Every step's shares, adding up to 1, with everybody else on top.
    var shares: [Share] {
        var out: [Share] = []
        var run = 0
        for (i, b) in buckets.enumerated() {
            guard b.plays > 0, let start = StatsView.parseDay(b.start) else { run += 1; continue }
            var rest = 1.0
            for s in series {
                let share = i < s.plays.count ? s.plays[i] / b.plays : 0
                rest -= share
                out.append(Share(name: s.name, start: start, share: share, run: run))
            }
            out.append(Share(name: "Others", start: start, share: max(0, rest), run: run))
        }
        return out
    }
}

nonisolated struct StatsCountries: Decodable, Sendable {
    nonisolated struct Entry: Decodable, Sendable { var artist: ArtistSummary; var plays: Int }
    nonisolated struct Country: Decodable, Sendable { var country: String?; var artists: Int; var plays: Int; var top: [Entry] }
    var items: [Country]
    var coverage: Double
}

/// The map file the web uses too (scripts/world-map.mjs): rings of [x, y, dx, dy, …] per country, dots for the smallest.
nonisolated struct WorldShapes: Decodable, Sendable {
    var w: Double
    var h: Double
    var shapes: [String: [[Double]]]
    var dots: [String: [Double]]

    static let shared: WorldShapes? = Bundle.main.url(forResource: "world", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(WorldShapes.self, from: $0) }

    func path(_ code: String, scale: Double) -> Path? {
        guard let rings = shapes[code] else { return nil }
        var path = Path()
        for ring in rings where ring.count >= 6 {
            var at = CGPoint(x: ring[0] * scale, y: ring[1] * scale)
            path.move(to: at)
            for i in stride(from: 2, to: ring.count - 1, by: 2) {
                at = CGPoint(x: at.x + ring[i] * scale, y: at.y + ring[i + 1] * scale)
                path.addLine(to: at)
            }
            path.closeSubpath()
        }
        return path
    }

    static func name(_ code: String) -> String { Locale(identifier: "en").localizedString(forRegionCode: code) ?? code }

    /// Steps of the map's colour, each a multiple of the last: plays are spread very unevenly over countries.
    static func level(_ plays: Int, of most: Int) -> Double {
        guard plays > 0 else { return 0 }
        guard most > 1 else { return 1 }
        return max(0.2, (log(Double(plays) + 1) / log(Double(most) + 1) * 5).rounded(.up) / 5)
    }
}

/// The days of a year for the calendar, with how strongly each is coloured.
nonisolated enum YearGrid {
    nonisolated struct Day: Identifiable, Sendable { var id: String; var number: Int; var plays: Int; var ms: Int; var level: Double }

    /// The levels are set by a busy but usual day (nine out of ten have less), so one extraordinary day doesn't turn all others pale.
    static func months(_ year: Int, _ items: [TimelinePoint]) -> [[Day]] {
        let by = Dictionary(items.map { (String($0.start.prefix(10)), $0) }, uniquingKeysWith: { a, _ in a })
        let busy = items.map(\.msPlayed).filter { $0 > 0 }.sorted()
        let full = busy.isEmpty ? 1 : busy[min(busy.count - 1, busy.count * 9 / 10)]
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .gmt
        return (1...12).map { month in
            guard let first = cal.date(from: DateComponents(year: year, month: month, day: 1)), let days = cal.range(of: .day, in: .month, for: first) else { return [] }
            return days.map { d in
                let id = String(format: "%04d-%02d-%02d", year, month, d)
                let ms = by[id]?.msPlayed ?? 0
                return Day(id: id, number: d, plays: by[id]?.plays ?? 0, ms: ms, level: ms > 0 ? min(1, max(0.2, (Double(ms) / Double(full) * 5).rounded(.up) / 5)) : 0)
            }
        }
    }

    /// How many columns a month starts in, with weeks from Monday.
    static func offset(_ year: Int, _ month: Int) -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .gmt
        guard let first = cal.date(from: DateComponents(year: year, month: month, day: 1)) else { return 0 }
        return (cal.component(.weekday, from: first) + 5) % 7
    }
}

private func spoken(_ ms: Int) -> String {
    let minutes = Int((Double(ms) / 60_000).rounded())
    return minutes < 60 ? "\(minutes) min" : "\((minutes / 60).formatted()) h \(minutes % 60) min"
}

private func dayText(_ day: String, year: Bool = true) -> String {
    guard let date = StatsView.parseDay(day) else { return day }
    return year ? date.formatted(.dateTime.day().month().year()) : date.formatted(.dateTime.day().month())
}

/// The time in "2026-03-01T23:30:00", which has no zone: it is the listener's own.
private func timeText(_ s: String) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
    return f.date(from: String(s.prefix(19)))?.formatted(date: .omitted, time: .shortened) ?? ""
}

/// The year as squares, and the opened day with what was played.
struct StatsCalendar: View {
    @Environment(AppModel.self) private var model
    @Binding var day: String?
    @State private var year = Calendar.current.component(.year, from: Date())
    @State private var firstYear: Int?
    @State private var months: [[YearGrid.Day]] = []
    @State private var failed = false
    @State private var songs: [TopItem]?

    private var thisYear: Int { Calendar.current.component(.year, from: Date()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Calendar").font(.sectionTitle)
                Spacer()
                step("chevron.left", "The year before", year > (firstYear ?? year)) { show(year - 1) }
                Text(verbatim: "\(year)").font(.system(size: 16, weight: .bold)).monospacedDigit()
                step("chevron.right", "The next year", year < thisYear) { show(year + 1) }
            }
            if failed {
                Button("Couldn’t load the calendar. Try again") { Task { await load() } }.font(.system(size: 14, weight: .semibold))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 3), spacing: 14) {
                ForEach(Array(months.enumerated()), id: \.offset) { i, days in month(i + 1, days) }
            }
            if let day { opened(day) }
        }
        .padding(.horizontal, Theme.pagePadding)
        .task(id: year) { await load() }
        .task {
            struct Span: Decodable { struct Range: Decodable { let firstPlay: String? }; let range: Range }
            let first = (try? await model.api?.send("GET", "/api/stats/overview", as: Span.self))?.range.firstPlay
            firstYear = first.flatMap { Int($0.prefix(4)) }
        }
        .onChange(of: day) { _, new in
            if let new, let y = Int(new.prefix(4)), y != year { year = y }
        }
        .task(id: day) { await loadDay() }
        .accessibilityIdentifier("statsCalendar")
    }

    private func step(_ icon: String, _ label: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: { Image(systemName: icon).font(.system(size: 15, weight: .semibold)).frame(width: 40, height: 40) }
            .foregroundStyle(on ? Theme.text : Theme.text3.opacity(0.4)).disabled(!on).accessibilityLabel(label)
    }

    private func show(_ next: Int) {
        day = nil
        year = next
    }

    private func month(_ number: Int, _ days: [YearGrid.Day]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(Calendar.current.shortMonthSymbols[number - 1]).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.text2)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                ForEach(0..<YearGrid.offset(year, number), id: \.self) { _ in Color.clear.aspectRatio(1, contentMode: .fit) }
                ForEach(days) { d in square(d) }
            }
        }
    }

    private func square(_ d: YearGrid.Day) -> some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(d.level > 0 ? Theme.accent.opacity(0.12 + 0.88 * d.level) : Theme.surface2)
            .overlay { if d.id == day { RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.text, lineWidth: 2) } }
            .aspectRatio(1, contentMode: .fit)
            .contentShape(Rectangle())
            .onTapGesture { Haptics.tap(); day = day == d.id ? nil : d.id }
            .accessibilityElement()
            .accessibilityLabel("\(dayText(d.id)), \(d.plays > 0 ? "\(spoken(d.ms)), \(d.plays) plays" : "no music")")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { day = d.id }
    }

    /// The squares are small for a finger: the arrows go on to the next day with music.
    private func opened(_ day: String) -> some View {
        let all = months.flatMap { $0 }
        let at = all.first { $0.id == day }
        let before = all.last { $0.id < day && $0.plays > 0 }, after = all.first { $0.id > day && $0.plays > 0 }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(StatsView.parseDay(day)?.formatted(.dateTime.weekday(.wide).day().month(.wide).year()) ?? day).font(.system(size: 16, weight: .bold))
                    if let at { Text(at.plays > 0 ? "\(spoken(at.ms)) · \(at.plays) plays" : "No music").font(.system(size: 13)).foregroundStyle(Theme.text2) }
                }
                Spacer()
                step("chevron.left", "The day with music before", before != nil) { self.day = before?.id }
                step("chevron.right", "The next day with music", after != nil) { self.day = after?.id }
            }
            if let songs {
                ForEach(songs, id: \.rank) { item in
                    if let t = item.track {
                        Button { Haptics.tap(); model.player.play([t], at: 0, context: PlayContext(type: "stats"), title: "Stats") } label: {
                            HStack(spacing: 12) {
                                ArtworkView(path: t.artworkUrl, size: 40, shape: .square)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t.title).font(.rowTitle).foregroundStyle(Theme.text).lineLimit(1)
                                    Text(t.artistLine).font(.rowSubtitle).foregroundStyle(Theme.text2).lineLimit(1)
                                }
                                Spacer()
                                Text(Int(item.plays) == 1 ? "1 play" : "\(Int(item.plays)) plays").font(.system(size: 12)).foregroundStyle(Theme.text2)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else if (at?.plays ?? 0) > 0 {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface2))
    }

    private func load() async {
        guard let api = model.api else { return }
        let asked = year
        if api.demo != nil { months = YearGrid.months(asked, DemoData().stats.timeline.items); return }
        if months.isEmpty { months = YearGrid.months(asked, []) }
        do {
            let t: Timeline = try await api.sendOffMain("GET", "/api/stats/timeline?bucket=day&from=\(asked)-01-01&to=\(asked)-12-31")
            guard asked == year else { return }
            months = YearGrid.months(asked, t.items)
            failed = false
        } catch is CancellationError {
        } catch {
            if asked == year { failed = true }
        }
    }

    private func loadDay() async {
        songs = nil
        guard let day, let api = model.api else { return }
        if api.demo != nil { songs = Array((DemoData().stats.top["tracks"] ?? []).prefix(5)); return }
        let list = try? await api.sendOffMain("GET", "/api/stats/top?kind=tracks&by=plays&limit=20&from=\(day)&to=\(day)", as: TopList.self)
        if !Task.isCancelled { songs = list?.items ?? [] }
    }
}

struct StatsRecordTiles: View {
    var records: StatsRecords
    var open: (String) -> Void

    private struct Tile: Identifiable { var id: String; var value: String; var note: String; var day: String? }

    private var tiles: [Tile] {
        let r = records
        var out: [Tile] = []
        if let s = r.longestSession {
            let d = String(s.from.prefix(10))
            out.append(Tile(id: "Longest session", value: spoken(s.msPlayed), note: "\(dayText(d)), \(timeText(s.from)) – \(timeText(s.to))", day: d))
        }
        if let d = r.biggestDay { out.append(Tile(id: "Biggest day", value: spoken(d.msPlayed), note: "\(dayText(d.day)) · \(d.plays) plays", day: d.day)) }
        if let m = r.biggestMonth {
            let name = StatsView.parseDay(m.start)?.formatted(.dateTime.month(.wide).year()) ?? m.start
            out.append(Tile(id: "Biggest month", value: spoken(m.msPlayed), note: "\(name) · \(m.plays.formatted()) plays"))
        }
        if let s = r.songInADay { out.append(Tile(id: "One song in a day", value: "\(s.plays) times", note: "\(s.track.title) · \(dayText(s.day))", day: s.day)) }
        if let a = r.artistInADay { out.append(Tile(id: "One artist in a day", value: "\(a.plays) plays", note: "\(a.artist.name) · \(dayText(a.day))", day: a.day)) }
        if let d = r.mostDifferentSongs { out.append(Tile(id: "Most different songs", value: d.tracks.formatted(), note: "in a day, \(dayText(d.day))", day: d.day)) }
        if let n = r.mostNewSongs { out.append(Tile(id: "Most new songs", value: n.tracks.formatted(), note: "in a day, \(dayText(n.day))", day: n.day)) }
        if let b = r.longestBreak {
            out.append(Tile(id: "Longest break", value: b.days == 1 ? "1 day" : "\(b.days) days", note: b.days == 1 ? dayText(b.from) : "\(dayText(b.from, year: false)) – \(dayText(b.to))"))
        }
        if let m = r.medianSessionMs { out.append(Tile(id: "Usual session", value: spoken(m), note: "Half of your \(r.sessions.formatted()) are longer")) }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sessions and records").font(.sectionTitle)
            if tiles.isEmpty { Text("Nothing played in this range.").foregroundStyle(Theme.text2) }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(tiles) { t in
                    Button { if let day = t.day { Haptics.tap(); open(day) } } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(t.id).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text2)
                            Text(t.value).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.6)
                            Text(t.note).font(.system(size: 12)).foregroundStyle(Theme.text2).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface2))
                    }
                    .buttonStyle(.plain)
                    // Not `disabled`: that greys the card out, as if its number didn't count.
                    .allowsHitTesting(t.day != nil)
                }
            }
        }
        .padding(.horizontal, Theme.pagePadding)
    }
}

struct StatsTasteChart: View {
    @Environment(AppModel.self) private var model
    /// "from=…&to=…", empty for all time.
    var range: String
    var bucket: String
    @State private var kind = "genres"
    @State private var taste: StatsTaste?
    @State private var at: Date?

    /// The web's colours, checked for colour-blind viewers next to each other in this order. Grey is everybody else.
    private static let colors = ["#338ced", "#e76624", "#00a888", "#d28e05", "#e24d8b", "#0aac23", "#9887ef"].map { Color(hex: $0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Taste over time").font(.sectionTitle)
            Picker("Taste by", selection: $kind) {
                Text("Genres").tag("genres")
                Text("Artists").tag("artists")
            }
            .pickerStyle(.segmented)
            if let taste {
                if taste.series.isEmpty { Text("Nothing known yet for this range.").foregroundStyle(Theme.text2) } else { chart(taste) }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 220)
            }
        }
        .padding(.horizontal, Theme.pagePadding)
        .task(id: "\(kind)|\(range)") { await load() }
    }

    private func chart(_ t: StatsTaste) -> some View {
        let shares = t.shares, names = t.names
        let dates = Array(Set(shares.map(\.start))).sorted()
        let near = at.flatMap { x in dates.min { abs($0.timeIntervalSince(x)) < abs($1.timeIntervalSince(x)) } }
        let title = { (s: String) in s.prefix(1).uppercased() + s.dropFirst() }
        return VStack(alignment: .leading, spacing: 10) {
            Chart {
                ForEach(shares) { s in
                    AreaMark(x: .value("When", s.start), y: .value("Share", s.share), series: .value("Who", "\(s.name)|\(s.run)"), stacking: .standard)
                        .foregroundStyle(by: .value("Name", title(s.name)))
                }
                if let near { RuleMark(x: .value("When", near)).foregroundStyle(Theme.text) }
            }
            .chartForegroundStyleScale(domain: names.map(title), range: Array(Self.colors.prefix(t.series.count)) + [Theme.text3.opacity(0.35)])
            .chartYScale(domain: 0...1)
            .chartYAxis { AxisMarks(position: .leading, values: [0, 0.5, 1]) { AxisGridLine(); AxisValueLabel(format: FloatingPointFormatStyle<Double>.Percent()) } }
            .chartXSelection(value: $at)
            .chartLegend(spacing: 10)
            .frame(height: 300)
            if let near {
                VStack(alignment: .leading, spacing: 3) {
                    Text(near.formatted(bucket != "week" ? .dateTime.month(.wide).year() : .dateTime.day().month().year())).font(.system(size: 13, weight: .semibold))
                    ForEach(shares.filter { $0.start == near && $0.share > 0.005 }) { s in
                        HStack {
                            Text(title(s.name)).lineLimit(1)
                            Spacer()
                            Text("\(Int((s.share * 100).rounded()))%").monospacedDigit().foregroundStyle(Theme.text)
                        }
                        .font(.system(size: 13)).foregroundStyle(Theme.text2)
                    }
                }
            } else {
                Text("Touch the chart to see a moment\(t.coverage < 0.98 ? ". Known for \(Int((t.coverage * 100).rounded()))% of your plays" : "")")
                    .font(.system(size: 12)).foregroundStyle(Theme.text2)
            }
        }
    }

    private func load() async {
        guard let api = model.api else { return }
        if api.demo != nil { taste = DemoData().taste; return }
        let next = try? await api.sendOffMain("GET", "/api/stats/taste?kind=\(kind)&bucket=\(bucket)\(range.isEmpty ? "" : "&\(range)")", as: StatsTaste.self)
        if !Task.isCancelled { taste = next ?? StatsTaste(buckets: [], series: [], coverage: 1); at = nil }
    }
}

struct StatsWorldMap: View {
    @Environment(AppModel.self) private var model
    var countries: StatsCountries
    @State private var picked: String?
    @State private var all = false

    var body: some View {
        let known = countries.items.filter { $0.country != nil }
        let most = known.map(\.plays).max() ?? 1, total = max(1, known.reduce(0) { $0 + $1.plays })
        VStack(alignment: .leading, spacing: 12) {
            Text("Where your artists come from").font(.sectionTitle)
            if let world = WorldShapes.shared { map(world, known, most) }
            if known.isEmpty {
                Text(countries.items.isEmpty ? "Nothing played in this range." : "Resonance is still finding out where your artists come from. The first ones appear within minutes.")
                    .font(.system(size: 14)).foregroundStyle(Theme.text2)
            }
            ForEach(all ? known : Array(known.prefix(8)), id: \.country) { c in
                row(c, share: Double(c.plays) / Double(total), bar: Double(c.plays) / Double(most))
                if picked == c.country { artists(c) }
            }
            if known.count > 8 {
                Button(all ? "Show less" : "Show all \(known.count)") { Haptics.tap(); all.toggle() }.font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text2)
            }
            if !known.isEmpty && countries.coverage < 0.98 {
                Text("Known for \(Int((countries.coverage * 100).rounded()))% of your plays").font(.system(size: 12)).foregroundStyle(Theme.text2)
            }
        }
        .padding(.horizontal, Theme.pagePadding)
        .accessibilityIdentifier("statsWorld")
    }

    /// The list below has the same countries as buttons; on this picture they are too small for a finger.
    private func map(_ world: WorldShapes, _ known: [StatsCountries.Country], _ most: Int) -> some View {
        let plays = Dictionary(known.map { ($0.country ?? "", $0.plays) }, uniquingKeysWith: { a, _ in a })
        return Canvas { context, size in
            let scale = size.width / world.w
            for code in world.shapes.keys {
                guard let path = world.path(code, scale: scale) else { continue }
                let level = WorldShapes.level(plays[code] ?? 0, of: most)
                context.fill(path, with: .color(level > 0 ? Theme.accent.opacity(0.15 + 0.85 * level) : Theme.surface3))
                context.stroke(path, with: .color(code == picked ? Theme.text : Theme.bg), lineWidth: code == picked ? 1.5 : 0.4)
            }
            for (code, at) in world.dots where plays[code] != nil {
                let r = 2.5
                context.fill(Path(ellipseIn: CGRect(x: at[0] * scale - r, y: at[1] * scale - r, width: 2 * r, height: 2 * r)), with: .color(Theme.accent))
            }
        }
        .aspectRatio(world.w / world.h, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func row(_ c: StatsCountries.Country, share: Double, bar: Double) -> some View {
        Button { Haptics.tap(); picked = picked == c.country ? nil : c.country } label: {
            VStack(spacing: 5) {
                HStack {
                    Text(WorldShapes.name(c.country ?? "")).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text)
                    Spacer()
                    Text(share < 0.01 ? "<1%" : "\(Int((share * 100).rounded()))%").font(.system(size: 13)).monospacedDigit().foregroundStyle(Theme.text2)
                    Image(systemName: picked == c.country ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text3)
                }
                GeometryReader { geo in
                    Capsule().fill(Theme.surface3).overlay(alignment: .leading) { Capsule().fill(Theme.accent).frame(width: max(4, geo.size.width * bar)) }
                }
                .frame(height: 5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func artists(_ c: StatsCountries.Country) -> some View {
        VStack(spacing: 10) {
            ForEach(c.top, id: \.artist.id) { a in
                Button { Haptics.tap(); model.open(.artist(a.artist.id)) } label: {
                    HStack(spacing: 12) {
                        ArtworkView(path: a.artist.artworkUrl, size: 36, shape: .circle)
                        Text(a.artist.name).font(.system(size: 15)).foregroundStyle(Theme.text).lineLimit(1)
                        Spacer()
                        Text("\(a.plays.formatted()) plays").font(.system(size: 12)).foregroundStyle(Theme.text2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }
}
