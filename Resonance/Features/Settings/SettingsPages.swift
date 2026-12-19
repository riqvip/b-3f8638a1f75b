import SwiftUI

// The web's Settings tabs as pages: General, Playback, Library, Spotify, Storage, Details,
// System and Account, each with the same sections and wording (web `routes/settings`).

/// The accent colour, kept on this device as the web keeps it in the browser.
nonisolated enum AccentStore {
    static let presets: [(String, String)] = [("Green", "#3ddc97"), ("Teal", "#2dd4bf"), ("Sky", "#38bdf8"), ("Blue", "#6b8cff"), ("Violet", "#a78bfa"),
                                             ("Pink", "#f472b6"), ("Red", "#ff3b4e"), ("Orange", "#ff8a3d"), ("Gold", "#fbbf24"), ("White", "#f2f2f2")]
    static var hex: String {
        let d = UserDefaults.standard
        if d.string(forKey: "accentMode") == "song", let song = d.string(forKey: "accentSongColor"), !song.isEmpty { return song }
        return d.string(forKey: "accentColor") ?? "#3ddc97"
    }
}

/// A list you reorder by dragging, first wins (Main album, Photo order, Description order).
struct OrderList: View {
    let title: String
    @Binding var items: [String]
    let names: [String: String]
    var footer: String?
    let onChange: ([String]) -> Void

    var body: some View {
        Section {
            ForEach(items, id: \.self) { item in
                Text(names[item] ?? item)
            }
            .onMove { from, to in
                items.move(fromOffsets: from, toOffset: to)
                onChange(items)
            }
        } header: {
            Text(title)
        } footer: {
            if let footer { Text(footer) }
        }
    }
}

// MARK: General

struct GeneralSettingsPage: View {
    @Environment(AppModel.self) private var model
    @AppStorage("accentColor") private var accentColor = "#3ddc97"
    @AppStorage("accentMode") private var accentMode = "preset"
    @AppStorage("serverMarks") private var serverMarks = true
    @AppStorage("appearance") private var appearance = "dark"
    @AppStorage("tabBarStyle") private var tabBarStyle = "spotify"
    @State private var exactViews: Bool?
    @State private var custom = Color(hex: "#3ddc97")

    var body: some View {
        Form {
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 12)], spacing: 12) {
                    ForEach(AccentStore.presets, id: \.1) { name, hex in
                        Button { accentColor = hex; accentMode = "preset" } label: {
                            Circle().fill(Color(hex: hex)).frame(width: 40, height: 40)
                                .overlay { if accentMode != "song" && accentColor.lowercased() == hex { Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(.black) } }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(name)
                    }
                    ColorPicker("Any colour", selection: $custom, supportsOpacity: false).labelsHidden()
                        .onChange(of: custom) { _, c in accentColor = c.hexString; accentMode = "custom" }
                }
                .padding(.vertical, 4)
                Toggle("Match the song", isOn: Binding(get: { accentMode == "song" }, set: { accentMode = $0 ? "song" : "preset" }))
                    .tint(Theme.accent)
            } header: {
                Text("Accent colour")
            } footer: {
                Text("“Match the song”: the accent follows the playing song’s cover colour and changes with every song.")
            }
            Section("Appearance") {
                Picker("Theme", selection: $appearance) {
                    Text("Dark").tag("dark")
                    Text("Light").tag("light")
                    Text("System").tag("system")
                }
            }
            Section {
                Picker("Tab bar style", selection: $tabBarStyle) {
                    Text("Spotify").tag("spotify")
                    Text("Liquid Glass").tag("liquidGlass")
                }
            } header: {
                Text("Tab bar")
            } footer: {
                Text("Spotify draws its own tab bar with the mini player above it. Liquid Glass uses the system tab bar and its mini player accessory.")
            }
            Section {
                Toggle("Show which songs are on the server", isOn: $serverMarks)
                    .tint(Theme.accent)
                if let exactViews {
                    Toggle("Show exact view counts", isOn: Binding(get: { exactViews }, set: { setViews($0) }))
                        .tint(Theme.accent)
                }
            } header: {
                Text("Display")
            } footer: {
                Text("A small grey server icon on songs, and “12 of 40 on server” on playlists and albums. Exact views show in full, like 7,000,123, instead of 7M, on all your devices.")
            }
            Section("Share menu") {
                ForEach(["youtube_music", "youtube", "spotify", "songlink"], id: \.self) { s in
                    Toggle(ShareService.labels[s] ?? s, isOn: Binding(get: { model.library.shareServices.contains(s) }, set: { on in
                        let order = ["youtube_music", "youtube", "spotify", "songlink"]
                        let next = on ? order.filter { $0 == s || model.library.shareServices.contains($0) } : model.library.shareServices.filter { $0 != s }
                        guard let api = model.api else { return }
                        Task { do { try await model.library.setShareServices(api, next) } catch { model.say("Couldn’t save your share options. Please try again.") } }
                    }))
                    .tint(Theme.accent)
                }
            }
        }
        .navigationTitle("General")
        .task {
            custom = Color(hex: accentColor)
            struct Display: Decodable { let views: String }
            if let d = try? await model.api?.send("GET", "/api/settings/display", as: Display.self) { exactViews = d.views == "exact" }
        }
    }

    private func setViews(_ on: Bool) {
        exactViews = on
        model.attempt("change that") { try await model.api?.call("PUT", "/api/settings/display", body: ["views": on ? "exact" : "short"]) }
    }
}

// MARK: Playback

struct PlaybackSettingsPage: View {
    @Environment(AppModel.self) private var model
    @AppStorage("canvas") private var canvas = true
    @State private var uploads: Bool?

    var body: some View {
        @Bindable var player = model.player
        Form {
            Section {
                Toggle("Autoplay", isOn: $player.autoplay)
                    .tint(Theme.accent)
                if player.autoplay, let uploads {
                    Toggle("Autoplay can suggest uploads", isOn: Binding(get: { uploads }, set: { setUploads($0) }))
                        .tint(Theme.accent)
                }
            } header: { Text("Playback") } footer: {
                Text("When the list ends, similar songs keep playing. Uploads are videos other people put on YouTube; off keeps autoplay to official songs.")
            }
            Section {
                Toggle(isOn: $player.normalize) {
                    SettingLabel("Even out loudness", "Plays every song at a similar volume, so loud masters don’t jump out.")
                }
                .tint(Theme.accent)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        SettingLabel("Crossfade", "Blend the end of a song into the next. Off keeps albums gapless.")
                        Spacer()
                        Text(player.crossfadeMs == 0 ? "Off" : "\(player.crossfadeMs / 1000) s")
                            .font(.system(size: 15).monospacedDigit()).foregroundStyle(Theme.text2)
                    }
                    Slider(value: Binding(get: { Double(player.crossfadeMs) }, set: { player.crossfadeMs = Int($0.rounded()) }),
                           in: 0...12000, step: 1000)
                        .accessibilityLabel("Crossfade")
                        .accessibilityValue(player.crossfadeMs == 0 ? "Off" : "\(player.crossfadeMs / 1000) seconds")
                }
                Toggle(isOn: $player.eqEnabled) {
                    SettingLabel("Equalizer", "Shape the sound for your headphones or speakers.")
                }
                .tint(Theme.accent)
                if player.eqEnabled { EqualizerEditor() }
            } header: { Text("Sound") } footer: {
                Text("These settings belong to this iPhone, since they depend on its speakers or headphones.")
            }
            Section {
                Toggle("Canvas", isOn: $canvas)
                    .tint(Theme.accent)
            } footer: {
                Text("Canvas shows a song’s short looping video behind Now playing.")
            }
        }
        .navigationTitle("Playback")
        .task {
            struct Autoplay: Decodable { let uploads: Bool }
            uploads = (try? await model.api?.send("GET", "/api/settings/autoplay", as: Autoplay.self))?.uploads
        }
    }

    private func setUploads(_ on: Bool) {
        let before = uploads
        uploads = on
        Task {
            do { try await model.api?.call("PUT", "/api/settings/autoplay", body: ["uploads": on]) }
            catch { uploads = before; model.say("Couldn’t change that. Please try again.") }
        }
    }
}

/// A setting's name with the web's description under it.
struct SettingLabel: View {
    let title: String
    let detail: String
    init(_ title: String, _ detail: String) { self.title = title; self.detail = detail }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.system(size: 13)).foregroundStyle(Theme.text2)
        }
    }
}

/// The web's equalizer: preset chips (Custom when the bands match none) and ten bands of ±12 dB.
/// A double tap puts a band back to 0, as a double click does on the web.
struct EqualizerEditor: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let player = model.player
        VStack(alignment: .leading, spacing: 14) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Equalizer.presets, id: \.name) { preset in
                        let on = player.eqPreset == preset.name
                        Button { Haptics.selection(); player.eqGains = preset.gains } label: {
                            Text(preset.name).font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(on ? Theme.bg : Theme.text)
                                .padding(.horizontal, 12).frame(height: 30)
                                .background(Capsule().fill(on ? Theme.text : Theme.surface2))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                    if player.eqPreset == nil {
                        Text("Custom").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.bg)
                            .padding(.horizontal, 12).frame(height: 30).background(Capsule().fill(Theme.text))
                    }
                }
            }
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(Equalizer.bands.enumerated()), id: \.offset) { i, hz in
                    EqualizerBand(hz: hz, gain: Binding(get: { player.eqGains[i] }, set: { v in
                        var g = player.eqGains
                        g[i] = v
                        player.eqGains = g
                    }))
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 190)
        }
        .padding(.vertical, 6)
    }
}

private struct EqualizerBand: View {
    let hz: Double
    @Binding var gain: Int

    var body: some View {
        VStack(spacing: 6) {
            Text(gain > 0 ? "+\(gain)" : "\(gain)").font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.text2)
            GeometryReader { geo in
                // A vertical slider: top is +12 dB, bottom -12 dB; drag anywhere on the track.
                let h = geo.size.height
                let limit = Double(Equalizer.limitDb)
                let y = h * (1 - (Double(gain) + limit) / (2 * limit))
                ZStack(alignment: .top) {
                    Capsule().fill(Theme.surface2).frame(width: 4)
                    Rectangle().fill(Theme.text3.opacity(0.5)).frame(width: 12, height: 1).offset(y: h / 2)
                    Capsule().fill(Theme.text).frame(width: 4, height: abs(y - h / 2))
                        .offset(y: min(y, h / 2))
                    Circle().fill(.white).frame(width: 18, height: 18).shadow(radius: 2).offset(y: y - 9)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let fraction = 1 - max(0, min(1, v.location.y / h))
                    let value = Int((fraction * 2 * limit - limit).rounded())
                    if value != gain { gain = value; Haptics.selection() }
                })
                .onTapGesture(count: 2) { gain = 0 }
            }
            Text(Equalizer.label(hz)).font(.system(size: 11)).foregroundStyle(Theme.text2)
        }
        .accessibilityElement()
        .accessibilityLabel("\(Equalizer.label(hz)) hertz")
        .accessibilityValue("\(gain) decibels")
        .accessibilityAdjustableAction { d in
            switch d {
            case .increment: gain = min(Equalizer.limitDb, gain + 1)
            case .decrement: gain = max(-Equalizer.limitDb, gain - 1)
            @unknown default: break
            }
        }
    }
}

// MARK: Library

struct LibrarySettingsPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                Picker("Save button", selection: Binding(get: { saveKey }, set: { setSave($0) })) {
                    Text("Liked Songs").tag("liked")
                    Text("Ask every time").tag("ask")
                    ForEach(model.library.playlists.filter { $0.readOnly != true }) { p in Text(p.name).tag("playlist:\(p.id)") }
                }
            } header: { Text("Save button") } footer: {
                Text("Where the + button and “Save” put a song. Picking a playlist makes it your main one: its songs show the green check.")
            }
            Section {
                NavigationLink { MainAlbumSettingsPage() } label: { Text("Main album") }
                NavigationLink { AutoChangesView() } label: { Text("Fixed automatically") }
                NavigationLink { DuplicatesView() } label: { Text("Possible duplicates") }
                NavigationLink { TasteProfilePage() } label: { Text("Taste profile") }
                NavigationLink { DeletedView() } label: { Text("Recently deleted") }
            }
        }
        .navigationTitle("Library")
    }

    private var saveKey: String {
        let t = model.library.saveTarget
        return t.target == "playlist" ? "playlist:\(t.playlistId ?? "")" : t.target
    }

    private func setSave(_ key: String) {
        guard let api = model.api else { return }
        let next = key.hasPrefix("playlist:") ? SaveTarget(target: "playlist", playlistId: String(key.dropFirst(9))) : SaveTarget(target: key)
        Task { do { try await model.library.setSaveTarget(api, next) } catch { model.say("Couldn’t change the save button. Please try again.") } }
    }
}

struct MainAlbumSettingsPage: View {
    @Environment(AppModel.self) private var model
    @State private var order: [String] = []
    @State private var date = "oldest"
    @State private var loaded = false
    private static let names = ["album": "Album", "ep": "EP", "single": "Single", "other": "Other or unknown type", "compilation": "Compilation", "own": "Song’s own picture"]

    var body: some View {
        Form {
            if loaded {
                OrderList(title: "Release types, first wins", items: $order, names: Self.names,
                          footer: "Which release a song belongs to when it’s on several. Your own picks on a song stay.") { _ in save() }
                Section("Among releases of the same type") {
                    Picker("Date", selection: Binding(get: { date }, set: { date = $0; save() })) {
                        Text("Oldest first").tag("oldest")
                        Text("Newest first").tag("newest")
                    }
                    .pickerStyle(.inline).labelsHidden()
                }
            } else { ProgressView() }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Main album")
        .task {
            struct S: Decodable { let order: [String]; let date: String }
            if let s = try? await model.api?.send("GET", "/api/settings/main-album", as: S.self) { order = s.order; date = s.date }
            loaded = true
        }
    }

    private func save() {
        struct Body: Encodable { let order: [String]; let date: String }
        model.attempt("save the order") { try await model.api?.call("PUT", "/api/settings/main-album", body: Body(order: order, date: date)) }
    }
}

nonisolated struct TasteExclusionItem: Codable, Hashable, Sendable {
    var id: String
    var kind: String
    var name: String
    var subtitle: String?
    var artworkUrl: String?
}

struct TasteProfilePage: View {
    @Environment(AppModel.self) private var model
    @State private var items: [TasteExclusionItem]?

    var body: some View {
        List {
            Section {
                if let items {
                    if items.isEmpty { Text("Nothing excluded. Use “Exclude from your taste profile” in any menu.").foregroundStyle(Theme.text2) }
                    ForEach(items, id: \.id) { i in
                        HStack(spacing: 12) {
                            ArtworkView(path: i.artworkUrl, size: 44, shape: i.kind == "artist" ? .circle : .rounded)
                            VStack(alignment: .leading) {
                                Text(i.name).lineLimit(1)
                                Text([i.kind.capitalized, i.subtitle].compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(Theme.text2)
                            }
                            Spacer()
                            Button("Include") {
                                model.setExcluded(i.kind, i.id, false, name: i.name)
                                self.items?.removeAll { $0.id == i.id }
                            }
                            .buttonStyle(.glass)
                        }
                    }
                } else { ProgressView() }
            } footer: {
                Text("Excluded songs, artists and albums aren’t suggested and don’t shape your recommendations. An excluded playlist’s plays don’t count.")
            }
        }
        .navigationTitle("Taste profile")
        .task { items = (try? await model.api?.send("GET", "/api/taste/exclusions", as: [TasteExclusionItem].self)) ?? [] }
    }
}

// MARK: Details

struct DetailsSettingsPage: View {
    @Environment(AppModel.self) private var model
    @State private var images: (enabled: Bool, fanart: Bool)?
    @State private var fanartKey = ""
    @State private var photo: [String: [String]] = [:]
    @State private var desc: [String: [String]] = [:]
    @State private var englishOnly: Bool?
    @State private var lastfmSet: Bool?
    @State private var lastfmKey = ""

    private static let photoNames = ["ytm_picture": "YouTube Music profile picture", "youtube_avatar": "YouTube channel picture", "ytm_banner": "YouTube Music banner",
                                     "youtube_banner": "YouTube channel banner", "fanart": "fanart.tv", "theaudiodb": "TheAudioDB", "deezer": "Deezer",
                                     "spotify": "Spotify", "album": "One of their album covers", "fanart_banner": "fanart.tv banner", "theaudiodb_banner": "TheAudioDB banner"]
    private static let descNames = ["youtube_music": "YouTube Music", "wikipedia": "Wikipedia", "theaudiodb": "TheAudioDB", "youtube": "YouTube channel"]

    var body: some View {
        Form {
            if let images {
                Section {
                    Toggle("Get artist photos", isOn: Binding(get: { images.enabled }, set: { on in
                        self.images = (on, images.fanart)
                        model.attempt("change that") { try await model.api?.call("PUT", "/api/settings/artist-images", body: ["enabled": on]) }
                    }))
                    .tint(Theme.accent)
                    SecureField(images.fanart ? "fanart.tv key (set)" : "fanart.tv personal key (optional)", text: $fanartKey)
                        .onSubmit {
                            let k = fanartKey.trimmingCharacters(in: .whitespaces)
                            model.attempt("save the key") {
                                struct Body: Encodable { let fanartKey: String? }
                                try await model.api?.call("PUT", "/api/settings/artist-images", body: Body(fanartKey: k.isEmpty ? nil : k))
                                fanartKey = ""; self.images = (images.enabled, !k.isEmpty); model.say("Saved")
                            }
                        }
                } header: { Text("Artist photos") } footer: { Text("Pictures and banners from YouTube Music, fanart.tv, TheAudioDB, Deezer and Spotify.") }
            }
            ForEach(["picture", "banner", "about"], id: \.self) { slot in
                if photo[slot] != nil {
                    OrderList(title: "\(slot == "about" ? "About photo" : slot.capitalized) sources, first wins",
                              items: Binding(get: { photo[slot] ?? [] }, set: { photo[slot] = $0 }), names: Self.photoNames,
                              footer: slot == "about" ? "Photos you chose in Edit details never change." : nil) { _ in savePhotos() }
                }
            }
            if let englishOnly {
                Section {
                    Toggle("English only", isOn: Binding(get: { englishOnly }, set: { on in
                        self.englishOnly = on
                        model.attempt("change that") { try await model.api?.call("PUT", "/api/settings/descriptions", body: ["english_only": on]) }
                    }))
                    .tint(Theme.accent)
                } header: { Text("Description order") } footer: { Text("Text you wrote or picked in Edit details never changes.") }
            }
            ForEach(["artist", "album", "song"], id: \.self) { kind in
                if desc[kind] != nil {
                    OrderList(title: "\(kind.capitalized) description sources, first wins",
                              items: Binding(get: { desc[kind] ?? [] }, set: { desc[kind] = $0 }), names: Self.descNames) { _ in saveDescriptions() }
                }
            }
            if let lastfmSet {
                Section {
                    SecureField(lastfmSet ? "Last.fm key (set)" : "Last.fm API key", text: $lastfmKey)
                        .onSubmit { setLastfm(lastfmKey.trimmingCharacters(in: .whitespaces)) }
                    if lastfmSet { Button("Remove key", role: .destructive) { setLastfm(nil) } }
                } header: { Text("Tags from Last.fm") } footer: {
                    Text("Genres and moods from Last.fm for your songs and artists, used by mixes. Get a free key at last.fm/api.")
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Details")
        .task { await load() }
    }

    private func load() async {
        guard let api = model.api else { return }
        struct Images: Decodable { let enabled: Bool; let fanartConfigured: Bool }
        struct Order: Decodable { let picture: [String]; let banner: [String]; let about: [String] }
        struct Desc: Decodable { let artist: [String]; let album: [String]; let song: [String] }
        struct English: Decodable { let englishOnly: Bool }
        struct Discovery: Decodable { let lastfmKeySet: Bool }
        if let i = try? await api.send("GET", "/api/settings/artist-images", as: Images.self) { images = (i.enabled, i.fanartConfigured) }
        if let o = try? await api.send("GET", "/api/settings/artist-photo-order", as: Order.self) { photo = ["picture": o.picture, "banner": o.banner, "about": o.about] }
        if let d = try? await api.send("GET", "/api/settings/description-order", as: Desc.self) { desc = ["artist": d.artist, "album": d.album, "song": d.song] }
        englishOnly = (try? await api.send("GET", "/api/settings/descriptions", as: English.self))?.englishOnly
        lastfmSet = (try? await api.send("GET", "/api/settings/discovery", as: Discovery.self))?.lastfmKeySet
    }

    private func savePhotos() {
        model.attempt("save the order") { try await model.api?.call("PUT", "/api/settings/artist-photo-order", body: photo) }
    }

    private func saveDescriptions() {
        model.attempt("save the order") { try await model.api?.call("PUT", "/api/settings/description-order", body: desc) }
    }

    private func setLastfm(_ key: String?) {
        model.attempt("save the key") {
            struct Body: Encodable { let lastfmKey: String? }
            try await model.api?.call("PUT", "/api/settings/discovery", body: Body(lastfmKey: key))
            lastfmSet = key != nil
            lastfmKey = ""
            model.say(key == nil ? "Key removed" : "Saved")
        }
    }
}

extension Color {
    /// "#rrggbb" for the colour picker.
    var hexString: String {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02x%02x%02x", Int(max(0, min(1, r)) * 255), Int(max(0, min(1, g)) * 255), Int(max(0, min(1, b)) * 255))
    }
}
