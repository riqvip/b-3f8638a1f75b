import Foundation

/// One change to the library, kept until the server has it. Edits made offline wait here in
/// order and replay on reconnect with the time they were made (`acted_at`) and a retry-safe ID
/// (`client_op_id`), so the latest change wins on every device and a retry never doubles up.
nonisolated struct Edit: Codable, Sendable, Identifiable, Hashable {
    enum Acted: String, Codable, Sendable { case body, query, none }

    var id: String = UUIDv7.make()
    var method: String
    var path: String
    var body: [String: JSONValue]?
    var acted: Acted = .body
    /// Whether the route takes `client_op_id` (only some do, and bodies are strict).
    var opId = false
    var actedAt: String = Format.now()
    /// What the edit does, for notes ("Liked “Song”").
    var label: String
    /// Set when it had to wait: when the server was last reachable before that.
    var lastOnline: String?
    /// Songs an add-to-playlist carries, so the playlist shows them before it syncs.
    var tracks: [Track]?

    /// The same change made again now (a "use mine instead").
    func again() -> Edit {
        var e = self
        e.id = UUIDv7.make()
        e.actedAt = Format.now()
        e.lastOnline = nil
        return e
    }
}

/// The answer to any edit that carried `acted_at` (docs/api.md §9).
nonisolated struct ActedEnvelope: Decodable, Sendable {
    struct Kept: Decodable, Sendable {
        var entityKind: String
        var entityId: String
        var field: String
        var actedAt: String?
        var deviceId: String?
        var value: JSONValue
    }
    struct Replaced: Decodable, Sendable {
        var entityKind: String
        var entityId: String
        var field: String
        var previousActedAt: String?
        var previousDeviceId: String?
        var previousValue: JSONValue
    }
    var actedAt: String
    var appliedFields: [String]
    var keptFields: [Kept]
    var replacedFields: [Replaced]
    var deleted: Bool
    var revived: Bool
    var entity: JSONValue?
}

/// Something a replayed edit did that the owner should know about, with a way to undo it.
struct SyncNote: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var detail: String
    var fix: Edit?
    var fixLabel: String = "Use this instead"
}

@Observable
final class EditLog {
    private(set) var pending: [Edit] = []
    var notes: [SyncNote] = []
    /// Edits that synced in the last replay, for a short "synced" line.
    private(set) var lastSynced = 0
    private(set) var replaying = false

    @ObservationIgnored var api: API?
    /// This phone's device ID (from the devices socket), to tell its own changes from others'.
    @ObservationIgnored var myDevice: () -> String? = { nil }
    @ObservationIgnored var deviceName: (String?) -> String = { _ in "another device" }
    /// Runs after a replay changed something, so screens reload.
    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored private let file: URL

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        file = dir.appendingPathComponent("pending-edits.json")
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([Edit].self, from: data) { pending = saved }
    }

    enum Outcome {
        case sent(ActedEnvelope?)
        /// Offline: kept, and sent when the server is back.
        case queued

        var queued: Bool { if case .queued = self { true } else { false } }
        var envelope: ActedEnvelope? { if case .sent(let e) = self { e } else { nil } }
    }

    /// Sends an edit now, or keeps it for later when offline. Edits queue behind earlier
    /// offline ones so they reach the server in the order they were made.
    @discardableResult
    func run(_ edit: Edit) async throws -> Outcome {
        guard let api else { throw APIError.offline }
        if api.demo != nil { return .sent(nil) }
        if !pending.isEmpty {
            keep(edit)
            Task { await replay() }
            return .queued
        }
        do {
            return .sent(try await send(edit, api))
        } catch let error as APIError where error.code == "offline" {
            keep(edit)
            return .queued
        }
    }

    private func keep(_ edit: Edit) {
        var e = edit
        e.lastOnline = Connectivity.shared.lastOnline.map { Format.iso.string(from: $0) }
        pending.append(e)
        persist()
    }

    func replay() async {
        guard !replaying, let api, api.demo == nil, !pending.isEmpty else { return }
        replaying = true
        defer { replaying = false }
        var synced = 0
        while let edit = pending.first {
            do {
                let envelope = try await send(edit, api)
                pending.removeFirst()
                persist()
                synced += 1
                if let envelope { note(edit, envelope) }
            } catch let error as APIError where error.code == "offline" {
                break
            } catch let error as APIError where (400..<500).contains(error.status) && ![401, 408, 429].contains(error.status) {
                // The server will never take this one (the playlist is gone, the song is
                // already there…): drop it and say so.
                pending.removeFirst()
                persist()
                if error.code != "duplicate" {
                    notes.append(SyncNote(title: "Couldn't sync: \(edit.label)", detail: error.message, fix: nil))
                }
            } catch {
                break
            }
        }
        lastSynced = synced
        if synced > 0 { changed() }
    }

    /// Songs added to a playlist offline that haven't synced yet.
    func pendingAdds(_ playlistId: String) -> [Track] {
        pending.filter { $0.method == "POST" && $0.path == "/api/playlists/\(playlistId)/items" }.flatMap { $0.tracks ?? [] }
    }

    /// Playlist items removed offline that haven't synced yet.
    func pendingRemovals(_ playlistId: String) -> Set<String> {
        Set(pending.filter { $0.path == "/api/playlists/\(playlistId)/items/remove" }
            .flatMap { $0.body?["item_ids"]?.arrayValue?.compactMap(\.stringValue) ?? [] })
    }

    func discard(_ note: SyncNote) { notes.removeAll { $0.id == note.id } }

    func apply(_ note: SyncNote) async {
        guard let fix = note.fix else { return discard(note) }
        discard(note)
        _ = try? await run(fix)
        changed()
    }

    private func send(_ edit: Edit, _ api: API) async throws -> ActedEnvelope? {
        var body = edit.body
        var path = edit.path
        switch edit.acted {
        case .body:
            body = (body ?? [:]).merging(["acted_at": .string(edit.actedAt)]) { a, _ in a }
        case .query:
            path += (path.contains("?") ? "&" : "?") + "acted_at=" + edit.actedAt.queryEscaped
        case .none:
            break
        }
        if edit.opId { body?["client_op_id"] = .string(edit.id) }
        let data = try body.map { try JSONEncoder().encode($0) }
        let (answer, http) = try await api.raw(edit.method, path, body: data)
        guard edit.acted != .none, http.statusCode != 204, !answer.isEmpty else { return nil }
        return try? api.decode(ActedEnvelope.self, answer, path)
    }

    /// Notes for a replayed edit: when it lost to a newer change from another device, and when
    /// it overwrote a change another device made while this phone was offline.
    private func note(_ edit: Edit, _ e: ActedEnvelope) {
        guard edit.lastOnline != nil else { return }
        let me = myDevice()
        for kept in e.keptFields {
            notes.append(SyncNote(
                title: "Not changed: \(edit.label)",
                detail: "\(deviceName(kept.deviceId)) changed \(Self.fieldName(kept.field)) to \(kept.value.display) later.",
                fix: edit.again(), fixLabel: "Use mine instead"))
        }
        let since = edit.lastOnline.flatMap { Format.iso.date(from: $0) } ?? .distantPast
        for r in e.replacedFields where r.previousDeviceId != me {
            guard let at = r.previousActedAt.flatMap(Self.date), at > since else { continue }
            notes.append(SyncNote(
                title: "Replaced: \(edit.label)",
                detail: "\(deviceName(r.previousDeviceId)) had set \(Self.fieldName(r.field)) to \(r.previousValue.display).",
                fix: Self.revert(r), fixLabel: "Use theirs instead"))
        }
    }

    static func date(_ s: String) -> Date? {
        Format.iso.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }

    static func fieldName(_ field: String) -> String {
        switch field {
        case "liked": "the like"
        case "item_order": "the order"
        case "items": "the songs"
        case "folder_id", "parent_id": "the folder"
        case "deleted": "whether it's deleted"
        default: field.hasPrefix("item:") ? "a song" : field.replacingOccurrences(of: "_", with: " ")
        }
    }

    /// The edit that puts back what a replay replaced, where the app knows how.
    static func revert(_ r: ActedEnvelope.Replaced) -> Edit? {
        switch (r.entityKind, r.field) {
        case ("playlist", "name"), ("playlist", "description"):
            return Edit(method: "PATCH", path: "/api/playlists/\(r.entityId)", body: [r.field: r.previousValue], label: "Put back the playlist's \(r.field)")
        case ("folder", "name"):
            return Edit(method: "PATCH", path: "/api/folders/\(r.entityId)", body: ["name": r.previousValue], label: "Put back the folder's name")
        case (let kind, "liked") where ["track", "album", "artist"].contains(kind):
            let liked = r.previousValue.boolValue ?? false
            return Edits.like(kind, r.entityId, liked, label: liked ? "Liked it again" : "Unliked it again")
        default:
            return nil
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(pending) { try? data.write(to: file, options: .atomic) }
    }
}

/// The library edits the app makes, each as an `Edit` for the log.
enum Edits {
    static func like(_ kind: String, _ id: String, _ liked: Bool, label: String) -> Edit {
        liked
            ? Edit(method: "PUT", path: "/api/likes/\(kind)/\(id)", body: [:], label: label)
            : Edit(method: "DELETE", path: "/api/likes/\(kind)/\(id)", acted: .query, label: label)
    }

    static func addToPlaylist(_ id: String, tracks: [Track], label: String, allowDuplicates: Bool = false) -> Edit {
        var body: [String: JSONValue] = ["track_ids": .array(tracks.map { .string($0.id) })]
        if allowDuplicates { body["allow_duplicates"] = .bool(true) }
        var e = Edit(method: "POST", path: "/api/playlists/\(id)/items", body: body, opId: true, label: label)
        e.tracks = tracks
        return e
    }

    static func removeFromPlaylist(_ id: String, itemIds: [String], label: String) -> Edit {
        Edit(method: "POST", path: "/api/playlists/\(id)/items/remove", body: ["item_ids": .array(itemIds.map(JSONValue.string))], opId: true, label: label)
    }

    static func moveInPlaylist(_ id: String, itemIds: [String], before: String?, label: String) -> Edit {
        Edit(method: "POST", path: "/api/playlists/\(id)/items/move",
             body: ["item_ids": .array(itemIds.map(JSONValue.string)), "before_item_id": before.map(JSONValue.string) ?? .null],
             opId: true, label: label)
    }

    static func createPlaylist(name: String, trackIds: [String] = [], folderId: String? = nil) -> Edit {
        var body: [String: JSONValue] = ["name": .string(name)]
        if !trackIds.isEmpty { body["track_ids"] = .array(trackIds.map(JSONValue.string)) }
        if let folderId { body["folder_id"] = .string(folderId) }
        return Edit(method: "POST", path: "/api/playlists", body: body, opId: true, label: "Created “\(name)”")
    }

    static func createFolder(name: String, parentId: String? = nil) -> Edit {
        var body: [String: JSONValue] = ["name": .string(name)]
        if let parentId { body["parent_id"] = .string(parentId) }
        return Edit(method: "POST", path: "/api/folders", body: body, opId: true, label: "Created folder “\(name)”")
    }

    static func renamePlaylist(_ id: String, name: String, description: String?) -> Edit {
        Edit(method: "PATCH", path: "/api/playlists/\(id)",
             body: ["name": .string(name), "description": description.map(JSONValue.string) ?? .null],
             label: "Renamed a playlist to “\(name)”")
    }

    static func deletePlaylist(_ id: String, name: String) -> Edit {
        Edit(method: "DELETE", path: "/api/playlists/\(id)", acted: .query, label: "Deleted “\(name)”")
    }

    static func renameFolder(_ id: String, name: String) -> Edit {
        Edit(method: "PATCH", path: "/api/folders/\(id)", body: ["name": .string(name)], label: "Renamed a folder to “\(name)”")
    }

    static func deleteFolder(_ id: String, name: String) -> Edit {
        Edit(method: "DELETE", path: "/api/folders/\(id)", acted: .query, label: "Deleted folder “\(name)”")
    }

    static func pin(_ kind: String, _ id: String?, _ pinned: Bool, label: String) -> Edit {
        Edit(method: "POST", path: "/api/library/pins",
             body: ["kind": .string(kind), "id": id.map(JSONValue.string) ?? .null, "pinned": .bool(pinned)],
             acted: .none, label: label)
    }

    static func move(kind: String, id: String, parentId: String?, beforeId: String?, label: String) -> Edit {
        Edit(method: "POST", path: "/api/library/move",
             body: ["kind": .string(kind), "id": .string(id), "parent_id": parentId.map(JSONValue.string) ?? .null, "before_id": beforeId.map(JSONValue.string) ?? .null],
             label: label)
    }
}
