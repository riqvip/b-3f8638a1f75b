import SwiftUI

/// Sheets the menus open, one at a time at the root (or inside Now playing while it is open).
enum AppSheet: Identifiable {
    case addTo(Track)
    case about(AboutTarget)
    case editPlaylist(String)
    /// A time of your own for a reminder: a new one, or one being changed.
    case remind(ReminderTarget, change: Reminder?)

    var id: String {
        switch self {
        case .addTo(let t): "addTo-\(t.id)"
        case .about(let a): "about-\(a.kind)-\(a.id)"
        case .editPlaylist(let id): "editPlaylist-\(id)"
        case .remind(let target, let change): "remind-\(change?.id ?? target.id)"
        }
    }
}

struct AboutTarget: Hashable {
    var kind: String
    var id: String
    var title: String
    var subtitle: String?
    var artwork: String?
    /// A song's album, for "Open album".
    var album: Route?
}

extension AppModel {
    // MARK: What the menus read

    /// In Liked Songs or any playlist: Spotify's green check (web `library.isSaved`).
    func isSaved(_ trackId: String?) -> Bool {
        guard let trackId else { return false }
        return likedTracks.contains(trackId) || !(library.memberships[trackId] ?? []).isEmpty
    }

    func isLiked(_ trackId: String?) -> Bool { trackId.map { likedTracks.contains($0) } ?? false }

    // MARK: Library actions, as `library.svelte.ts` does them

    func setLiked(_ trackId: String, _ liked: Bool, title: String? = nil, quiet: Bool = false) {
        if liked { likedTracks.insert(trackId); Haptics.success() } else { likedTracks.remove(trackId); Haptics.tap() }
        let what = title.map { "“\($0)”" } ?? "a song"
        perform(Edits.like("track", trackId, liked, label: "\(liked ? "Liked" : "Unliked") \(what)"),
                done: quiet ? nil : (liked ? "Added to Liked Songs" : "Removed from Liked Songs"), likes: true) { [weak self] in
            if liked { self?.likedTracks.remove(trackId) } else { self?.likedTracks.insert(trackId) }
        }
    }

    /// Likes or unlikes a selection in one request.
    func setLiked(_ songs: [Track], _ liked: Bool) {
        let ids = songs.map(\.id).filter { likedTracks.contains($0) != liked }
        guard !ids.isEmpty else { return }
        if liked { likedTracks.formUnion(ids); Haptics.success() } else { likedTracks.subtract(ids); Haptics.tap() }
        perform(Edits.like(ids, liked, label: "\(liked ? "Liked" : "Unliked") \(Format.songs(ids.count))"),
                done: "\(liked ? "Added" : "Removed") \(Format.songs(ids.count)) \(liked ? "to" : "from") Liked Songs", likes: true) { [weak self] in
            if liked { self?.likedTracks.subtract(ids) } else { self?.likedTracks.formUnion(ids) }
        }
    }

    /// Adds songs to a playlist; asks when some are already in it, as the web does.
    @discardableResult
    func addToPlaylist(_ id: String, _ tracks: [Track], quiet: Bool = false) async -> Bool {
        guard let api, !tracks.isEmpty else { return false }
        let name = library.playlist(id)?.name ?? "the playlist"
        let label = tracks.count == 1 ? "Added “\(tracks[0].title)” to \(name)" : "Added \(tracks.count) songs to \(name)"
        func run(_ list: [Track], duplicates: Bool) async throws -> Bool {
            let outcome = try await edits.run(Edits.addToPlaylist(id, tracks: list, label: label, allowDuplicates: duplicates))
            return outcome.queued
        }
        var waits = false
        do {
            waits = try await run(tracks, duplicates: false)
        } catch let error as APIError where error.code == "duplicate" {
            let dupes = Set(error.duplicateTrackIds ?? tracks.map(\.id))
            let fresh = tracks.filter { !dupes.contains($0.id) }
            let all = fresh.isEmpty
            let anyway = await dialogs.confirm(
                title: all ? "Already added" : "Some already added",
                message: all
                    ? (tracks.count == 1 ? "This song is already in “\(name)”." : "These songs are already in “\(name)”.")
                    : "\(dupes.count) of these songs \(dupes.count == 1 ? "is" : "are") already in “\(name)”.",
                confirmLabel: "Add anyway", cancelLabel: all ? "Don't add" : "Add new ones")
            do {
                if anyway { waits = try await run(tracks, duplicates: true) }
                else if !fresh.isEmpty { waits = try await run(fresh, duplicates: false) }
                else { return false }
            } catch {
                say("Couldn’t add to \(name). \(error.localizedDescription)")
                return false
            }
        } catch {
            say("Couldn’t add to \(name). \(error.localizedDescription)")
            return false
        }
        if !quiet { say(waits ? "Will add to \(name) when you’re back online" : "Added to \(name)") }
        libraryVersion += 1
        Task { await library.refreshTree(api) }
        return true
    }

    /// Removes one song's entries from a playlist (an unticked box in Add to playlist).
    @discardableResult
    func removeFromPlaylist(_ id: String, trackId: String) async -> Bool {
        let items = (library.memberships[trackId] ?? []).filter { $0.playlistId == id }
        guard !items.isEmpty else { return true }
        let name = library.playlist(id)?.name ?? "the playlist"
        do {
            _ = try await edits.run(Edits.removeFromPlaylist(id, itemIds: items.map(\.itemId), label: "Removed a song from \(name)"))
            library.dropMembers(Set(items.map(\.itemId)))
            libraryVersion += 1
            if let api { Task { await library.refreshTree(api) } }
            return true
        } catch {
            say("Couldn’t remove it from \(name). \(error.localizedDescription)")
            return false
        }
    }

    /// "New playlist": asks for a name (or uses `named`), creates it with the songs, opens it.
    func createPlaylist(with trackIds: [String] = [], folderId: String? = nil, named: String? = nil, open: Bool = true) async {
        let suggested = "My Playlist #\(library.playlists.count + 1)"
        let name: String?
        if let named { name = named } else {
            name = await dialogs.prompt(title: "New playlist", label: "Name", value: suggested, confirmLabel: "Create")
        }
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return }
        do {
            let outcome = try await edits.run(Edits.createPlaylist(name: name, trackIds: trackIds, folderId: folderId))
            say(outcome.queued ? "Saved on this iPhone. It syncs when you're back online."
                : (trackIds.isEmpty ? "Created \(name)" : "Added to \(name)"))
            libraryVersion += 1
            if let api { await library.refreshTree(api) }
            if open, let id = outcome.envelope?.entity?["id"]?.stringValue { openFromSheet(.playlist(id)) }
        } catch {
            say("Couldn’t create the playlist. \(error.localizedDescription)")
        }
    }

    func setExcluded(_ kind: String, _ id: String, _ exclude: Bool, name: String?) {
        guard let api else { return }
        var set = library.taste[kind] ?? []
        let before = set
        if exclude { set.insert(id) } else { set.remove(id) }
        library.taste[kind] = set
        Task {
            do {
                if exclude {
                    struct Body: Encodable { let kind: String; let id: String }
                    try await api.call("PUT", "/api/taste/exclusions", body: Body(kind: kind, id: id))
                } else {
                    try await api.call("DELETE", "/api/taste/exclusions/\(kind)/\(id)")
                }
                let what = name.map { "“\($0)”" } ?? "It"
                let message = exclude
                    ? (kind == "playlist" ? "\(what) no longer shapes your recommendations" : "\(what) won’t be suggested or shape your recommendations")
                    : "\(what) shapes your recommendations again"
                offer = Offer(title: message, label: "Undo") { [weak self] in self?.setExcluded(kind, id, !exclude, name: name) }
            } catch {
                library.taste[kind] = before
                say("Couldn’t change your taste profile. Please try again.")
            }
        }
    }

    /// `/api/cache/actions` for the server's own copies.
    func cacheAction(_ action: String, _ trackIds: [String], done: String) {
        guard let api, !trackIds.isEmpty else { return }
        struct Body: Encodable { let action: String; let trackIds: [String] }
        Task {
            do {
                try await api.call("POST", "/api/cache/actions", body: Body(action: action, trackIds: trackIds))
                say(done)
            } catch let error as APIError where error.code == "pinned" {
                say("Liked, playlisted and kept songs stay on the server. Unlike or remove them first.")
            } catch {
                say(action == "remove" ? "Couldn’t remove it. Please try again." : "Couldn’t update it. Please try again.")
            }
        }
    }

    // MARK: Sharing (web `share.svelte.ts`)

    func shareItems(_ kind: String, _ id: String) -> [MenuItem] {
        if let api { Task { _ = try? await library.links(api, kind, id) } }
        let known = library.knownLinks(kind, id)
        var items: [MenuItem] = []
        for service in library.shareServices {
            if let known, !known.contains(where: { $0.service == service }) { continue }
            let label = ShareService.labels[service] ?? service
            items.append(MenuItem(service == "songlink" ? "Copy song.link page" : "Copy \(label) link", icon: "copy") { [weak self] in
                self?.copyLink(kind, id, service: service, label: label)
            })
        }
        items.append(MenuItem("Share…", icon: "share", separatorBefore: !items.isEmpty) { [weak self] in self?.shareNative(kind, id) })
        return items
    }

    private func copyLink(_ kind: String, _ id: String, service: String, label: String) {
        guard let api else { return }
        Task {
            do {
                let links = try await library.links(api, kind, id)
                guard let link = links.first(where: { $0.service == service }) else {
                    return say("No \(label) link found for this \(kind == "track" ? "song" : kind).")
                }
                UIPasteboard.general.string = link.url
                say("Link copied to clipboard")
            } catch {
                say("Couldn’t get the link: \(error.localizedDescription)")
            }
        }
    }

    private func shareNative(_ kind: String, _ id: String) {
        guard let api else { return }
        Task {
            do {
                let links = try await library.links(api, kind, id)
                guard let best = links.first(where: { $0.service == "songlink" })
                        ?? links.first(where: { library.shareServices.contains($0.service) }) ?? links.first,
                      let url = URL(string: best.url) else { return say("No link found to share.") }
                ShareSheet.present([url])
            } catch {
                say("Couldn’t share it.")
            }
        }
    }
}
