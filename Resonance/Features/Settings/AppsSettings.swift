import SwiftUI

/// Settings → Apps: the newest Windows app and iPhone build on the server, and the link that
/// siboot (or SideStore) finds new iPhone builds with (web `AppsSettings.svelte`).
struct AppsSettingsPage: View {
    @Environment(AppModel.self) private var model
    @State private var apps: Apps?
    @State private var error: Error?
    @State private var renewing = false

    nonisolated struct Build: Codable, Hashable, Sendable {
        var version: String
        var build: String?
        var date: String
        var bytes: Int
        var file: String
        /// The newest build that was a security fix (server 1.5.0).
        var security: String?
    }
    nonisolated struct Apps: Codable, Hashable, Sendable { var windows: Build?; var ios: Build?; var sidestoreUrl: String }

    var body: some View {
        Form {
            if let apps {
                Section {
                    SettingLabel("Resonance for iPhone", apps.ios.map(line) ?? "No build on the server yet.")
                    LabeledContent("On this iPhone", value: Self.installed)
                } footer: { Text("New builds show up in siboot (in a-Shell) under Tools, Sources, with the update link below. Installing one goes over the app you have and keeps your downloads.") }
                Section {
                    SettingLabel("Resonance for Windows", apps.windows.map(line) ?? "No build on the server yet.")
                } footer: { Text("Get it on the PC under Settings → Apps. After that it updates itself.") }
                Section {
                    Text(apps.sidestoreUrl.replacingOccurrences(of: "[^/]{12}$", with: "••••••••••••", options: .regularExpression))
                        .font(.system(size: 13, design: .monospaced)).foregroundStyle(Theme.text2)
                    Button("Copy link") { UIPasteboard.general.string = apps.sidestoreUrl; model.say("Update link copied") }
                    Button("Make a new link", role: .destructive) { Task { await renew() } }.disabled(renewing)
                } header: { Text("Update link") } footer: {
                    Text("Add this link once in siboot: Tools, Sources. SideStore takes it too. It works without signing in, so keep it to yourself; a new link stops the old one.")
                }
            } else if let error {
                ErrorView(error: error) { await load() }
            } else { ProgressView() }
        }
        .navigationTitle("Apps")
        .task { await load() }
    }

    private func line(_ b: Build) -> String {
        let day = EditLog.date(b.date)?.formatted(date: .abbreviated, time: .omitted) ?? b.date
        return "Version \(b.version)\(b.build.map { " (build \($0))" } ?? "") · \(day) · \(StorageSize.text(b.bytes))"
    }

    private static var installed: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        return "\(version) (build \(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    private func load() async {
        do { apps = try await model.api?.send("GET", "/api/apps", as: Apps.self); error = nil }
        catch is CancellationError {} catch { if apps == nil { self.error = error } }
    }

    private func renew() async {
        guard await model.dialogs.confirm(title: "Make a new update link?",
                                          message: "The old link stops working at once. siboot on your phone needs the new one added again.",
                                          confirmLabel: "Make new link", danger: true) else { return }
        renewing = true
        defer { renewing = false }
        do {
            apps = try await model.api?.send("POST", "/api/apps/sidestore/key", as: Apps.self)
            model.say("New update link made")
        } catch { model.say("Couldn’t make a new link. Please try again.") }
    }
}
