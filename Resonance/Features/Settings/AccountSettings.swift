import SwiftUI

nonisolated struct SessionView: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var deviceName: String
    var userAgent: String
    var createdAt: String
    var lastSeenAt: String
    var current: Bool
    /// What the app said last: "1.6.0" on the PC, the build on the iPhone. Browsers have none.
    var appVersion: String?

    /// " · Build 171"
    var versionText: String { appVersion.map { $0.contains(".") ? " · \($0)" : " · Build \($0)" } ?? "" }
}
nonisolated struct Sessions: Codable, Hashable, Sendable { var sessions: [SessionView] }

/// Settings → Account → Sign-ins and password: every signed-in browser and app, and the password.
struct SignInsPage: View {
    @Environment(AppModel.self) private var model
    @State private var sessions: [SessionView]?
    @State private var error: Error?
    @State private var changing = false
    @State private var current = ""
    @State private var next = ""

    var body: some View {
        List {
            Section {
                if let sessions {
                    ForEach(sessions) { row($0) }
                } else if let error {
                    ErrorView(error: error) { await load() }
                } else { ProgressView() }
            } header: { Text("Signed in") } footer: { Text("Sign out any you don’t recognize.") }
            Section {
                Button("Change password") { changing = true }
            } header: { Text("Password") } footer: { Text("Changing it signs out every other device.") }
        }
        .navigationTitle("Sign-ins")
        .task { await load() }
        .refreshable { await load() }
        .alert("Change password", isPresented: $changing) {
            SecureField("Current password", text: $current)
            SecureField("New password (12 characters or more)", text: $next)
            Button("Change") { change() }
            Button("Cancel", role: .cancel) { (current, next) = ("", "") }
        }
    }

    private func row(_ s: SessionView) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(s.deviceName)
                Text((s.current ? "This iPhone" : "Last active \(Format.relative(s.lastSeenAt))") + s.versionText).font(.footnote).foregroundStyle(Theme.text2)
            }
            Spacer(minLength: 0)
            if !s.current {
                Button("Sign out") { Task { await revoke(s) } }.buttonStyle(.glass).controlSize(.small)
            }
        }
    }

    private func load() async {
        do { sessions = try await model.api?.send("GET", "/api/sessions", as: Sessions.self).sessions; error = nil }
        catch is CancellationError {} catch { if sessions == nil { self.error = error } }
    }

    private func revoke(_ s: SessionView) async {
        guard await model.dialogs.confirm(title: "Sign out \(s.deviceName)?", confirmLabel: "Sign out", danger: true) else { return }
        model.attempt("sign it out") {
            try await model.api?.call("DELETE", "/api/sessions/\(s.id)")
            sessions?.removeAll { $0.id == s.id }
            model.say("Signed out \(s.deviceName)")
        }
    }

    private func change() {
        struct Body: Encodable { let currentPassword: String; let newPassword: String }
        let body = Body(currentPassword: current, newPassword: next)
        (current, next) = ("", "")
        guard body.newPassword.count >= 12 else { return model.say("Use at least 12 characters for the new password.") }
        Task {
            do {
                try await model.api?.call("POST", "/api/auth/password", body: body)
                model.say("Password changed. Other devices were signed out.")
                await load()
            } catch {
                let why = switch (error as? APIError)?.code {
                case "invalid_credentials": "Your current password isn’t right."
                case "weak_password": "Use at least 12 characters for the new password."
                case "rate_limited": "Too many attempts. Try again later."
                default: "The password couldn’t be changed. Please try again."
                }
                model.say(why)
            }
        }
    }
}
