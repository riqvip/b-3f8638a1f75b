import SwiftUI

nonisolated struct ProviderInfo: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var enabled: Bool
    var status: String
    var priority: Int
    var lastError: String?
    var lastErrorAt: String?
    var lastOkAt: String?
}

nonisolated struct Providers: Codable, Hashable, Sendable { var providers: [ProviderInfo] }
nonisolated struct CanvasSettings: Codable, Hashable, Sendable { var enabled: Bool; var capBytes: Int; var usedBytes: Int; var count: Int }
nonisolated struct CoverSettings: Codable, Hashable, Sendable { var capBytes: Int; var maxAgeDays: Int? }
nonisolated struct CacheSettings: Codable, Hashable, Sendable {
    var capBytes: Int
    var usedBytes: Int
    var autoCacheLibrary: Bool
    var backgroundFetchesPerHour: Int
    var maxAgeDays: Int?
}
nonisolated struct SessionView: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var deviceName: String
    var userAgent: String
    var createdAt: String
    var lastSeenAt: String
    var current: Bool
}
nonisolated struct Sessions: Codable, Hashable, Sendable { var sessions: [SessionView] }

/// Server-wide settings: outside services, the song cache, Canvas, covers, Stats, charts,
/// sign-ins and the password.
struct ServerSettingsView: View {
    @Environment(AppModel.self) private var model

    struct Data {
        var providers: [ProviderInfo]
        var cache: CacheSettings
        var canvas: CanvasSettings
        var covers: CoverSettings
        var timeZone: String
        var country: String
        var sessions: [SessionView]
    }

    @State private var password = ("", "")
    @State private var changingPassword = false

    var body: some View {
        ManageLoader(load: { api -> Data in
            if api.demo != nil { return Self.demo }
            struct TZ: Decodable { let homeTz: String }
            struct Country: Decodable { let country: String }
            async let p: Providers = api.send("GET", "/api/providers")
            async let c: CacheSettings = api.send("GET", "/api/cache")
            async let v: CanvasSettings = api.send("GET", "/api/settings/canvas")
            async let o: CoverSettings = api.send("GET", "/api/settings/covers")
            async let t: TZ = api.send("GET", "/api/settings/analytics")
            async let k: Country = api.send("GET", "/api/settings/charts")
            async let s: Sessions = api.send("GET", "/api/sessions")
            return try await Data(providers: p.providers, cache: c, canvas: v, covers: o, timeZone: t.homeTz, country: k.country, sessions: s.sessions)
        }) { d, reload in
            List {
                Section {
                    ForEach(d.providers) { p in
                        Toggle(isOn: Binding(get: { p.enabled }, set: { on in
                            struct Body: Encodable { let enabled: Bool }
                            model.act(on ? "\(p.name) on" : "\(p.name) off", { try await $0.call("PATCH", "/api/providers/\(p.id)", body: Body(enabled: on)) }, then: reload)
                        })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name)
                                Text(status(p)).font(.caption).foregroundStyle(p.status == "down" ? .red : p.status == "degraded" ? .orange : Theme.text2).lineLimit(2)
                            }
                        }
                        .tint(Theme.accent)
                        .disabled(["local", "youtube_music"].contains(p.id))
                    }
                } header: { Text("Outside services") } footer: { Text("Off means never asked. YouTube Music and local files are always on.") }

                Section("Song cache on the server") {
                    LabeledContent("Used", value: "\(bytes(d.cache.usedBytes)) of \(bytes(d.cache.capBytes))")
                    Stepper("Limit: \(d.cache.capBytes / (1 << 30)) GB", value: Binding(get: { d.cache.capBytes / (1 << 30) }, set: { gb in
                        put("/api/settings/cache", ["cap_bytes": .number(Double(max(1, gb)) * Double(1 << 30))], reload)
                    }), in: 1...2000, step: 5)
                    Toggle("Keep my library cached", isOn: Binding(get: { d.cache.autoCacheLibrary }, set: { on in
                        put("/api/settings/cache", ["auto_cache_library": .bool(on)], reload)
                    }))
                    .tint(Theme.accent)
                }

                Section("Canvas") {
                    Toggle("Make Canvas loops", isOn: Binding(get: { d.canvas.enabled }, set: { on in
                        put("/api/settings/canvas", ["enabled": .bool(on), "cap_bytes": .number(Double(d.canvas.capBytes))], reload)
                    }))
                    .tint(Theme.accent)
                    LabeledContent("Stored", value: "\(d.canvas.count) loops · \(bytes(d.canvas.usedBytes)) of \(bytes(d.canvas.capBytes))")
                }

                Section("Covers") {
                    Stepper("Limit: \(d.covers.capBytes / (1 << 30)) GB", value: Binding(get: { d.covers.capBytes / (1 << 30) }, set: { gb in
                        put("/api/settings/covers", ["cap_bytes": .number(Double(max(1, gb)) * Double(1 << 30)), "max_age_days": d.covers.maxAgeDays.map { .number(Double($0)) } ?? .null], reload)
                    }), in: 1...500)
                    Button("Clean up now") { model.act("Clean-up queued", { try await $0.call("POST", "/api/settings/covers/clean-now") }) }
                }

                Section("Stats and charts") {
                    Picker("Home time zone", selection: Binding(get: { d.timeZone }, set: { tz in put("/api/settings/analytics", ["home_tz": .string(tz)], reload) })) {
                        ForEach(Array(Set(TimeZone.knownTimeZoneIdentifiers + [d.timeZone, "UTC"])).sorted(), id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                    Picker("Charts country", selection: Binding(get: { d.country }, set: { c in put("/api/settings/charts", ["country": .string(c)], reload) })) {
                        ForEach(Array(Set(Locale.Region.isoRegions.map(\.identifier).filter { $0.count == 2 } + ["ZZ", d.country])).sorted(), id: \.self) { code in
                            Text(code == "ZZ" ? "Global" : (Locale.current.localizedString(forRegionCode: code) ?? code)).tag(code)
                        }
                    }
                    .pickerStyle(.navigationLink)
                }

                Section {
                    ForEach(d.sessions) { s in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.current ? "\(s.deviceName) (this one)" : s.deviceName)
                            Text("Last used \(EditLog.date(s.lastSeenAt)?.formatted(.relative(presentation: .named)) ?? "")").font(.caption).foregroundStyle(Theme.text2)
                        }
                        .swipeActions {
                            if !s.current {
                                Button("Sign out", role: .destructive) { model.act("Signed out", { try await $0.call("DELETE", "/api/sessions/\(s.id)") }, then: reload) }
                            }
                        }
                    }
                    Button("Change password") { changingPassword = true }
                } header: { Text("Signed in") } footer: { Text("Swipe a sign-in to end it.") }
            }
            .alert("Change password", isPresented: $changingPassword) {
                SecureField("Current password", text: $password.0)
                SecureField("New password", text: $password.1)
                Button("Change") {
                    struct Body: Encodable { let currentPassword: String; let newPassword: String }
                    let body = Body(currentPassword: password.0, newPassword: password.1)
                    password = ("", "")
                    model.act("Password changed", { try await $0.call("POST", "/api/auth/password", body: body) })
                }
                Button("Cancel", role: .cancel) { password = ("", "") }
            }
        }
        .navigationTitle("Server settings")
        .accessibilityIdentifier("serverSettingsPage")
    }

    private func status(_ p: ProviderInfo) -> String {
        if !p.enabled { return "Off" }
        switch p.status {
        case "down": return "Not working" + (p.lastError.map { ": \($0)" } ?? "")
        case "degraded": return "Had trouble lately"
        default: return p.lastOkAt.flatMap { EditLog.date($0) }.map { "Worked \($0.formatted(.relative(presentation: .named)))" } ?? "OK"
        }
    }

    private func bytes(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }

    private func put(_ path: String, _ body: [String: JSONValue], _ reload: @escaping () async -> Void) {
        model.act("Saved", { try await $0.call("PUT", path, body: body) }, then: reload)
    }

    static var demo: Data {
        Data(providers: [ProviderInfo(id: "youtube_music", name: "YouTube Music", enabled: true, status: "ok", priority: 1, lastOkAt: Format.iso.string(from: Date())),
                         ProviderInfo(id: "musicbrainz", name: "MusicBrainz", enabled: true, status: "degraded", priority: 3),
                         ProviderInfo(id: "lastfm", name: "Last.fm", enabled: false, status: "disabled", priority: 9)],
             cache: CacheSettings(capBytes: 60 << 30, usedBytes: 38 << 30, autoCacheLibrary: true, backgroundFetchesPerHour: 60),
             canvas: CanvasSettings(enabled: true, capBytes: 2 << 30, usedBytes: 400 << 20, count: 212),
             covers: CoverSettings(capBytes: 20 << 30),
             timeZone: "America/Los_Angeles", country: "US",
             sessions: [SessionView(id: "s1", deviceName: "Resonance on iPhone", userAgent: "", createdAt: Format.iso.string(from: Date()), lastSeenAt: Format.iso.string(from: Date()), current: true),
                        SessionView(id: "s2", deviceName: "Edge on Windows", userAgent: "", createdAt: Format.iso.string(from: Date()), lastSeenAt: Format.iso.string(from: Date().addingTimeInterval(-3600)), current: false)])
    }
}
