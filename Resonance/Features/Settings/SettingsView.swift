import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var version: String?
    @State private var scrolled = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SettingsNavRow(title: "General", subtitle: "Accent colour · Display · Share menu · Discord", symbol: "paintpalette") { GeneralSettingsPage() }
                SettingsNavRow(title: "Playback", subtitle: "Autoplay · Sound · Play counts", symbol: "play.circle") { PlaybackSettingsPage() }
                SettingsNavRow(title: "Notifications", subtitle: "Reminders · Music · System", symbol: "bell") { NotificationSettingsPage() }
                SettingsNavRow(title: "This iPhone", subtitle: "Equalizer · Appearance · Downloads · Cache", symbol: "iphone") { ThisPhoneSettingsPage() }
                SettingsNavRow(title: "Library", subtitle: "Save button · Merged artists · Taste profile", symbol: "books.vertical") { LibrarySettingsPage() }
                SettingsNavRow(title: "Spotify", subtitle: "Accounts · Imports · Spotify app", symbol: "arrow.triangle.2.circlepath") { SpotifyView() }
                SettingsNavRow(title: "Storage", subtitle: "Songs · Covers · Canvas · Downloads", symbol: "externaldrive") { StorageSettingsPage() }
                SettingsNavRow(title: "Details", subtitle: "Artist photos · Descriptions · Last.fm", symbol: "photo.on.rectangle") { DetailsSettingsPage() }
                SettingsNavRow(title: "Apps", subtitle: "iPhone and Windows builds", symbol: "square.and.arrow.down") { AppsSettingsPage() }
                SettingsNavRow(title: "System", subtitle: "Sources · Server · Matching · Uploads", symbol: "server.rack") { SystemSettingsPage() }
                SettingsNavRow(title: "Account", subtitle: "Devices · Passkeys · Password", symbol: "person.crop.circle") { AccountSettingsPage() }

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
            if let api = model.api, api.demo == nil, let health: Health = try? await api.send("GET", "/api/health") { version = health.version }
            else if model.isDemo { version = "demo" }
        }
        .accessibilityIdentifier("settings")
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

/// System: sources and YouTube, what the server is doing, matching, uploads.
struct SystemSettingsPage: View {
    var body: some View {
        List {
            NavigationLink { SourcesSettingsPage() } label: { Label("Sources", systemImage: "antenna.radiowaves.left.and.right") }
            NavigationLink { SystemView() } label: { Label("Server", systemImage: "server.rack") }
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
    @State private var passkeysFailed = false

    nonisolated struct Passkey: Codable, Hashable, Sendable { var id: String; var name: String?; var createdAt: String?; var lastUsedAt: String? }

    var body: some View {
        List {
            Section {
                NavigationLink { DevicesSettings() } label: { Text("Devices") }
            }
            Section {
                if passkeysFailed { Text("Your passkeys couldn’t be loaded.").foregroundStyle(Theme.text2) }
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
                NavigationLink { SignInsPage() } label: { Text("Sign-ins and password") }
            }
            Section {
                Button("Sign out", role: .destructive) { Task { await model.askToSignOut() } }
            }
        }
        .navigationTitle("Account")
        .task {
            struct List_: Decodable { let passkeys: [Passkey] }
            // Unknown stays unknown: "No passkeys yet" would be wrong.
            passkeysFailed = false
            passkeys = (try? await model.api?.send("GET", "/api/auth/passkeys", as: List_.self))?.passkeys
            passkeysFailed = passkeys == nil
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
