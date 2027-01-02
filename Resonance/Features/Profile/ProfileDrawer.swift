import SwiftUI

/// The profile menu that slides in from the left, Spotify-style: the server's card at the top,
/// Resonance's own destinations as icon rows, and Sign out as a white pill. Keeps the profile
/// sheet's behaviour and routes; only the presentation and look are new.
struct ProfileDrawer: View {
    @Environment(AppModel.self) private var model
    @State private var dragX: CGFloat = 0
    @State private var sideways: Bool?
    @GestureState private var dragging = false

    var body: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        header
                            .padding(.horizontal, 8)
                            .padding(.top, 20)
                        menu
                            .padding(.top, 8)
                        if !model.edits.pending.isEmpty { pending }
                        signOut
                            .frame(maxWidth: .infinity)
                            .padding(.top, 32)
                            .padding(.bottom, 32)
                    }
                }
                .scrollIndicators(.hidden)
                .scrollDisabled(sideways == true)
            }
            .frame(width: geo.size.width * 0.9, alignment: .leading)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(LibraryPalette.panel.ignoresSafeArea())
            .offset(x: dragX)
            .contentShape(Rectangle())
            .simultaneousGesture(dismissGesture)
            .onChange(of: dragging) { _, now in if !now { dragOver() } }
            .accessibilityIdentifier("profile")
        }
    }

    private var serverName: String { model.api?.server.host() ?? "Resonance" }

    private var header: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(LibraryPalette.iconCircle)
                .frame(width: 48, height: 48)
                .overlay { LivingMark().frame(width: 44, height: 44) }
            VStack(alignment: .leading, spacing: 2) {
                Text("Resonance").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(serverName).font(.system(size: 13)).foregroundStyle(Theme.text2).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(LibraryPalette.card))
    }

    private var menu: some View {
        VStack(spacing: 0) {
            mainPlaylist
            drawerButton("Listening history", "clock.arrow.circlepath") { open(.history) }
            drawerButton("Stats", "chart.xyaxis.line") { open(.stats) }
            drawerButton("Downloads", "arrow.down.circle") { open(.downloads) }
            drawerButton("Recently deleted", "trash") { open(.deleted) }
            Button {
                Haptics.tap()
                model.showProfile = false
                Task {
                    try? await Task.sleep(for: .milliseconds(220))
                    model.showDevices = true
                }
            } label: {
                drawerLabel("Devices", "hifispeaker.2")
            }
            .buttonStyle(.holdable)
            drawerButton("Settings and privacy", "gearshape") { open(.settings) }
        }
    }

    /// The playlist the save button adds to; Liked Songs when it saves there.
    @ViewBuilder private var mainPlaylist: some View {
        if let chosen = model.library.chosenSave {
            Button {
                Haptics.tap()
                open(.playlist(chosen.id))
            } label: {
                HStack(spacing: 12) {
                    ArtworkView(path: model.library.playlist(chosen.id)?.artwork, size: 26, shape: .rounded, symbol: "music.note.list")
                    Text(chosen.name).font(.system(size: 16, weight: .regular)).foregroundStyle(Theme.text).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .frame(height: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.holdable)
            .accessibilityIdentifier("drawerMainPlaylist")
        } else {
            drawerButton("Liked Songs", "heart") { open(.liked) }
        }
    }

    private func drawerButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            drawerLabel(title, symbol)
        }
        .buttonStyle(.holdable)
    }

    private func drawerLabel(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(Theme.text)
                .frame(width: 26, height: 26)
            Text(title).font(.system(size: 16, weight: .regular)).foregroundStyle(Theme.text)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .contentShape(Rectangle())
    }

    private var pending: some View {
        HStack(spacing: 12) {
            Image(systemName: "icloud.and.arrow.up")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(Theme.text2)
                .frame(width: 26, height: 26)
            Text("\(model.edits.pending.count) changes waiting to sync")
                .font(.system(size: 13))
                .foregroundStyle(Theme.text2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
    }

    private var signOut: some View {
        Button {
            Haptics.tap()
            model.showProfile = false
            Task {
                try? await Task.sleep(for: .milliseconds(220))
                await model.askToSignOut()
            }
        } label: {
            Text("Sign out")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.bg)
                .padding(.horizontal, 18)
                .frame(height: 32)
                .background(Capsule().fill(Theme.text))
        }
        .buttonStyle(.holdable)
    }

    private func open(_ route: Route) {
        model.showProfile = false
        Task {
            try? await Task.sleep(for: .milliseconds(220))
            model.open(route)
        }
    }

    /// It came from the left and goes back there: it follows the finger to the left only. The rows
    /// are `.holdable` buttons, so a drag that starts on one doesn't open it.
    private var dismissGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($dragging) { _, dragging, _ in dragging = true }
            .onChanged { value in
                // Decided once, by how it starts: a scroll never moves the menu, and the other way round.
                if sideways == nil { sideways = abs(value.translation.width) > abs(value.translation.height) }
                if sideways == true { dragX = min(0, value.translation.width) }
            }
            .onEnded { value in
                guard sideways == true, value.translation.width < -90 || value.predictedEndTranslation.width < -200 else { return }
                Haptics.selection()
                // From where the finger let go; the next one starts anew.
                model.showProfile = false
            }
    }

    /// Runs after every drag, also one that iOS took away: the menu never stays halfway.
    private func dragOver() {
        sideways = nil
        guard model.showProfile, dragX != 0 else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { dragX = 0 }
    }
}
