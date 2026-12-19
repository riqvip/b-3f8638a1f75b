import SwiftUI

struct CreateSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var naming: String?
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            row("Playlist", "Build a playlist with songs", "music.note.list") { naming = "playlist" }
            row("Folder", "Organise your playlists", "folder") { naming = "folder" }
        }
        .padding(.horizontal, 20).padding(.top, 28)
        .frame(maxHeight: .infinity, alignment: .top)
        .alert(naming == "folder" ? "New folder" : "New playlist", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: $name)
            Button("Create") { create() }
            Button("Cancel", role: .cancel) { name = "" }
        }
    }

    private func row(_ title: String, _ subtitle: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 16) {
                Image(systemName: symbol).font(.system(size: 22)).frame(width: 52, height: 52)
                    .background(Circle().fill(Theme.surface3))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 17, weight: .semibold))
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.text2)
                }
                Spacer()
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func create() {
        let kind = naming
        let value = name.trimmingCharacters(in: .whitespaces)
        name = ""
        guard !value.isEmpty else { return }
        if kind == "folder" {
            model.perform(Edits.createFolder(name: value), done: "Folder created")
            dismiss()
            return
        }
        model.perform(Edits.createPlaylist(name: value), done: "Playlist created", then: { envelope in
            guard let id = envelope?.entity?["id"]?.stringValue else { return }
            dismiss()
            model.tab = .library
            model.libraryPath.append(Route.playlist(id))
        })
    }
}

struct ProfileSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(model.api?.server.host() ?? "Resonance", systemImage: "server.rack")
                        .foregroundStyle(Theme.text2)
                }
                Section {
                    profileLink("Liked Songs", "heart", .liked)
                    profileLink("Listening history", "clock.arrow.circlepath", .history)
                    profileLink("Stats", "chart.bar.xaxis", .stats)
                    profileLink("Downloads", "arrow.down.circle", .downloads)
                    profileLink("Recently deleted", "trash", .deleted)
                    Button { dismiss(); model.showDevices = true } label: { Label("Devices", systemImage: "hifispeaker.2") }
                    profileLink("Settings and privacy", "gearshape", .settings)
                }
                if !model.edits.pending.isEmpty {
                    Section {
                        Label("\(model.edits.pending.count) changes waiting to sync", systemImage: "icloud.and.arrow.up")
                            .foregroundStyle(Theme.text2)
                    }
                }
                Section {
                    Button(role: .destructive) { Task { dismiss(); await model.signOut() } } label: {
                        Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right").foregroundStyle(.red)
                    }
                }
            }
            .foregroundStyle(Theme.text)
            .navigationTitle("Profile")
            .navigationBarTitleDisplayMode(.inline)
        }
        .accessibilityIdentifier("profile")
    }

    private func profileLink(_ title: String, _ symbol: String, _ route: Route) -> some View {
        Button {
            dismiss()
            Task {
                try? await Task.sleep(for: .milliseconds(250))
                model.open(route)
            }
        } label: { Label(title, systemImage: symbol) }
    }
}

/// The "…" on a playlist page: edit details, queue it, delete it.
struct PlaylistMenuButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let playlist: Playlist
    @State private var editing = false
    @State private var name = ""
    @State private var about = ""
    @State private var confirmDelete = false

    var body: some View {
        Menu {
            if playlist.readOnly != true {
                Button { name = playlist.name; about = playlist.description ?? ""; editing = true } label: {
                    Label("Edit details", systemImage: "pencil")
                }
            }
            Button { model.player.addToQueue(playlist.tracks); model.say("Added to queue") } label: {
                Label("Add to queue", systemImage: "text.append")
            }
            Button(role: .destructive) { confirmDelete = true } label: {
                Label(playlist.readOnly == true ? "Remove from Your Library" : "Delete playlist", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.text2)
                .frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .accessibilityLabel("More options for \(playlist.name)")
        .alert("Edit details", isPresented: $editing) {
            TextField("Name", text: $name)
            TextField("Description", text: $about)
            Button("Save") {
                let n = name.trimmingCharacters(in: .whitespaces)
                guard !n.isEmpty else { return }
                let d = about.trimmingCharacters(in: .whitespacesAndNewlines)
                model.perform(Edits.renamePlaylist(playlist.id, name: n, description: d.isEmpty ? nil : d), done: "Saved")
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete \(playlist.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                model.perform(Edits.deletePlaylist(playlist.id, name: playlist.name), done: "Deleted. It stays in Recently deleted for 30 days.")
                dismiss()
            }
        }
    }
}

/// Long-press actions for Your Library rows: pin, download, rename, delete.
struct LibraryItemMenu: View {
    @Environment(AppModel.self) private var model
    let kind: String
    let id: String?
    let title: String
    let pinned: Bool
    var onRename: (() -> Void)?
    var onDelete: (() -> Void)?

    var body: some View {
        Button {
            model.perform(Edits.pin(kind, id, !pinned, label: "\(pinned ? "Unpinned" : "Pinned") \(title)"), done: pinned ? "Unpinned" : "Pinned")
        } label: {
            Label(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin")
        }
        if ["playlist", "album", "liked"].contains(kind) {
            let wanted = model.downloads.wants(kind, id)
            Button {
                Task {
                    do { model.say(try await model.downloads.toggle(kind, id) ? "Downloading \(title)" : "Removed from this iPhone") }
                    catch { model.say("Couldn't change the download: \(error.localizedDescription)") }
                }
            } label: {
                Label(wanted ? "Remove download" : "Download", systemImage: wanted ? "arrow.down.circle.fill" : "arrow.down.circle")
            }
        }
        if let onRename { Button(action: onRename) { Label("Rename", systemImage: "pencil") } }
        if let onDelete { Button(role: .destructive, action: onDelete) { Label("Delete", systemImage: "trash") } }
    }
}

/// Pick a device to play a song on (Play on…).
