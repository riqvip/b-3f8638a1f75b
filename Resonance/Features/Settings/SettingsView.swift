import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("coverCacheMB") private var coverCacheMB = 300
    @State private var coverBytes = 0
    @State private var version: String?
    @State private var scrolled = false

    private static let cacheSizes = [100, 300, 1000, 2000]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SettingsNavRow(title: "General", subtitle: "Accent colour · Appearance · Display", symbol: "paintpalette") { GeneralSettingsPage() }
                SettingsNavRow(title: "Playback", subtitle: "Autoplay · Sound · Canvas", symbol: "play.circle") { PlaybackSettingsPage() }
                SettingsNavRow(title: "Library", subtitle: "Save button · Main album · Taste profile", symbol: "books.vertical") { LibrarySettingsPage() }
                SettingsNavRow(title: "Spotify", subtitle: "Accounts · Imports", symbol: "arrow.triangle.2.circlepath") { SpotifyView() }
                SettingsNavRow(title: "Storage", subtitle: "Song cache · Canvas · Covers", symbol: "externaldrive") { ServerSettingsView() }
                SettingsNavRow(title: "Details", subtitle: "Artist photos · Descriptions · Last.fm", symbol: "photo.on.rectangle") { DetailsSettingsPage() }
                SettingsNavRow(title: "System", subtitle: "Sources · Matching · Uploads", symbol: "server.rack") { SystemSettingsPage() }
                SettingsNavRow(title: "Account", subtitle: "Devices · Passkeys · Sign-ins", symbol: "person.crop.circle") { AccountSettingsPage() }

                SettingsSectionHeader("This iPhone")
                SettingsNavRow(title: "Downloads", subtitle: "\(model.downloads.stored.count) songs", symbol: "arrow.down.circle") { DownloadsPage() }
                Menu {
                    ForEach(Self.cacheSizes, id: \.self) { mb in
                        Button { coverCacheMB = mb } label: {
                            if coverCacheMB == mb { Label(cacheLabel(mb), systemImage: "checkmark") } else { Text(cacheLabel(mb)) }
                        }
                    }
                } label: {
                    SettingsRowLabel(symbol: "photo.on.rectangle", title: "Cover cache", value: cacheLabel(coverCacheMB), showsChevron: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cover cache")
                .accessibilityValue(cacheLabel(coverCacheMB))
                SettingsRowLabel(symbol: "photo.stack", title: "Covers on this iPhone", value: ByteCountFormatter.string(fromByteCount: Int64(coverBytes), countStyle: .file))
                Button { Haptics.tap(); ImageLoader.shared.clearDisk(); coverBytes = 0; model.say("Covers cleared") } label: {
                    SettingsRowLabel(symbol: "trash", title: "Clear covers")
                }
                .buttonStyle(.plain)
                SettingsRowLabel(symbol: "externaldrive", title: "Saved pages", value: ByteCountFormatter.string(fromByteCount: Int64(ResponseCache.shared.usage), countStyle: .file))
                Text("Covers you've seen stay on the phone so screens work offline. A new size applies after the app restarts.")
                    .font(.system(size: 13)).foregroundStyle(Theme.text2)
                    .padding(.horizontal, 16).padding(.top, 8)

                SettingsSectionHeader("About")
                SettingsRowLabel(symbol: "server.rack", title: "Server", value: model.api?.server.host() ?? "—")
                SettingsRowLabel(symbol: "tag", title: "Server version", value: version ?? "—")
                SettingsRowLabel(symbol: "info.circle", title: "App version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                SettingsRowLabel(symbol: "icloud.and.arrow.up", title: "Listens waiting to send", value: "\(model.player.outbox.pending)")
                SettingsRowLabel(symbol: "arrow.triangle.2.circlepath", title: "Changes waiting to sync", value: "\(model.edits.pending.count)")
            }
            .padding(.top, 12)
            .padding(.bottom, 40)
        }
        .background(Theme.surface.ignoresSafeArea())
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > 1
        } action: { _, isScrolled in
            if scrolled != isScrolled { scrolled = isScrolled }
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationTitle("Settings")
        .task {
            coverBytes = ImageLoader.shared.diskUsage
            if let api = model.api, api.demo == nil, let health: Health = try? await api.send("GET", "/api/health") { version = health.version }
            else if model.isDemo { version = "demo" }
        }
        .accessibilityIdentifier("settings")
    }

    private func cacheLabel(_ mb: Int) -> String {
        mb >= 1000 ? "\(mb / 1000) GB" : "\(mb) MB"
    }

    /// Spotify's Settings header: a 44 pt circle back button (and the title centred) on a bar
    /// that blurs what scrolls beneath it.
    private var header: some View {
        ZStack {
            Text("Settings")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.text)
            HStack(spacing: 0) {
                Button { Haptics.tap(); dismiss() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.text)
                        .frame(width: 44, height: 44)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background {
            Group {
                if scrolled {
                    ZStack {
                        Rectangle().fill(.ultraThinMaterial)
                        Rectangle().fill(Theme.surface.opacity(0.6))
                    }
                } else {
                    Rectangle().fill(Theme.surface)
                }
            }
            .ignoresSafeArea(edges: .top)
        }
    }
}

private struct SettingsSectionHeader: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 16)
            .padding(.top, 28)
            .padding(.bottom, 6)
    }
}

/// A Spotify settings row: 24 pt line icon, title with a grey summary line, and a chevron.
private struct SettingsNavRow<Destination: View>: View {
    let title: String
    let subtitle: String
    let symbol: String
    let destination: Destination

    init(title: String, subtitle: String, symbol: String, @ViewBuilder destination: () -> Destination) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.destination = destination()
    }

    var body: some View {
        NavigationLink {
            destination
        } label: {
            SettingsRowLabel(symbol: symbol, title: title, subtitle: subtitle, showsChevron: true)
        }
        .buttonStyle(.plain)
    }
}

private struct SettingsRowLabel: View {
    let symbol: String
    let title: String
    var subtitle: String?
    var value: String?
    var showsChevron = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(Theme.text)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16, weight: .regular)).foregroundStyle(Theme.text).lineLimit(1)
                if let subtitle {
                    Text(subtitle).font(.system(size: 13, weight: .regular)).foregroundStyle(Theme.text2).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let value {
                Text(value).font(.system(size: 16, weight: .regular)).foregroundStyle(Theme.text2).lineLimit(1).minimumScaleFactor(0.8)
            }
            if showsChevron {
                Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text2)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: subtitle != nil ? 58 : 52)
        .contentShape(Rectangle())
    }
}

/// System, as the web's tab: sources and the server, matching, uploads.
struct SystemSettingsPage: View {
    var body: some View {
        List {
            NavigationLink { SystemView() } label: { Label("Sources and system", systemImage: "server.rack") }
            NavigationLink { MatchingView() } label: { Label("Matching", systemImage: "link") }
            NavigationLink { UploadsView() } label: { Label("Uploads", systemImage: "square.and.arrow.up") }
        }
        .navigationTitle("System")
    }
}

/// Account, as the web's tab: devices, passkeys, password, sign-ins, sign out.
struct AccountSettingsPage: View {
    @Environment(AppModel.self) private var model
    @State private var passkeys: [Passkey]?

    nonisolated struct Passkey: Codable, Hashable, Sendable { var id: String; var name: String?; var createdAt: String?; var lastUsedAt: String? }

    var body: some View {
        List {
            Section {
                NavigationLink { DevicesSettings() } label: { Text("Devices") }
            }
            Section {
                if let passkeys {
                    if passkeys.isEmpty { Text("No passkeys yet. Add one from the web app on a computer or in Safari.").foregroundStyle(Theme.text2) }
                    ForEach(passkeys, id: \.id) { p in
                        VStack(alignment: .leading) {
                            Text(p.name ?? "Passkey")
                            Text(p.lastUsedAt.map { "Last used \(Format.relative($0))" } ?? "Never used").font(.footnote).foregroundStyle(Theme.text2)
                        }
                        .swipeActions {
                            Button("Delete", role: .destructive) {
                                model.attempt("delete the passkey") {
                                    try await model.api?.call("DELETE", "/api/auth/passkeys/\(p.id)")
                                    self.passkeys?.removeAll { $0.id == p.id }
                                }
                            }
                        }
                    }
                } else { ProgressView() }
                if let api = model.api {
                    Link(destination: api.server.appending(path: "settings").appending(queryItems: [URLQueryItem(name: "tab", value: "account")])) {
                        Label("Add a passkey in Safari…", systemImage: "key")
                    }
                }
            } header: { Text("Passkeys") } footer: {
                Text("Sign in with your fingerprint, face or device PIN instead of typing your password. Passkeys are made on the web page, which opens in Safari.")
            }
            Section {
                NavigationLink { ServerSettingsView() } label: { Text("Password and sign-ins") }
            }
            Section {
                Button("Sign out", role: .destructive) { Task { await model.signOut() } }
            }
        }
        .navigationTitle("Account")
        .task {
            struct List_: Decodable { let passkeys: [Passkey] }
            passkeys = (try? await model.api?.send("GET", "/api/auth/passkeys", as: List_.self))?.passkeys ?? []
        }
    }
}

/// Every device signed in to the server, with what it plays and its downloads.
struct DevicesSettings: View {
    @Environment(AppModel.self) private var model
    @State private var devices: [Device] = []

    var body: some View {
        List {
            ForEach(devices) { d in
                HStack(spacing: 14) {
                    Image(systemName: d.symbol).font(.system(size: 20)).frame(width: 32).foregroundStyle(d.online ? Theme.text : Theme.text2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.id == model.devices.me ? "\(d.name) (this iPhone)" : d.name)
                        Text(d.online ? (d.playing ? "Playing now" : "Online") : (d.lastSeenAt.flatMap { EditLog.date($0) }.map { "Seen \($0.formatted(.relative(presentation: .named)))" } ?? "Offline"))
                            .font(.footnote).foregroundStyle(Theme.text2)
                    }
                }
            }
        }
        .navigationTitle("Devices")
        .task { devices = (try? await model.api?.devices()) ?? model.devices.list }
    }
}
