import AuthenticationServices
import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var model
    /// The server ended this phone's sign-in: same server, and everything on the phone stays.
    var again = false
    @State private var server = UserDefaults.standard.string(forKey: "server").flatMap { URL(string: $0)?.host() } ?? ""
    @State private var password = ""
    @State private var checked: (url: URL, status: AuthStatus)?
    @State private var busy = false
    @State private var error: String?
    @State private var webAuth = WebAuth()
    @FocusState private var focus: Field?

    enum Field { case server, password }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                ResonanceMark().frame(width: 84, height: 84).padding(.top, 70)
                Text("Resonance").font(.system(size: 32, weight: .bold))
                Text(again ? "Your sign-in on this iPhone has ended. Sign in again to go on. Your downloads and everything waiting to sync are still here."
                     : "Sign in to your server")
                    .font(.callout).foregroundStyle(Theme.text2).multilineTextAlignment(.center)

                VStack(spacing: 12) {
                    TextField("music.example.com", text: $server)
                        .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focus, equals: .server)
                        .submitLabel(.next)
                        .onSubmit { Task { await check() } }
                        .padding(14).background(RoundedRectangle(cornerRadius: 10).fill(Theme.surface2))
                        .accessibilityIdentifier("serverField")
                        .disabled(again)
                        .onChange(of: server) { checked = nil; error = nil }

                    if checked != nil {
                        SecureField("Password", text: $password)
                            .textContentType(.password)
                            .focused($focus, equals: .password)
                            .submitLabel(.go)
                            .onSubmit { Task { await signIn() } }
                            .padding(14).background(RoundedRectangle(cornerRadius: 10).fill(Theme.surface2))
                            .accessibilityIdentifier("passwordField")
                    }
                }

                if let error {
                    Text(error).font(.footnote).foregroundStyle(Theme.danger).multilineTextAlignment(.center)
                }

                if let checked {
                    Button { Task { await signIn() } } label: {
                        Text("Sign in").font(.headline).frame(maxWidth: .infinity).frame(height: 30)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(password.isEmpty || busy)
                    if checked.status.passkeyLoginAvailable {
                        Button { Task { await passkey(checked.url) } } label: {
                            Label("Sign in with a passkey", systemImage: "person.badge.key").frame(maxWidth: .infinity).frame(height: 30)
                        }
                        .buttonStyle(.glass)
                        .disabled(busy)
                    }
                } else {
                    Button { Task { await check() } } label: {
                        Text("Continue").font(.headline).frame(maxWidth: .infinity).frame(height: 30)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(server.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                    .accessibilityIdentifier("continueButton")
                }
                if again {
                    Button("Not now") { model.signInAgainLater() }
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text2)
                }
                if busy { ProgressView() }
            }
            .padding(.horizontal, 28)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(TintBackground(color: Color(hex: "#ff3b4e").opacity(0.5), height: 380))
        .onAppear { focus = server.isEmpty ? .server : nil }
        .task { if again { await check() } }
    }

    private var serverURL: URL? {
        var text = server.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), url.host() != nil else { return nil }
        return url
    }

    private func check() async {
        guard let url = serverURL else { error = "That doesn't look like a server address."; return }
        busy = true
        defer { busy = false }
        do {
            let status = try await API(server: url, token: nil).status()
            if status.setupRequired { error = "Finish setting up this server in a browser first."; return }
            checked = (url, status)
            error = nil
            focus = .password
        } catch {
            self.error = "Couldn't reach \(url.host() ?? "the server"): \(error.localizedDescription)"
        }
    }

    private func signIn() async {
        guard let checked, !password.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            let token = try await API(server: checked.url, token: nil).login(password: password)
            Haptics.success()
            model.didSignIn(server: checked.url, token: token)
        } catch let e as APIError where e.code == "invalid_credentials" {
            error = "Wrong password."
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Passkeys run in the web sign-in page (a free Apple ID can't use them natively); the page
    /// hands back a one-time code that becomes this app's own session.
    private func passkey(_ url: URL) async {
        busy = true
        defer { busy = false }
        do {
            let callback = try await webAuth.start(url.appending(path: "app-signin"))
            guard let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "code" })?.value else {
                error = "The sign-in page didn't send a code back."
                return
            }
            let token = try await API(server: url, token: nil).redeem(code: code)
            Haptics.success()
            model.didSignIn(server: url, token: token)
        } catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Runs the web sign-in sheet and waits for the `resonance://` callback.
@MainActor
final class WebAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func start(_ url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callback: .customScheme("resonance")) { callback, error in
                if let callback { continuation.resume(returning: callback) }
                else { continuation.resume(throwing: error ?? APIError(status: 0, code: "cancelled", message: "Sign-in was cancelled.")) }
            }
            session.presentationContextProvider = self
            // Shares Safari's cookies, so an existing web sign-in carries over without a second passkey.
            session.prefersEphemeralWebBrowserSession = false
            self.session = session
            session.start()
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
        }
    }
}

/// The logo from web/static/favicon.svg, drawn natively.
struct ResonanceMark: View {
    /// Degrees the rings have turned, and how far the dot has swelled (0 to 1): see `LivingMark`.
    var inner = 0.0
    var outer = 0.0
    var pulse = 0.0
    /// The app's own red; the side menu uses your accent, as the web's logo does.
    var color = Color(hex: "#ff3b4e")

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height) / 100
            ZStack {
                Circle().trim(from: 0, to: 0.8).stroke(color.opacity(0.45), style: StrokeStyle(lineWidth: 9 * s, lineCap: .round))
                    .frame(width: 72 * s, height: 72 * s).rotationEffect(.degrees(240 + outer))
                Circle().trim(from: 0, to: 0.8).stroke(color, style: StrokeStyle(lineWidth: 9 * s, lineCap: .round))
                    .frame(width: 44 * s, height: 44 * s).rotationEffect(.degrees(-70 + inner))
                Circle().fill(color).frame(width: 22 * s, height: 22 * s)
                    .scaleEffect(1 + 0.3 * pulse)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityHidden(true)
    }
}
