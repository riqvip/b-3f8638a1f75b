import PhotosUI
import SwiftUI

/// A playlist's Edit details (web `EditDetailsDialog`): cover, name and description.
struct EditPlaylistSheet: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var about = ""
    /// As they were when the sheet opened.
    @State private var wasName = ""
    @State private var wasAbout = ""
    @State private var cover: String?
    @State private var photo: PhotosPickerItem?
    @State private var photoData: Data?
    @State private var removeCover = false
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 16) {
                        Group {
                            if let photoData, let img = UIImage(data: photoData) { Image(uiImage: img).resizable().scaledToFill() }
                            else if !removeCover, let cover { ArtworkView(path: cover, size: 120, shape: .rounded) }
                            else { Image(systemName: "music.note.list").font(.system(size: 40)).foregroundStyle(Theme.text2).frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.surface2) }
                        }
                        .frame(width: 120, height: 120).clipShape(RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 10) {
                            PhotosPicker(selection: $photo, matching: .images) { Label("Choose photo", systemImage: "photo") }
                            if model.library.playlist(id)?.coverUrl != nil || photoData != nil {
                                Button(role: .destructive) { photoData = nil; photo = nil; removeCover = true } label: { Label("Remove photo", systemImage: "trash") }
                            }
                        }
                    }
                }
                Section("Name") { TextField("Add a name", text: $name) }
                Section("Description") { TextField("Add an optional description", text: $about, axis: .vertical).lineLimit(3...8) }
                if let error { Section { Text(error).foregroundStyle(Theme.danger) } }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle("Edit details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : "Save") { Task { await save() } }
                        .disabled(saving || name.trimmingCharacters(in: .whitespaces).isEmpty).buttonStyle(.glassProminent)
                }
            }
        }
        .task {
            let p = model.library.playlist(id)
            fill(p?.name ?? "", p?.description ?? "")
            cover = p?.coverUrl ?? p?.artwork
            // It may have been changed on another device since the library was read.
            if let full = try? await model.api?.playlist(id) {
                if name == wasName && about == wasAbout { fill(full.name, full.description ?? "") }
                if cover == nil { cover = full.artwork }
            }
        }
        .onChange(of: photo) { _, item in Task { photoData = try? await item?.loadTransferable(type: Data.self); if photoData != nil { removeCover = false } } }
        .accessibilityIdentifier("editPlaylist")
    }

    private func fill(_ name: String, _ about: String) {
        (self.name, self.about) = (name, about)
        (wasName, wasAbout) = (name, about)
    }

    /// At most 1,024 pixels: a photo as it comes from the camera can be larger than the server takes.
    nonisolated private static func small(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let side = max(image.size.width, image.size.height) * image.scale
        guard side > 0 else { return nil }
        let share = min(1, 1024 / side)
        let size = CGSize(width: image.size.width * image.scale * share, height: image.size.height * image.scale * share)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.jpegData(compressionQuality: 0.9)
    }

    private func save() async {
        guard let api = model.api else { return }
        saving = true
        defer { saving = false }
        let d = about.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            // Only what was changed: the other one may be newer on the server.
            let title = name.trimmingCharacters(in: .whitespaces)
            var fields: [String: JSONValue] = [:]
            if title != wasName { fields["name"] = .string(title) }
            if d != wasAbout.trimmingCharacters(in: .whitespacesAndNewlines) { fields["description"] = d.isEmpty ? .null : .string(d) }
            if !fields.isEmpty { _ = try await model.edits.run(Edits.editPlaylist(id, fields, name: title)) }
            if let photoData {
                let jpeg = await Task.detached { Self.small(photoData) }.value ?? photoData
                _ = try await api.raw("PUT", "/api/playlists/\(id)/cover", body: jpeg, headers: ["Content-Type": "image/jpeg"])
            } else if removeCover {
                try await api.call("DELETE", "/api/playlists/\(id)/cover")
            }
            model.libraryVersion += 1
            await model.library.refreshTree(api)
            dismiss()
        } catch {
            self.error = "Couldn’t save. \(error.localizedDescription)"
        }
    }
}
