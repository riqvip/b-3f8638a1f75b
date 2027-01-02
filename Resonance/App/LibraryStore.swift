import SwiftUI

nonisolated struct Membership: Codable, Hashable, Sendable {
    var playlistId: String
    var itemId: String
}

nonisolated struct SaveTarget: Codable, Hashable, Sendable {
    /// "liked", "playlist" or "none".
    var target: String
    var playlistId: String?
}

nonisolated struct TasteIds: Codable, Sendable {
    var songs: [String]
    var albums: [String]
    var artists: [String]
    var playlists: [String]
}

nonisolated struct ShareLink: Codable, Hashable, Sendable {
    var service: String
    var url: String
}

nonisolated struct ShareLinks: Codable, Sendable {
    var links: [ShareLink]
}

/// What the web keeps in `library.svelte.ts`, `save-target`, `taste` and `share`: the playlists,
/// which playlists each song is in, the save button's target, the taste profile's exclusions
/// and the share services. Menus read it synchronously, as the web's do.
@Observable
final class LibraryStore {
    var tree: LibraryTree?
    var albums: [LikedAlbum] = []
    var artists: [LikedArtist] = []
    var memberships: [String: [Membership]] = [:]
    var saveTarget: SaveTarget
    /// The save playlist's name as last seen, so menus say "Save to <3" before the library loads.
    var saveTargetName: String?
    var saveTargetLoaded = false
    var taste: [String: Set<String>] = ["song": [], "album": [], "artist": [], "playlist": []]
    var shareServices = ["youtube_music", "youtube", "spotify", "songlink"]
    @ObservationIgnored private var shareKnown: [String: [ShareLink]] = [:]
    var revision = 0

    init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: "saveTarget"), let t = try? JSONDecoder().decode(SaveTarget.self, from: data) {
            saveTarget = t
            saveTargetName = d.string(forKey: "saveTargetName")
        } else {
            saveTarget = SaveTarget(target: "liked")
        }
    }

    var saveTargetKnown: Bool { saveTargetLoaded || UserDefaults.standard.data(forKey: "saveTarget") != nil }

    var playlists: [PlaylistSummary] {
        tree?.nodes.items.compactMap { if case .playlist(let p) = $0 { p } else { nil } } ?? []
    }

    var folders: [Folder] {
        tree?.nodes.items.compactMap { if case .folder(let f) = $0 { f } else { nil } } ?? []
    }

    func playlist(_ id: String?) -> PlaylistSummary? {
        guard let id else { return nil }
        return playlists.first { $0.id == id }
    }

    func playlistsWith(_ trackId: String?) -> [String] {
        guard let trackId else { return [] }
        return (memberships[trackId] ?? []).map(\.playlistId)
    }

    func isPinned(_ kind: String, _ id: String?) -> Bool {
        tree?.pins.contains { $0.kind == kind && $0.id == id } ?? false
    }

    func excluded(_ kind: String, _ id: String?) -> Bool {
        guard let id else { return false }
        return taste[kind]?.contains(id) ?? false
    }

    /// The save button's own playlist, by id and (remembered) name.
    var chosenSave: (id: String, name: String)? {
        guard saveTarget.target == "playlist", let id = saveTarget.playlistId else { return nil }
        if let p = playlist(id) {
            if saveTargetName != p.name { rememberName(p.name) }
            return (id, p.name)
        }
        return saveTargetName.map { (id, $0) }
    }

    private func rememberName(_ name: String) {
        // Called while a menu is being built: stored outside the observed render.
        DispatchQueue.main.async { [weak self] in
            self?.saveTargetName = name
            UserDefaults.standard.set(name, forKey: "saveTargetName")
        }
    }

    // MARK: Loading

    func refresh(_ api: API) async {
        async let tree = try? api.library()
        async let members = try? api.sendOffMain("GET", "/api/library/memberships", as: MembershipList.self)
        async let target = try? api.send("GET", "/api/settings/save", as: SaveTarget.self)
        async let excl = try? api.send("GET", "/api/taste/exclusions/ids", as: TasteIds.self)
        async let share = try? api.send("GET", "/api/settings/share", as: ShareSettings.self)
        async let al = try? api.likedAlbums()
        async let ar = try? api.likedArtists()
        // Only what changed: everything that shows the library is drawn again for it.
        if let t = await tree, t != self.tree { self.tree = t }
        if let a = await al, a != albums { albums = a }
        if let a = await ar, a != artists { artists = a }
        if let m = await members, await Self.differ(m.tracks, memberships) { memberships = m.tracks }
        if let t = await target {
            saveTarget = t
            saveTargetLoaded = true
            if let data = try? JSONEncoder().encode(t) { UserDefaults.standard.set(data, forKey: "saveTarget") }
        }
        if let e = await excl {
            taste = ["song": Set(e.songs), "album": Set(e.albums), "artist": Set(e.artists), "playlist": Set(e.playlists)]
        }
        if let s = await share { shareServices = s.services }
        revision += 1
    }

    func refreshTree(_ api: API) async {
        if let t = try? await api.library(), t != tree { tree = t }
        if let m = try? await api.sendOffMain("GET", "/api/library/memberships", as: MembershipList.self),
           await Self.differ(m.tracks, memberships) { memberships = m.tracks }
        revision += 1
    }

    /// Thousands of songs: compared away from the main thread.
    @concurrent nonisolated private static func differ(_ a: [String: [Membership]], _ b: [String: [Membership]]) async -> Bool { a != b }

    func applySaveTarget(_ next: SaveTarget) {
        saveTarget = next
        saveTargetLoaded = true
        if let data = try? JSONEncoder().encode(next) { UserDefaults.standard.set(data, forKey: "saveTarget") }
    }

    func setSaveTarget(_ api: API, _ next: SaveTarget) async throws {
        let before = saveTarget
        saveTarget = next
        do {
            saveTarget = try await api.send("PUT", "/api/settings/save", body: next, as: SaveTarget.self)
            if let data = try? JSONEncoder().encode(saveTarget) { UserDefaults.standard.set(data, forKey: "saveTarget") }
        } catch {
            saveTarget = before
            throw error
        }
    }

    func setShareServices(_ api: API, _ services: [String]) async throws {
        let before = shareServices
        shareServices = services
        do {
            shareServices = try await api.send("PUT", "/api/settings/share", body: ShareSettings(services: services), as: ShareSettings.self).services
        } catch {
            shareServices = before
            throw error
        }
    }

    func dropMembers(_ itemIds: Set<String>) {
        memberships = memberships.mapValues { v in v.contains { itemIds.contains($0.itemId) } ? v.filter { !itemIds.contains($0.itemId) } : v }
    }

    // MARK: Share links

    func knownLinks(_ kind: String, _ id: String) -> [ShareLink]? { shareKnown["\(kind):\(id)"] }

    func links(_ api: API, _ kind: String, _ id: String) async throws -> [ShareLink] {
        if let known = shareKnown["\(kind):\(id)"] { return known }
        let r = try await api.send("GET", "/api/share/\(kind)/\(id)", as: ShareLinks.self)
        shareKnown["\(kind):\(id)"] = r.links
        return r.links
    }

    nonisolated struct MembershipList: Codable, Sendable { var tracks: [String: [Membership]] }
    nonisolated struct ShareSettings: Codable, Sendable { var services: [String] }
}

nonisolated enum ShareService {
    static let labels = ["youtube_music": "YouTube Music", "youtube": "YouTube", "spotify": "Spotify", "songlink": "song.link"]
}
