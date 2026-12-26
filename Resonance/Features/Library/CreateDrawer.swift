import SwiftUI

/// The "+" create sheet: Resonance's own create options (Playlist and Folder) as a Spotify-style
/// floating bottom sheet with a drag handle and 46 pt icon circles.
struct CreateDrawer: View {
    @Environment(AppModel.self) private var model
    @State private var naming: String?
    @State private var name = ""
    @State private var dragY: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Capsule()
                .fill(LibraryPalette.handle)
                .frame(width: 36, height: 4)
                .frame(maxWidth: .infinity)
                .padding(.top, 10)
            VStack(spacing: 0) {
                row("Playlist", "Create a playlist with songs", "music.note.list") { naming = "playlist" }
                row("Folder", "Organize your playlists", "folder") { naming = "folder" }
            }
            .padding(.top, 10)
            .padding(.bottom, 24)
        }
        .background(RoundedRectangle(cornerRadius: 36, style: .continuous).fill(Theme.surface2))
        .offset(y: dragY)
        .gesture(dismissDrag)
        .alert(naming == "folder" ? "New folder" : "New playlist", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: $name)
            Button("Create") { create() }
            Button("Cancel", role: .cancel) { name = "" }
        }
        .accessibilityIdentifier("create")
    }

    private func row(_ title: String, _ subtitle: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 21, weight: .regular)).foregroundStyle(Theme.text)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(LibraryPalette.iconCircle))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.text2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(height: 69)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title). \(subtitle)")
    }

    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                dragY = max(0, value.translation.height)
            }
            .onEnded { value in
                if value.translation.height > 80 || value.predictedEndTranslation.height > 180 {
                    Haptics.selection()
                    model.showCreate = false
                    dragY = 0
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { dragY = 0 }
                }
            }
    }

    private func create() {
        let kind = naming
        let value = name.trimmingCharacters(in: .whitespaces)
        name = ""
        guard !value.isEmpty else { return }
        if kind == "folder" {
            model.perform(Edits.createFolder(name: value), done: "Folder created")
            model.showCreate = false
            return
        }
        model.perform(Edits.createPlaylist(name: value), done: "Playlist created", then: { envelope in
            // Without a connection it is made later: closed all the same, so it isn't made twice.
            model.showCreate = false
            guard let id = envelope?.entity?["id"]?.stringValue else { return }
            model.tab = .library
            model.libraryPath.append(Route.playlist(id))
        })
    }
}
