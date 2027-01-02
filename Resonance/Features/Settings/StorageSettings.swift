import SwiftUI

// Settings → Storage, as the web's tab: songs, covers and Canvas on the server, each with its
// space, its limit and its age rule, then what every device downloaded.

nonisolated struct CanvasSettings: Codable, Hashable, Sendable {
    var enabled: Bool
    var capBytes: Int
    var usedBytes: Int
    var count: Int
    var maxAgeDays: Int?
}

nonisolated struct CoverSettings: Codable, Hashable, Sendable { var capBytes: Int; var maxAgeDays: Int? }

nonisolated struct ServerCache: Codable, Hashable, Sendable {
    var capBytes: Int
    var usedBytes: Int
    var pinnedBytes: Int
    var freeDiskBytes: Int
    var fileCount: Int
    var autoCacheLibrary: Bool
    var maxAgeDays: Int?
    var jobs: JobCounts
    var warnings: [String]
}

nonisolated struct DeviceDownloadsOverview: Codable, Hashable, Sendable {
    nonisolated struct Usage: Codable, Hashable, Sendable, Identifiable {
        var id: String
        var name: String
        var platform: String?
        var collections: Int
        var storedTracks: Int
        var storedBytes: Int
        var wantedTracks: Int
        var lastSeenAt: String?
    }
    nonisolated struct Server: Codable, Hashable, Sendable { var keptForDevicesTracks: Int }
    var devices: [Usage]
    var server: Server
}

nonisolated enum StorageSize {
    static let gib = 1 << 30

    /// "4.2 GB" or "310 MB", counted as the web counts them.
    static func text(_ bytes: Int) -> String {
        if bytes >= gib { return String(format: "%.1f GB", Double(bytes) / Double(gib)) }
        return "\(Int((Double(max(0, bytes)) / 1_048_576).rounded())) MB"
    }

    static func gigabytes(_ bytes: Int, atLeast least: Int = 1) -> Int {
        max(least, Int((Double(bytes) / Double(gib)).rounded()))
    }

    static func days(_ n: Int) -> String { "\(n) \(n == 1 ? "day" : "days")" }
}

/// What a limit is used by: the part kept for the library in green, the rest in grey.
struct StorageMeter: View {
    let used: Int
    let cap: Int
    var kept: Int?

    var body: some View {
        GeometryReader { geo in
            let share = { (n: Int) in geo.size.width * min(1, max(0, Double(n) / Double(max(1, cap)))) }
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.surface2)
                Capsule().fill(kept == nil ? Theme.accent : Theme.text2).frame(width: share(used))
                if let kept { Capsule().fill(Theme.accent).frame(width: share(kept)) }
            }
        }
        .frame(height: 8)
        .accessibilityElement()
        .accessibilityLabel("Space used")
        .accessibilityValue("\(StorageSize.text(used)) of \(StorageSize.text(cap))")
    }
}

/// A number with a slider, saved when the finger lets go.
struct SettingSlider: View {
    let title: String
    var detail: String?
    let range: ClosedRange<Double>
    var step = 1.0
    let text: (Int) -> String
    let saved: Int
    let save: (Int) -> Void
    @State private var value: Double?

    var body: some View {
        let shown = value ?? min(range.upperBound, max(range.lowerBound, Double(saved)))
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if let detail { SettingLabel(title, detail) } else { Text(title) }
                Spacer()
                // What is saved can lie outside the slider (set on the server): said as it is.
                Text(text(value.map { Int($0.rounded()) } ?? saved))
                    .font(.system(size: 15).monospacedDigit()).foregroundStyle(Theme.text2)
            }
            Slider(value: Binding(get: { shown }, set: { value = $0 }), in: range, step: step) { editing in
                guard !editing, let value else { return }
                let next = Int(value.rounded())
                if next != saved { save(next) }
            }
            .tint(Theme.accent)
            .accessibilityLabel(title)
            .accessibilityValue(text(Int(shown.rounded())))
        }
        .onChange(of: saved) { value = nil }
    }
}

/// "Remove … for a while" with the days under it, for songs, covers and loops.
private struct AgeRule: View {
    let title: String
    let detail: String
    /// Days when it is switched on.
    let start: Int
    let days: Int?
    let save: (Int?) -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { days != nil }, set: { save($0 ? start : nil) })) { SettingLabel(title, detail) }
            .tint(Theme.accent)
        if let days {
            SettingSlider(title: "After", range: 1...365, text: StorageSize.days, saved: days) { save($0) }
        }
    }
}

struct StorageSettingsPage: View {
    @Environment(AppModel.self) private var model
    @State private var cache: ServerCache?
    @State private var covers: CoverSettings?
    @State private var use: SystemStorage?
    @State private var canvas: CanvasSettings?
    @State private var downloads: DeviceDownloadsOverview?
    @State private var failed: Set<String> = []

    var body: some View {
        Form {
            songs
            coversSection
            canvasSection
            devicesSection
        }
        .navigationTitle("Storage")
        .task { await load() }
        // The first measurement after the server starts takes a while.
        .task(id: use?.measuring) {
            while !Task.isCancelled, let u = use, u.artwork == nil, u.measuring, u.measurementError == nil {
                try? await Task.sleep(for: .seconds(3))
                await loadUse()
            }
        }
        .refreshable { await load() }
        .accessibilityIdentifier("storageSettings")
    }

    // MARK: Songs

    private var songs: some View {
        Section {
            if let c = cache {
                VStack(alignment: .leading, spacing: 8) {
                    StorageMeter(used: c.usedBytes, cap: c.capBytes, kept: c.pinnedBytes)
                    Text("\(StorageSize.text(c.usedBytes)) of \(StorageSize.text(c.capBytes)) used · \(Format.songs(c.fileCount))")
                    note("Kept for your library: \(StorageSize.text(c.pinnedBytes)) · Played recently: \(StorageSize.text(c.usedBytes - c.pinnedBytes))")
                    note("\(StorageSize.text(c.freeDiskBytes)) free on disk")
                    if c.jobs.queued + c.jobs.running > 0 {
                        note("Downloading \(Format.songs(c.jobs.queued + c.jobs.running)) in the background…")
                    }
                    if c.jobs.failed > 0 {
                        warning("\(c.jobs.failed.formatted()) background downloads failed. They’ll be tried again when played.")
                    }
                    ForEach(c.warnings, id: \.self) { warning(Self.warningText($0)) }
                }
                .padding(.vertical, 4)
                SettingSlider(title: "Space limit", detail: "When it’s full, the songs played longest ago are removed first.",
                              range: 5...200, step: 5, text: { "\($0) GB" }, saved: StorageSize.gigabytes(c.capBytes)) {
                    saveCache(["cap_bytes": .number(Double($0 * StorageSize.gib))])
                }
                AgeRule(title: "Remove songs not played for a while", detail: "Off by default: songs then only go when space runs out.",
                        start: 30, days: c.maxAgeDays) {
                    saveCache(["max_age_days": $0.map { .number(Double($0)) } ?? .null])
                }
                Toggle(isOn: Binding(get: { c.autoCacheLibrary }, set: { saveCache(["auto_cache_library": .bool($0)]) })) {
                    SettingLabel("Download my library in the background", "Liked and playlisted songs are fetched ahead of time, one at a time.")
                }
                .tint(Theme.accent)
            } else { waiting("cache") }
        } header: { Text("Songs on your server") } footer: {
            Text("Songs are downloaded from YouTube once and kept on your server, so they start instantly afterwards. Liked, playlisted and “kept” songs are never removed.")
        }
    }

    private static func warningText(_ code: String) -> String {
        switch code {
        case "low_disk": "The server is low on disk space. Background downloads are paused."
        case "over_cap_pinned": "Your liked and playlisted songs alone are over the limit. Raise it, or nothing else can be kept."
        default: code
        }
    }

    private func saveCache(_ body: [String: JSONValue]) {
        model.attempt("save that") {
            cache = try await model.api?.send("PUT", "/api/settings/cache", body: body, as: ServerCache.self)
        }
    }

    // MARK: Covers

    private var coversSection: some View {
        Section {
            if let c = covers {
                if let art = use?.artwork {
                    VStack(alignment: .leading, spacing: 8) {
                        StorageMeter(used: art.bytes, cap: c.capBytes, kept: art.libraryBytes)
                        Text("\(StorageSize.text(art.bytes)) of \(StorageSize.text(c.capBytes)) used")
                        note("Kept for your library: \(StorageSize.text(art.libraryBytes)) · Viewed recently: \(StorageSize.text(art.otherBytes))")
                    }
                    .padding(.vertical, 4)
                } else if use?.measurementError != nil {
                    note("The server couldn’t measure its covers folder. It tries again on its next scan.")
                } else {
                    note("Measuring covers…")
                }
                SettingSlider(title: "Space limit", detail: "When it’s full, the covers viewed longest ago are removed first.",
                              range: 5...200, step: 5, text: { "\($0) GB" }, saved: StorageSize.gigabytes(c.capBytes)) {
                    saveCovers(CoverSettings(capBytes: $0 * StorageSize.gib, maxAgeDays: c.maxAgeDays))
                }
                AgeRule(title: "Remove covers not viewed for a while", detail: "Off by default: covers then only go when space runs out.",
                        start: 90, days: c.maxAgeDays) {
                    saveCovers(CoverSettings(capBytes: c.capBytes, maxAgeDays: $0))
                }
                Button("Clean up now") {
                    model.attempt("start the clean-up") {
                        try await model.api?.call("POST", "/api/settings/covers/clean-now")
                        model.say("Cleaning up covers. The figures update after the next scan.")
                    }
                }
            } else { waiting("covers") }
        } header: { Text("Covers on your server") } footer: {
            Text("Covers your library uses are never removed; others come back the next time a page shows them. Covers nothing uses any more are cleared automatically.")
        }
    }

    private func saveCovers(_ next: CoverSettings) {
        model.attempt("save that") {
            covers = try await model.api?.send("PUT", "/api/settings/covers", body: next, as: CoverSettings.self)
        }
    }

    // MARK: Canvas

    private var canvasSection: some View {
        Section {
            if let c = canvas {
                Toggle(isOn: Binding(get: { c.enabled }, set: { on in saveCanvas(c) { $0.enabled = on } })) {
                    SettingLabel("Show Canvas", "Off: nothing is downloaded or made, and no loops are shown.")
                }
                .tint(Theme.accent)
                VStack(alignment: .leading, spacing: 8) {
                    StorageMeter(used: c.usedBytes, cap: c.capBytes)
                    Text("\(StorageSize.text(c.usedBytes)) of \(StorageSize.text(c.capBytes)) used · \(c.count.formatted()) \(c.count == 1 ? "loop" : "loops")")
                }
                .padding(.vertical, 4)
                SettingSlider(title: "Space limit", detail: "When it’s full, the loops seen longest ago are removed first.",
                              range: 1...20, text: { "\($0) GB" }, saved: StorageSize.gigabytes(c.capBytes)) { gb in
                    saveCanvas(c) { $0.capBytes = gb * StorageSize.gib }
                }
                AgeRule(title: "Remove loops not seen for a while", detail: "Off by default: loops then only go when space runs out.",
                        start: 30, days: c.maxAgeDays) { days in
                    saveCanvas(c) { $0.maxAgeDays = days }
                }
            } else { waiting("canvas") }
        } header: { Text("Canvas") } footer: {
            Text("Short looping videos behind Now playing, made on your server from a song’s music video. Loops you chose yourself are never removed; others are made again the next time the song plays.")
        }
    }

    private func saveCanvas(_ now: CanvasSettings, _ edit: (inout CanvasSettings) -> Void) {
        // The server takes all three together; a missing age would mean "off".
        struct Body: Encodable { let enabled: Bool; let capBytes: Int; let maxAgeDays: Int? }
        var next = now
        edit(&next)
        canvas = next
        let body = Body(enabled: next.enabled, capBytes: next.capBytes, maxAgeDays: next.maxAgeDays)
        model.change("save that", undo: { canvas = now }) {
            canvas = try await model.api?.send("PUT", "/api/settings/canvas", body: body, as: CanvasSettings.self)
        }
    }

    // MARK: Downloads on every device

    private static let platforms = ["iphone": "iPhone", "ipad": "iPad", "android": "Android", "desktop": "Computer",
                                    "windows-app": "Windows app", "ios-app": "iOS app"]

    private var devicesSection: some View {
        Section {
            if let d = downloads {
                ForEach(d.devices) { device in
                    let mine = device.id == model.downloads.deviceId
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mine ? "\(device.name) (this iPhone)" : device.name)
                            note(details(device, mine: mine))
                        }
                        Spacer(minLength: 0)
                        // This phone's own downloads are managed under This iPhone → Downloads.
                        if !mine, device.collections > 0 || device.storedTracks > 0 {
                            Button("Remove all") { Task { await clear(device) } }.buttonStyle(.glass).controlSize(.small)
                        }
                    }
                }
                note("Your server keeps \(Format.songs(d.server.keptForDevicesTracks)) for your devices.")
            } else { waiting("downloads") }
        } header: { Text("Downloads on your devices") } footer: {
            Text("Playlists, albums and songs you download play on that device without a connection. Your server always keeps a copy of anything a device downloaded.")
        }
    }

    private func details(_ d: DeviceDownloadsOverview.Usage, mine: Bool) -> String {
        [d.platform.map { Self.platforms[$0] ?? $0 },
         d.storedTracks > 0 ? "\(Format.songs(d.storedTracks)) · \(StorageSize.text(d.storedBytes))" : "Nothing downloaded",
         d.wantedTracks > d.storedTracks ? "\((d.wantedTracks - d.storedTracks).formatted()) still to download" : nil,
         mine ? nil : d.lastSeenAt.map { "seen \(Format.relative($0))" }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func clear(_ d: DeviceDownloadsOverview.Usage) async {
        guard await model.dialogs.confirm(title: "Remove all downloads from \(d.name)?",
                                          message: "\(d.name) deletes its downloads the next time it opens. Your library and your server keep it all.",
                                          confirmLabel: "Remove all", danger: true) else { return }
        model.attempt("remove the downloads") {
            try await model.api?.call("DELETE", "/api/downloads/\(d.id)")
            model.say("Removing downloads from \(d.name)")
            await load()
        }
    }

    // MARK: Loading

    /// Each part shows as soon as its own answer arrives.
    private func load() async {
        async let a: Void = part("cache") { cache = try await $0.send("GET", "/api/cache") }
        async let b: Void = part("covers") { covers = try await $0.send("GET", "/api/settings/covers") }
        async let c: Void = part("canvas") { canvas = try await $0.send("GET", "/api/settings/canvas") }
        async let d: Void = part("downloads") { downloads = try await $0.send("GET", "/api/downloads/devices") }
        async let e: Void = loadUse()
        _ = await (a, b, c, d, e)
    }

    private func loadUse() async { await part("use") { use = try await $0.send("GET", "/api/system/storage") } }

    private func part(_ name: String, _ run: (API) async throws -> Void) async {
        guard let api = model.api else { return }
        do {
            try await run(api)
            failed.remove(name)
        } catch is CancellationError {} catch { failed.insert(name) }
    }

    @ViewBuilder private func waiting(_ name: String) -> some View {
        if failed.contains(name) {
            HStack {
                Text("This couldn’t be loaded.").foregroundStyle(Theme.text2)
                Spacer()
                Button("Try again") { Task { await load() } }
            }
        } else { ProgressView() }
    }

    private func note(_ text: String) -> some View { Text(text).font(.system(size: 13)).foregroundStyle(Theme.text2) }
    private func warning(_ text: String) -> some View { Text(text).font(.system(size: 13)).foregroundStyle(.orange) }
}
