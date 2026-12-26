import SwiftUI

/// Settings → Spotify: the owner's own Spotify app, which sync and song details go through (web
/// `SpotifyApp.svelte`).
struct SpotifyAppSection: View {
    @Environment(AppModel.self) private var model
    /// Accounts are disconnected when the app goes.
    let changed: () async -> Void
    @State private var app: SpotifyApp?
    @State private var clientId = ""
    @State private var secret = ""
    @State private var saving = false
    @State private var error: String?

    nonisolated struct SpotifyApp: Codable, Hashable, Sendable {
        nonisolated struct Progress: Codable, Hashable, Sendable { var done: Int; var total: Int }
        var configured: Bool
        var clientId: String?
        var redirectUri: String
        var enrichment: Progress
    }

    private static let dashboard = URL(string: "https://developer.spotify.com/dashboard")!

    var body: some View {
        Section {
            if let app {
                if app.configured {
                    HStack {
                        SettingLabel("Spotify app set up", "Client ID \(app.clientId ?? "")")
                        Spacer()
                        Button("Remove") { Task { await remove() } }.buttonStyle(.glass).controlSize(.small)
                    }
                    if app.enrichment.total > 0 {
                        Text(app.enrichment.done >= app.enrichment.total
                            ? "Songs that didn’t match on their own have Spotify’s details."
                            : "Getting Spotify’s details for songs that didn’t match on their own: \(app.enrichment.done.formatted()) of \(app.enrichment.total.formatted()).")
                            .font(.system(size: 13)).foregroundStyle(Theme.text2)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("1. Create an app on Spotify’s developer dashboard. Any name and description work.")
                        Text("2. Under Redirect URIs, add this address, and under Which API/SDKs tick Web API:")
                        Text(app.redirectUri).font(.system(size: 13, design: .monospaced)).foregroundStyle(Theme.text).textSelection(.enabled)
                        Text("3. Open the app’s Settings and paste its Client ID and Client secret below.")
                    }
                    .font(.system(size: 14)).foregroundStyle(Theme.text2)
                    .padding(.vertical, 4)
                    Link("Open the dashboard", destination: Self.dashboard)
                    Button("Copy the address") { UIPasteboard.general.string = app.redirectUri; model.say("Copied") }
                    TextField("Client ID", text: $clientId).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Client secret", text: $secret)
                    if let error { Text(error).font(.system(size: 13)).foregroundStyle(Theme.danger) }
                    Button(saving ? "Checking…" : "Save") { Task { await save() } }
                        .disabled(saving || clientId.trimmed.isEmpty || secret.trimmed.isEmpty)
                }
            } else { ProgressView() }
        } header: { Text("Spotify app") } footer: {
            if app?.configured == false {
                Text("Needed to keep adding what you play on Spotify, bring in your liked songs and playlists, and get exact song details for better matching.")
            }
        }
        .task { app = try? await model.api?.send("GET", "/api/spotify/app", as: SpotifyApp.self) }
    }

    private func save() async {
        struct Body: Encodable { let clientId: String; let clientSecret: String }
        saving = true
        error = nil
        defer { saving = false }
        do {
            app = try await model.api?.send("PUT", "/api/spotify/app", body: Body(clientId: clientId.trimmed, clientSecret: secret.trimmed), as: SpotifyApp.self)
            (clientId, secret) = ("", "")
        } catch {
            self.error = (error as? APIError)?.code == "invalid_credentials"
                ? "Spotify didn’t accept that Client ID and secret. Check both and try again."
                : "Couldn’t check them with Spotify. Please try again."
        }
    }

    private func remove() async {
        guard await model.dialogs.confirm(title: "Remove the Spotify app?",
                                          message: "Connected accounts are disconnected and listening stops syncing. Imported plays, playlists and likes stay.",
                                          confirmLabel: "Remove", danger: true) else { return }
        model.attempt("remove it") {
            try await model.api?.call("DELETE", "/api/spotify/app")
            app = try await model.api?.send("GET", "/api/spotify/app", as: SpotifyApp.self)
            await changed()
        }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
