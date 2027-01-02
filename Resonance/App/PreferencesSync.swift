import Foundation
import OSLog

nonisolated let prefsLog = Logger(subsystem: "com.riqvip.resonance", category: "preferences")

// Synced preferences ("every device" settings, batch 25, docs/api.md §11):
// Loads GET /api/preferences after sign-in and on reconnect, applies /ws `preferences`
// messages live, writes local changes through PATCH /api/preferences (keeping failed saves
// queued under any newer local change), and on first start uploads existing local values for
// keys the server has not saved yet. Unknown keys and unsupported values are ignored safely.

nonisolated struct SyncedAccent: Codable, Equatable, Sendable {
    var mode: String
    var color: String
}

nonisolated struct SyncedListSort: Codable, Equatable, Sendable {
    var key: String
    var dir: String
}

nonisolated struct SyncedListView: Codable, Equatable, Sendable {
    var sort: SyncedListSort?
    var view: String
}

/// The Discord status (ADR 0147): the same choices on every device.
nonisolated struct SyncedDiscord: Equatable, Sendable {
    var status = "off"
    var line = "app"
    var appId = ""
    var logo = true
    var thirdLine = "off"
    var noFact = "nothing"
    var onlyHere = false
}

nonisolated struct SyncedPreferencesValues: Equatable, Sendable {
    var discordStatus: String?
    var discordLine: String?
    var discordAppId: String?
    var discordLogo: Bool?
    var discordThirdLine: String?
    var discordNoFact: String?
    var discordOnlyHere: Bool?
    var accent: SyncedAccent?
    var autoplay: Bool?
    var displayServerMarks: Bool?
    var displayAboutLastPlayed: Bool?
    var displayWatchVideo: Bool?
    var timeRemaining: Bool?
    var crossfadeMs: Int?
    var normalize: Bool?
    var librarySort: String?
    var listViews: [String: SyncedListView]?
    /// Present in `/ws` `preferences` broadcasts after `PUT /api/settings/save`.
    var saveTarget: SaveTarget?
    var reminderTimes: [ReminderTime]?
    /// The switches that are off in Settings → Notifications.
    var notificationsOff: [String]?
}

nonisolated struct SyncedPreferencesResponse: Equatable, Sendable {
    var values: SyncedPreferencesValues
    var saved: Set<String>
}

/// Pure, nonisolated wire mapping between `/api/preferences` JSON and iPhone values.
nonisolated enum PreferencesMapper {
    static let validAccentModes: Set<String> = ["preset", "custom", "song"]
    static let validLibrarySorts: Set<String> = ["recents", "added", "alpha", "creator", "custom"]
    static let validListSortKeys: Set<String> = [
        "title", "artist", "album", "added", "released", "plays", "time", "first", "views", "duration"
    ]
    static let validSortDirs: Set<String> = ["asc", "desc"]
    static let validListViews: Set<String> = ["list", "compact"]
    static let validSaveTargets: Set<String> = ["liked", "ask", "playlist"]
    static let defaultAccentColor = "#3ddc97"

    static func isValidHex(_ hex: String) -> Bool {
        let bytes = Array(hex.utf8)
        guard bytes.count == 7, bytes[0] == UInt8(ascii: "#") else { return false }
        return bytes.dropFirst().allSatisfy { b in
            (b >= UInt8(ascii: "0") && b <= UInt8(ascii: "9"))
                || (b >= UInt8(ascii: "a") && b <= UInt8(ascii: "f"))
                || (b >= UInt8(ascii: "A") && b <= UInt8(ascii: "F"))
        }
    }

    static func normalizedHex(_ hex: String) -> String? {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        return isValidHex(trimmed) ? trimmed.lowercased() : nil
    }

    static func decodeResponse(_ data: Data) throws -> SyncedPreferencesResponse {
        let root = try JSONDecoder().decode(JSONValue.self, from: data)
        let values = decodeValues(root["values"])
        let saved = Set(root["saved"]?.arrayValue?.compactMap(\.stringValue) ?? [])
        return SyncedPreferencesResponse(values: values, saved: saved)
    }

    /// Leniently decodes any subset of keys from GET `/api/preferences` or `/ws` `preferences`.
    /// Unsupported keys (such as desktop `track_columns`, `open_folders`, `collection_shuffle`)
    /// and invalid/unrecognised enum values are skipped so newer servers never break the app.
    static func decodeValues(_ json: JSONValue?) -> SyncedPreferencesValues {
        var out = SyncedPreferencesValues()
        guard case .object(let obj)? = json else { return out }

        if case .object(let a)? = obj["accent"],
           let mode = a["mode"]?.stringValue, validAccentModes.contains(mode),
           let rawColor = a["color"]?.stringValue, let color = normalizedHex(rawColor) {
            out.accent = SyncedAccent(mode: mode, color: color)
        }
        if let v = obj["autoplay"]?.boolValue { out.autoplay = v }
        if let v = obj["display_server_marks"]?.boolValue { out.displayServerMarks = v }
        if let v = obj["display_about_last_played"]?.boolValue { out.displayAboutLastPlayed = v }
        if let v = obj["display_watch_video"]?.boolValue { out.displayWatchVideo = v }
        if let v = obj["time_remaining"]?.boolValue { out.timeRemaining = v }
        if let v = obj["crossfade_ms"]?.intValue, (0...12_000).contains(v) { out.crossfadeMs = v }
        if let v = obj["normalize"]?.boolValue { out.normalize = v }
        if let v = obj["library_sort"]?.stringValue, validLibrarySorts.contains(v) { out.librarySort = v }

        out.discordStatus = obj["discord_status"]?.stringValue
        out.discordLine = obj["discord_line"]?.stringValue
        out.discordAppId = obj["discord_app_id"]?.stringValue
        out.discordLogo = obj["discord_logo"]?.boolValue
        out.discordThirdLine = obj["discord_third_line"]?.stringValue
        out.discordNoFact = obj["discord_no_fact"]?.stringValue
        out.discordOnlyHere = obj["discord_only_here"]?.boolValue
        out.notificationsOff = obj["notifications_off"]?.arrayValue?.compactMap(\.stringValue)
        out.reminderTimes = obj["reminder_times"]?.arrayValue?.compactMap(ReminderTime.init)

        if case .object(let views)? = obj["list_views"] {
            var parsed: [String: SyncedListView] = [:]
            for (listKey, entry) in views {
                guard case .object(let e) = entry,
                      let view = e["view"]?.stringValue, validListViews.contains(view) else { continue }
                var sort: SyncedListSort?
                if case .object(let s)? = e["sort"],
                   let k = s["key"]?.stringValue, validListSortKeys.contains(k),
                   let d = s["dir"]?.stringValue, validSortDirs.contains(d) {
                    sort = SyncedListSort(key: k, dir: d)
                }
                parsed[listKey] = SyncedListView(sort: sort, view: view)
            }
            out.listViews = parsed
        }

        if case .object(let st)? = obj["save_target"],
           let target = st["target"]?.stringValue, validSaveTargets.contains(target) {
            out.saveTarget = SaveTarget(target: target, playlistId: st["playlist_id"]?.stringValue)
        }

        return out
    }

    static func accentJSON(mode: String, color: String) -> JSONValue? {
        guard validAccentModes.contains(mode), let hex = normalizedHex(color) else { return nil }
        return .object(["mode": .string(mode), "color": .string(hex)])
    }

    static func listViewsJSON(_ views: [String: SyncedListView]) -> JSONValue {
        var obj: [String: JSONValue] = [:]
        for (k, v) in views {
            guard validListViews.contains(v.view) else { continue }
            let sortValue: JSONValue
            if let s = v.sort, validListSortKeys.contains(s.key), validSortDirs.contains(s.dir) {
                sortValue = .object(["key": .string(s.key), "dir": .string(s.dir)])
            } else {
                sortValue = .null
            }
            obj[k] = .object(["sort": sortValue, "view": .string(v.view)])
        }
        return .object(obj)
    }

    /// Updates one list's compact view while keeping every other list's sort and view intact.
    static func mergedListViews(
        existing: [String: SyncedListView],
        list: String,
        compact: Bool,
        fallbackSort: ListSort?
    ) -> [String: SyncedListView] {
        var next = existing
        let existingSort = existing[list]?.sort ?? fallbackSort.flatMap { s -> SyncedListSort? in
            guard validListSortKeys.contains(s.key), validSortDirs.contains(s.dir) else { return nil }
            return SyncedListSort(key: s.key, dir: s.dir)
        }
        next[list] = SyncedListView(sort: existingSort, view: compact ? "compact" : "list")
        return next
    }

    static func encodePatch(_ patch: [String: JSONValue]) throws -> Data {
        try JSONEncoder().encode(patch)
    }
}

@Observable
final class PreferencesSync {
    @ObservationIgnored var api: API?
    @ObservationIgnored weak var player: Player?
    @ObservationIgnored weak var library: LibraryStore?
    @ObservationIgnored weak var listViews: ListViews?
    @ObservationIgnored weak var reminders: Reminders?
    @ObservationIgnored weak var notices: Notices?
    @ObservationIgnored var say: (String) -> Void = { _ in }

    /// Latest per-list views from the server (or local edits); pages read compact mode from here.
    private(set) var listViewPrefs: [String: SyncedListView] = [:]
    /// Settings → General → Discord status.
    private(set) var discord = SyncedDiscord()

    /// What the server doesn't have yet, also kept on disk: iOS can end the app before it does.
    @ObservationIgnored private var pending: [String: JSONValue] = PreferencesSync.saved() { didSet { keep() } }
    @ObservationIgnored private var inFlight: [String: JSONValue] = [:] { didSet { keep() } }
    nonisolated static let pendingKey = "preferences.pending"

    private static func saved() -> [String: JSONValue] {
        UserDefaults.standard.data(forKey: pendingKey).flatMap { try? JSONDecoder().decode([String: JSONValue].self, from: $0) } ?? [:]
    }

    private func keep() {
        let unsaved = inFlight.merging(pending) { _, newer in newer }
        if unsaved.isEmpty { UserDefaults.standard.removeObject(forKey: Self.pendingKey) }
        else if let data = try? JSONEncoder().encode(unsaved) { UserDefaults.standard.set(data, forKey: Self.pendingKey) }
    }
    @ObservationIgnored private var applying = false
    @ObservationIgnored private var active = false
    @ObservationIgnored private var supported = true
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    var hasPending: Bool { !pending.isEmpty }

    private func isPending(_ key: String) -> Bool {
        pending[key] != nil || inFlight[key] != nil
    }

    // MARK: Lifecycle

    func load() async {
        guard let api, api.demo == nil, supported else { return }
        active = true
        if let existing = loadTask {
            await existing.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            await self.loadOnce()
        }
        loadTask = task
        await task.value
        loadTask = nil
    }

    private func loadOnce() async {
        if !pending.isEmpty {
            await flush()
        }
        guard let api, api.demo == nil, supported else { return }
        let data: Data
        do {
            (data, _) = try await api.raw("GET", "/api/preferences")
        } catch let err as APIError where err.status == 404 {
            // Older server without /api/preferences: stay local quietly.
            supported = false
            pending.removeAll()
            return
        } catch {
            if (error as? APIError)?.code != "offline" {
                prefsLog.error("could not load preferences: \(error.localizedDescription, privacy: .public)")
            }
            return
        }
        let response: SyncedPreferencesResponse
        do {
            response = try PreferencesMapper.decodeResponse(data)
        } catch {
            prefsLog.error("could not decode preferences: \(error.localizedDescription, privacy: .public)")
            return
        }

        // Phase 1: collect local values for unsaved keys before applying any saved keys.
        let upload = localMigrationUpload(saved: response.saved)

        // Phase 2: apply saved server values without overwriting any still-pending local key.
        applying = true
        apply(response.values, onlySaved: response.saved)
        applying = false

        if !upload.isEmpty {
            for (k, v) in upload where pending[k] == nil {
                pending[k] = v
            }
            await flush()
        }
    }

    func applyWs(_ valuesJSON: JSONValue?) {
        let decoded = PreferencesMapper.decodeValues(valuesJSON)
        applying = true
        apply(decoded, onlySaved: nil)
        applying = false
    }

    func resetOnSignOut() {
        debounceTask?.cancel(); debounceTask = nil
        flushTask?.cancel(); flushTask = nil
        loadTask?.cancel(); loadTask = nil
        pending.removeAll()
        inFlight.removeAll()
        listViewPrefs = [:]
        discord = SyncedDiscord()
        active = false
        supported = true
    }

    // MARK: Local migration & apply

    private func localMigrationUpload(saved: Set<String>) -> [String: JSONValue] {
        let d = UserDefaults.standard
        var out: [String: JSONValue] = [:]

        if !saved.contains("accent"), !isPending("accent"),
           (d.object(forKey: "accentMode") != nil || d.object(forKey: "accentColor") != nil) {
            let mode = d.string(forKey: "accentMode") ?? "preset"
            let color = d.string(forKey: "accentColor") ?? PreferencesMapper.defaultAccentColor
            if let v = PreferencesMapper.accentJSON(mode: mode, color: color) { out["accent"] = v }
        }
        if !saved.contains("autoplay"), !isPending("autoplay"), let v = d.object(forKey: "autoplay") as? Bool {
            out["autoplay"] = .bool(v)
        }
        if !saved.contains("display_server_marks"), !isPending("display_server_marks"),
           let v = d.object(forKey: "serverMarks") as? Bool {
            out["display_server_marks"] = .bool(v)
        }
        if !saved.contains("display_about_last_played"), !isPending("display_about_last_played"),
           let v = d.object(forKey: "aboutLastPlayed") as? Bool {
            out["display_about_last_played"] = .bool(v)
        }
        if !saved.contains("crossfade_ms"), !isPending("crossfade_ms"), d.object(forKey: "crossfadeMs") != nil {
            let ms = max(0, min(12_000, d.integer(forKey: "crossfadeMs")))
            out["crossfade_ms"] = .number(Double(ms))
        }
        if !saved.contains("normalize"), !isPending("normalize"), let v = d.object(forKey: "normalize") as? Bool {
            out["normalize"] = .bool(v)
        }
        if !saved.contains("library_sort"), !isPending("library_sort"),
           let s = d.string(forKey: "librarySort"), PreferencesMapper.validLibrarySorts.contains(s) {
            out["library_sort"] = .string(s)
        }
        if !saved.contains("list_views"), !isPending("list_views"),
           let compactLiked = d.object(forKey: "compact.liked") as? Bool {
            let merged = PreferencesMapper.mergedListViews(
                existing: [:],
                list: "liked",
                compact: compactLiked,
                fallbackSort: listViews?.sort("liked")
            )
            out["list_views"] = PreferencesMapper.listViewsJSON(merged)
        }
        return out
    }

    private func apply(_ values: SyncedPreferencesValues, onlySaved: Set<String>?) {
        let shouldApply: (String) -> Bool = { key in
            if self.isPending(key) { return false }
            if let onlySaved { return onlySaved.contains(key) }
            return true
        }
        let d = UserDefaults.standard

        if let target = values.saveTarget {
            library?.applySaveTarget(target)
        }
        if let accent = values.accent, shouldApply("accent") {
            d.set(accent.mode, forKey: "accentMode")
            d.set(accent.color, forKey: "accentColor")
        }
        if let marks = values.displayServerMarks, shouldApply("display_server_marks") {
            d.set(marks, forKey: "serverMarks")
        }
        if let last = values.displayAboutLastPlayed, shouldApply("display_about_last_played") {
            d.set(last, forKey: "aboutLastPlayed")
        }
        if let watch = values.displayWatchVideo, shouldApply("display_watch_video") {
            d.set(watch, forKey: "watchVideo")
        }
        if let remaining = values.timeRemaining, shouldApply("time_remaining") {
            d.set(remaining, forKey: "timeRemaining")
        }
        if let sort = values.librarySort, shouldApply("library_sort") {
            d.set(sort, forKey: "librarySort")
        }
        let syncedAutoplay = shouldApply("autoplay") ? values.autoplay : nil
        let syncedNormalize = shouldApply("normalize") ? values.normalize : nil
        let syncedCrossfade = shouldApply("crossfade_ms") ? values.crossfadeMs : nil
        if syncedAutoplay != nil || syncedNormalize != nil || syncedCrossfade != nil {
            player?.applySyncedPreferences(autoplay: syncedAutoplay, normalize: syncedNormalize, crossfadeMs: syncedCrossfade)
        }
        // Not chosen yet on any device: the server's own answer (its defaults) counts as well.
        if let v = values.discordStatus, !isPending("discord_status") { discord.status = v }
        if let v = values.discordLine, !isPending("discord_line") { discord.line = v }
        if let v = values.discordAppId, !isPending("discord_app_id") { discord.appId = v }
        if let v = values.discordLogo, !isPending("discord_logo") { discord.logo = v }
        if let v = values.discordThirdLine, !isPending("discord_third_line") { discord.thirdLine = v }
        if let v = values.discordNoFact, !isPending("discord_no_fact") { discord.noFact = v }
        if let v = values.discordOnlyHere, !isPending("discord_only_here") { discord.onlyHere = v }
        if let v = values.notificationsOff, !isPending("notifications_off") { notices?.apply(off: Set(v)) }
        if let v = values.reminderTimes, !isPending("reminder_times") { reminders?.apply(times: v) }
        if let views = values.listViews, shouldApply("list_views") {
            listViewPrefs = views
            if let liked = views["liked"] {
                d.set(liked.view == "compact", forKey: "compact.liked")
            }
        }
    }

    // MARK: Reading & writing changes

    func isCompact(list: String, fallback: Bool) -> Bool {
        if let entry = listViewPrefs[list] { return entry.view == "compact" }
        return fallback
    }

    func setAccent(mode: String, color: String, debounce: Bool = false) {
        guard let val = PreferencesMapper.accentJSON(mode: mode, color: color) else { return }
        write(["accent": val], debounceMs: debounce ? 300 : 0)
    }

    func setAutoplay(_ on: Bool) {
        write(["autoplay": .bool(on)])
    }

    func setServerMarks(_ on: Bool) {
        write(["display_server_marks": .bool(on)])
    }

    func setAboutLastPlayed(_ last: Bool) {
        write(["display_about_last_played": .bool(last)])
    }

    func setWatchVideo(_ on: Bool) {
        write(["display_watch_video": .bool(on)])
    }

    func setDiscord(status: String? = nil, line: String? = nil, appId: String? = nil, logo: Bool? = nil, thirdLine: String? = nil,
                    noFact: String? = nil,
                    onlyHere: Bool? = nil) {
        var patch: [String: JSONValue] = [:]
        if let status { discord.status = status; patch["discord_status"] = .string(status) }
        if let line { discord.line = line; patch["discord_line"] = .string(line) }
        if let appId { discord.appId = appId; patch["discord_app_id"] = .string(appId) }
        if let logo { discord.logo = logo; patch["discord_logo"] = .bool(logo) }
        if let thirdLine { discord.thirdLine = thirdLine; patch["discord_third_line"] = .string(thirdLine) }
        if let noFact { discord.noFact = noFact; patch["discord_no_fact"] = .string(noFact) }
        if let onlyHere { discord.onlyHere = onlyHere; patch["discord_only_here"] = .bool(onlyHere) }
        write(patch)
    }

    func setNotification(_ topic: NoticeTopic, _ on: Bool) {
        guard let notices else { return }
        var off = notices.off
        if on { off.remove(topic.rawValue) } else { off.insert(topic.rawValue) }
        notices.apply(off: off)
        write(["notifications_off": .array(off.sorted().map { .string($0) })])
    }

    func setReminderTimes(_ times: [ReminderTime]) {
        reminders?.apply(times: times)
        write(["reminder_times": .array(times.map(\.json))])
    }

    func setTimeRemaining(_ on: Bool) {
        write(["time_remaining": .bool(on)])
    }

    func setCrossfadeMs(_ ms: Int) {
        let clamped = max(0, min(12_000, ms))
        write(["crossfade_ms": .number(Double(clamped))], debounceMs: 300)
    }

    func setNormalize(_ on: Bool) {
        write(["normalize": .bool(on)])
    }

    func setLibrarySort(_ sort: String) {
        guard PreferencesMapper.validLibrarySorts.contains(sort) else { return }
        write(["library_sort": .string(sort)])
    }

    func setCompact(list: String, compact: Bool, sort: ListSort?) {
        // The sorts of Liked Songs and playlists belong to `/api/views`; what goes along here is
        // that one, not the one from whenever these views were last changed.
        var existing = listViewPrefs
        for key in existing.keys where key == "liked" || key.hasPrefix("playlist:") {
            existing[key]?.sort = listViews?.sort(key).map { SyncedListSort(key: $0.key, dir: $0.dir) }
        }
        let merged = PreferencesMapper.mergedListViews(
            existing: existing,
            list: list,
            compact: compact,
            fallbackSort: sort
        )
        listViewPrefs = merged
        write(["list_views": PreferencesMapper.listViewsJSON(merged)])
    }

    private func write(_ patch: [String: JSONValue], debounceMs: Int = 0) {
        guard !applying, active, supported else { return }
        for (k, v) in patch { pending[k] = v }
        debounceTask?.cancel()
        debounceTask = nil
        if debounceMs > 0 {
            debounceTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(debounceMs))
                guard !Task.isCancelled else { return }
                self?.debounceTask = nil
                await self?.flush()
            }
        } else {
            Task { await self.flush() }
        }
    }

    func flush() async {
        debounceTask?.cancel()
        debounceTask = nil
        guard supported else { return }
        if let existing = flushTask {
            await existing.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            await self.flushLoop()
        }
        flushTask = task
        await task.value
        flushTask = nil
    }

    private func flushLoop() async {
        while !pending.isEmpty && supported {
            guard let api, api.demo == nil, Connectivity.shared.online else { return }
            let batch = pending
            pending.removeAll()
            inFlight = batch
            do {
                let body = try PreferencesMapper.encodePatch(batch)
                _ = try await api.raw("PATCH", "/api/preferences", body: body)
                inFlight.removeAll()
            } catch let err as APIError where err.status == 404 {
                inFlight.removeAll()
                supported = false
                pending.removeAll()
                return
            } catch {
                inFlight.removeAll()
                // Keep failed keys queued underneath any newer local edits made while in flight.
                for (k, v) in batch where pending[k] == nil {
                    pending[k] = v
                }
                let isOffline = (error as? APIError)?.code == "offline" || !Connectivity.shared.online
                if !isOffline {
                    prefsLog.error("could not save preferences: \(error.localizedDescription, privacy: .public)")
                    say("Couldn’t save your settings. Please try again.")
                }
                return
            }
            if debounceTask != nil { return }
        }
    }
}
