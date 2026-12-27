import SwiftUI

// Settings → System → Sources, as the web's System tab: where music and details come from, what
// each service is used for, and how YouTube is asked.

nonisolated struct ProviderInfo: Codable, Hashable, Sendable, Identifiable {
    nonisolated struct Use: Codable, Hashable, Sendable {
        var what: String
        var label: String
        var position: Int
        var chain: [String]
    }
    var id: String
    var name: String
    var enabled: Bool
    var status: String
    var priority: Int
    var uses: [Use]?
    var lastError: String?
    var lastErrorAt: String?
    var lastOkAt: String?
}

nonisolated struct Providers: Codable, Hashable, Sendable { var providers: [ProviderInfo] }

nonisolated struct YoutubeSettings: Codable, Hashable, Sendable {
    var backgroundIntervalMs: Int
    var cookiesSet: Bool
    var cookiesUpdatedAt: String?
    var cooldownUntil: String?
    var lastBotCheckAt: String?
    var useCookies: String
}

struct SourcesSettingsPage: View {
    @Environment(AppModel.self) private var model
    @State private var providers: [ProviderInfo]?
    @State private var error: Error?

    /// The server refuses to turn these off: nothing plays without them.
    private static let required: Set<String> = ["local", "youtube_music"]
    private static let about = [
        "local": "Music files you upload yourself.",
        "youtube_music": "Search, albums, artists, channel uploads and the audio itself.",
        "youtube": "A channel’s description and pictures, and uploads YouTube Music doesn’t list when a song has no source.",
        "wikipedia": "Descriptions of artists, albums and songs, found through MusicBrainz and Wikidata, never by name.",
        "musicbrainz": "Exact song and album details (ISRC, release info), tags and genres.",
        "cover_art_archive": "Album covers from MusicBrainz’s cover archive.",
        "spotify": "Your listening history, sync, and details for songs imported from Spotify.",
        "deezer": "Album covers, song lists, release dates and artist pictures. No account needed.",
        "itunes": "Album covers, song lists and release dates from Apple’s store. No account needed.",
        "fanart": "Artist photos, once you add a key under Settings → Details.",
        "theaudiodb": "Artist photos and descriptions of artists, albums and songs. No sign-up needed.",
        "lastfm": "Song tags, once you add a key under Settings → Details.",
        "lrclib": "Synced and plain lyrics.",
        "listenbrainz": "Suggestions for music you might like.",
    ]

    var body: some View {
        Form {
            if let providers {
                Section {
                    ForEach(providers) { row($0) }
                } header: { Text("Outside services") } footer: { Text("Off means never asked.") }
                YoutubeSection()
            } else if let error {
                ErrorView(error: error) { await load() }
            } else { ProgressView() }
        }
        .navigationTitle("Sources")
        .task { await load() }
        .refreshable { await load() }
        .accessibilityIdentifier("sourcesSettings")
    }

    @ViewBuilder private func row(_ p: ProviderInfo) -> some View {
        let text = VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle().fill(color(p)).frame(width: 8, height: 8)
                Text(p.name)
                Text(status(p)).font(.system(size: 13)).foregroundStyle(Theme.text2)
            }
            if let about = Self.about[p.id] { note(about) }
            if let uses = p.uses, !uses.isEmpty {
                note("Used for: " + uses.map { u in u.chain.count > 1 ? "\(u.label) (\(u.position) of \(u.chain.count))" : "\(u.label) (only source)" }.joined(separator: ", "))
            }
            if let error = p.lastError, p.status != "ok" {
                Text("Last error \(Format.relative(p.lastErrorAt)): \(error)").font(.system(size: 13)).foregroundStyle(.orange).lineLimit(3)
            }
        }
        if Self.required.contains(p.id) {
            VStack(alignment: .leading, spacing: 3) { text; note("Required") }
        } else {
            Toggle(isOn: Binding(get: { p.enabled }, set: { set(p, $0) })) { text }.tint(Theme.accent)
        }
    }

    private func note(_ s: String) -> some View { Text(s).font(.system(size: 13)).foregroundStyle(Theme.text2) }

    private func color(_ p: ProviderInfo) -> Color {
        switch p.status {
        case "ok": Theme.accent
        case "degraded": .orange
        case "down": .red
        default: Theme.text3
        }
    }

    private func status(_ p: ProviderInfo) -> String {
        switch p.status {
        case "ok": "Working"
        case "degraded": "Recent errors"
        case "down": "Not working"
        default: "Turned off"
        }
    }

    private func set(_ p: ProviderInfo, _ on: Bool) {
        let before = providers
        providers = providers?.map { var next = $0; if next.id == p.id { next.enabled = on }; return next }
        model.change("change that", undo: { providers = before }) {
            // MusicBrainz has a switch of its own for the background work.
            if p.id == "musicbrainz" { try await model.api?.call("PUT", "/api/settings/enrichment", body: ["musicbrainz": on]) }
            try await model.api?.call("PATCH", "/api/providers/\(p.id)", body: ["enabled": on])
            await load()
        }
    }

    private func load() async {
        guard let api = model.api else { return }
        if api.demo != nil { providers = Self.demo; return }
        do { providers = try await api.send("GET", "/api/providers", as: Providers.self).providers; error = nil }
        catch is CancellationError {} catch { if providers == nil { self.error = error } }
    }

    static var demo: [ProviderInfo] {
        [ProviderInfo(id: "youtube_music", name: "YouTube Music", enabled: true, status: "ok", priority: 1),
         ProviderInfo(id: "musicbrainz", name: "MusicBrainz", enabled: true, status: "degraded", priority: 3),
         ProviderInfo(id: "lastfm", name: "Last.fm", enabled: false, status: "disabled", priority: 9)]
    }
}

/// How fast background matching goes, and the cookies for when YouTube asks to sign in.
private struct YoutubeSection: View {
    @Environment(AppModel.self) private var model
    @State private var settings: YoutubeSettings?
    @State private var failed = false
    @State private var cookies = ""
    @State private var showHow = false

    private static let pace = [(4000, "Faster (a search every 4 s)"), (8000, "Normal (every 8 s)"),
                               (20000, "Gentle (every 20 s)"), (60000, "Very gentle (every minute)")]

    var body: some View {
        Section {
            if let s = settings {
                if let until = s.cooldownUntil.flatMap({ EditLog.date($0) }), until > Date() {
                    Text("YouTube asked your server to sign in \(Format.relative(s.lastBotCheckAt)). Background matching pauses until \(until.formatted(date: .omitted, time: .shortened)); songs you play still download.")
                        .font(.system(size: 13)).foregroundStyle(.orange)
                } else if let last = s.lastBotCheckAt {
                    Text("Last sign-in request from YouTube: \(Format.relative(last)).").font(.system(size: 13)).foregroundStyle(Theme.text2)
                }
                Picker("Background matching speed", selection: Binding(get: { s.backgroundIntervalMs }, set: { save(["background_interval_ms": .number(Double($0))], "Matching speed saved") })) {
                    ForEach(Self.pace, id: \.0) { Text($0.1).tag($0.0) }
                    if !Self.pace.contains(where: { $0.0 == s.backgroundIntervalMs }) {
                        Text("Every \(s.backgroundIntervalMs / 1000) s").tag(s.backgroundIntervalMs)
                    }
                }
                HStack {
                    SettingLabel("Sign-in cookies", s.cookiesSet
                        ? "Saved \(Format.relative(s.cookiesUpdatedAt)). Stored encrypted on your server."
                        : "Optional. Only needed if YouTube keeps asking your server to sign in.")
                    Spacer()
                    if s.cookiesSet {
                        Button("Remove") { save(["cookies": .null], "YouTube cookies removed") }.buttonStyle(.glass).controlSize(.small)
                    }
                }
                Picker("Use cookies", selection: Binding(get: { s.useCookies }, set: { save(["use_cookies": .string($0)], "Saved") })) {
                    Text("Only when YouTube asks to sign in").tag("after_bot_check")
                    Text("For every download").tag("always")
                    Text("Never").tag("never")
                }
                .disabled(!s.cookiesSet)
                TextField("Paste a cookies.txt export from a signed-in YouTube browser tab", text: $cookies, axis: .vertical)
                    .lineLimit(2...4).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityLabel("YouTube cookies")
                Button("Save cookies") { save(["cookies": .string(cookies.trimmingCharacters(in: .whitespacesAndNewlines))], "YouTube cookies saved") }
                    .disabled(cookies.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                DisclosureGroup("How do I get these?", isExpanded: $showHow) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("1. Use a spare Google account, not your main one: YouTube may sign it out.")
                        Text("2. Sign in to youtube.com with it in a private window on a computer.")
                        Text("3. Export cookies for youtube.com in the “Netscape cookies.txt” format with a cookie exporter extension, then close the private window without signing out.")
                        Text("4. Paste the file’s contents above and save.")
                    }
                    .font(.system(size: 13)).foregroundStyle(Theme.text2)
                }
            } else if failed {
                HStack {
                    Text("YouTube settings couldn’t be loaded.").foregroundStyle(Theme.text2)
                    Spacer()
                    Button("Try again") { Task { await load() } }
                }
            } else { ProgressView() }
        } header: { Text("YouTube") } footer: {
            Text("Songs you play always go first. Matching searches YouTube in the background, spaced out so YouTube doesn’t start asking your server to sign in. Slower is gentler; your own plays are never slowed.")
        }
        .task { await load() }
    }

    private func load() async {
        do { settings = try await model.api?.send("GET", "/api/settings/youtube", as: YoutubeSettings.self); failed = false }
        catch is CancellationError {} catch { failed = settings == nil }
    }

    private func save(_ body: [String: JSONValue], _ done: String) {
        Task {
            do {
                settings = try await model.api?.send("PUT", "/api/settings/youtube", body: body, as: YoutubeSettings.self)
                if body["cookies"] != nil { cookies = "" }
                model.say(done)
            } catch {
                model.say((error as? APIError)?.code == "invalid_cookies"
                    ? "Those don’t look like YouTube cookies (a cookies.txt with .youtube.com lines)."
                    : "Couldn’t save that. Please try again.")
            }
        }
    }
}
