import SwiftUI

/// What a collection menu is for (web `CollectionTarget`).
enum CollectionTarget {
    case album(AlbumSummary)
    case artist(id: String, name: String, artwork: String? = nil)
    case playlist(PlaylistSummary)
    case mix(Mix)
    case liked
    case local
    case clips
    case chart([Track])
    case folder(Folder)
}

/// Album, artist, playlist, mix, Liked Songs, local files, clips and folder menus, in the one
/// order `orderMenu` lays out (web `collection-menu.ts` and the library panel's folder menu).
extension AppModel {
    func collectionMenu(_ target: CollectionTarget, title: String, songs: [Track]? = nil, play: MenuItem? = nil,
                        edit extraEdit: [MenuItem] = [], onDeleted: (() -> Void)? = nil) -> [MenuItem] {
        var slots: MenuSlots
        switch target {
        case .album(let a): slots = albumSlots(a, title: title, songs: songs)
        case .artist(let id, let name, let artwork): slots = artistSlots(id, name: name, artwork: artwork, songs: songs)
        case .playlist(let p): slots = playlistSlots(p, title: title, songs: songs, onDeleted: onDeleted)
        case .mix(let m): slots = mixSlots(m, title: title, songs: songs)
        case .liked:
            slots = collectionSlots(title: title, songs: songs, load: { [weak self] in try await self?.loadLiked() ?? [] },
                                    device: ("liked", nil))
            slots.organize = [pinItem("liked", nil)]
        case .local:
            slots = collectionSlots(title: title, songs: songs, load: { [weak self] in try await self?.loadLocal() ?? [] },
                                    device: nil, serverCopies: false)
        case .clips:
            slots = collectionSlots(title: title, songs: songs, load: { [weak self] in try await self?.loadClips() ?? [] },
                                    device: nil, serverCopies: false)
        case .chart(let list): slots = collectionSlots(title: title, songs: list, load: { list }, device: nil)
        case .folder(let f): return folderMenu(f)
        }
        if let play { slots.play = [play] }
        slots.edit += extraEdit
        return orderMenu(slots)
    }

    // MARK: Shared

    /// Add to playlist, queue and Download, for any list of songs (loaded only when picked).
    private func collectionSlots(title: String, songs: [Track]?, load: @escaping () async throws -> [Track],
                                 device: (kind: String, id: String?)?, serverCopies: Bool = true) -> MenuSlots {
        let playable: () async throws -> [Track] = {
            let all: [Track]
            if let songs { all = songs } else { all = try await load() }
            let list = all.filter { !$0.isUnavailable }
            if list.isEmpty { throw APIError(status: 0, code: "empty", message: "Nothing on “\(title)” can be played") }
            return list
        }
        let disabled = songs?.allSatisfy(\.isUnavailable) ?? false
        let count = { (n: Int) in "\(n) \(n == 1 ? "song" : "songs")" }
        var slots = MenuSlots()
        slots.addToPlaylist = MenuItem("Add to playlist", icon: "playlist", disabled: disabled, submenu: { [weak self] in
            guard let self else { return [] }
            var items = [MenuItem("New playlist", icon: "plus") { [weak self] in
                self?.attempt("create the playlist") { let list = try await playable(); await self?.createPlaylist(with: list.map(\.id)) }
            }]
            for (i, p) in self.library.playlists.filter({ $0.readOnly != true }).enumerated() {
                items.append(MenuItem(p.name, artwork: p.artwork, separatorBefore: i == 0) { [weak self] in
                    self?.attempt("add to \(p.name)") { _ = await self?.addToPlaylist(p.id, try await playable()) }
                })
            }
            return items
        })
        slots.queue = [
            MenuItem("Add to queue", icon: "add-to-queue", disabled: disabled) { [weak self] in
                self?.attempt("add it to the queue") {
                    let list = try await playable()
                    self?.player.addToQueue(list)
                    self?.say("Added \(count(list.count)) to queue")
                }
            },
            MenuItem("Play next", icon: "play-next", disabled: disabled) { [weak self] in
                self?.attempt("queue it") {
                    let list = try await playable()
                    self?.player.playNext(list)
                    self?.say("Playing \(count(list.count)) next")
                }
            },
        ]
        if serverCopies || device != nil {
            let here = device.map { downloads.wants($0.kind, $0.id) } ?? false
            slots.download = MenuItem("Download", icon: here ? "downloaded" : "download", disabled: disabled, submenu: { [weak self] in
                guard let self else { return [] }
                var sub: [MenuItem] = []
                if let device {
                    sub.append(MenuItem(here ? "Remove from this device" : "To this device", icon: here ? "downloaded" : "download") { [weak self] in
                        guard let self else { return }
                        Task {
                            if here, !(await self.dialogs.confirm(title: "Remove from this device?",
                                message: "You won’t be able to play “\(title)” offline on this device. It stays in your library and on your server.",
                                confirmLabel: "Remove")) { return }
                            do {
                                let added = try await self.downloads.toggle(device.kind, device.id)
                                self.say(added ? "Downloading to this device" : "Removed from this device")
                            } catch { self.say("Couldn’t change the download. Please try again.") }
                        }
                    })
                }
                if serverCopies {
                    let fetched: () async throws -> [String] = { [weak self] in
                        var list = try await playable()
                        if let device, device.kind == "album", let id = device.id, let api = self?.api { list = try await api.everyReleaseSong(id) }
                        return list.filter { $0.local != true && !$0.isClip }.map(\.id)
                    }
                    sub.append(MenuItem("To your server now", icon: "server", separatorBefore: !sub.isEmpty) { [weak self] in
                        self?.attempt("start the download") {
                            let ids = try await fetched()
                            if ids.isEmpty { self?.say("Your own files and clips are always on your server.") }
                            else { self?.cacheAction("cache", ids, done: "Downloading in the background") }
                        }
                    })
                    sub.append(MenuItem("Keep on server", icon: "pin") { [weak self] in
                        self?.attempt("keep it downloaded") {
                            let ids = try await fetched()
                            if ids.isEmpty { self?.say("Your own files and clips are always on your server.") }
                            else { self?.cacheAction("keep", ids, done: "Will stay downloaded") }
                        }
                    })
                }
                return sub
            })
        }
        return slots
    }

    /// Runs an async action from a menu; a failure shows "Couldn’t …" instead of vanishing.
    func attempt(_ what: String, _ run: @escaping () async throws -> Void) {
        Task {
            do { try await run() } catch {
                say((error as? APIError)?.code == "catalog_busy" ? error.localizedDescription : "Couldn’t \(what). Please try again.")
            }
        }
    }

    /// Saves a setting that already shows on screen; when that fails it goes back.
    func change(_ what: String, undo: @escaping () -> Void, _ run: @escaping () async throws -> Void) {
        attempt(what) {
            do { try await run() } catch {
                undo()
                throw error
            }
        }
    }

    private func libraryItem(_ saved: Bool, add: String = "Add to Your Library", run: @escaping () -> Void) -> MenuItem {
        MenuItem(saved ? "Remove from Your Library" : add, icon: saved ? "check" : "add-circle", run: run)
    }

    func pinItem(_ kind: String, _ id: String?) -> MenuItem {
        let on = library.isPinned(kind, id)
        let noun = ["liked": "playlist", "playlist": "playlist", "folder": "folder", "album": "album", "artist": "artist", "mix": "mix"][kind] ?? kind
        return MenuItem("\(on ? "Unpin" : "Pin") \(noun)", icon: on ? "pin-filled" : "pin") { [weak self] in
            guard let self else { return }
            self.perform(Edits.pin(kind, id, !on, label: "\(on ? "Unpinned" : "Pinned") a \(noun)"), done: on ? "Unpinned" : "Pinned")
            Task { if let api = self.api { try? await Task.sleep(for: .milliseconds(400)); await self.library.refreshTree(api) } }
        }
    }

    /// Move to folder ▸: the top level, then every other folder.
    func moveToFolderItem(_ kind: String, _ id: String) -> MenuItem {
        MenuItem("Move to folder", icon: "folder", submenu: { [weak self] in
            guard let self else { return [] }
            let current: String? = {
                for node in self.library.tree?.nodes.items ?? [] {
                    switch node {
                    case .playlist(let p) where p.id == id: return p.folderId
                    case .folder(let f) where f.id == id: return f.parentId
                    default: continue
                    }
                }
                return nil
            }()
            return [MenuItem("Top level", disabled: current == nil, checked: current == nil) { [weak self] in
                self?.move(kind, id, to: nil)
            }] + self.library.folders.filter { $0.id != id }.map { f in
                MenuItem(f.name, icon: "folder", disabled: current == f.id, checked: current == f.id) { [weak self] in
                    self?.move(kind, id, to: f.id)
                }
            }
        })
    }

    private func move(_ kind: String, _ id: String, to parent: String?) {
        perform(Edits.move(kind: kind, id: id, parentId: parent, beforeId: nil, label: "Moved a \(kind)"),
                done: parent.flatMap { p in library.folders.first { $0.id == p }?.name }.map { "Moved to \($0)" } ?? "Moved to the top level")
        Task { if let api { try? await Task.sleep(for: .milliseconds(400)); await library.refreshTree(api) } }
    }

    private func shareCatalog(_ kind: String, _ id: String) -> MenuItem {
        MenuItem("Share", icon: "share", submenu: { [weak self] in self?.shareItems(kind, id) ?? [] })
    }

    private func sharePlaylist(_ url: String) -> MenuItem {
        MenuItem("Share", icon: "share", submenu: { [weak self] in
            [MenuItem("Copy link to playlist", icon: "copy") { UIPasteboard.general.string = url; self?.say("Link copied to clipboard") }]
        })
    }

    // MARK: Albums and artists

    private func albumSlots(_ a: AlbumSummary, title: String, songs: [Track]?) -> MenuSlots {
        var slots = collectionSlots(title: title, songs: songs, load: { [weak self] in try await self?.api?.album(a.id).songs ?? [] },
                                    device: ("album", a.id))
        let saved = likedAlbums.contains(a.id)
        slots.library = [libraryItem(saved, add: "Save to Your Library") { [weak self] in self?.toggleLike(album: a.id, title: a.title) }]
        let artists = a.artists.filter { $0.id != nil }
        slots.go = goToArtists(artists) + artistGoItems(artists) + [MenuItem("About this album", icon: "info") { [weak self] in
            self?.sheet = .about(AboutTarget(kind: "album", id: a.id, title: title, subtitle: a.artistLine, artwork: a.artworkUrl))
        }]
        slots.organize = (saved ? [pinItem("album", a.id)] : []) + tasteItem("album", a.id, name: title)
        slots.remind = remindItem(ReminderTarget(kind: .album, id: a.id, title: title, subtitle: a.artistLine, artwork: a.artworkUrl))
        slots.share = shareCatalog("album", a.id)
        return slots
    }

    private func artistSlots(_ id: String, name: String, artwork: String?, songs: [Track]?) -> MenuSlots {
        var slots = collectionSlots(title: name, songs: songs, load: { [weak self] in try await self?.api?.artist(id).topTracks ?? [] }, device: nil)
        let following = likedArtists.contains(id)
        slots.library = [MenuItem(following ? "Unfollow" : "Follow", icon: following ? "close" : "add-circle") { [weak self] in
            self?.toggleLike(artist: id, name: name)
        }]
        slots.go = artistGoItems([ArtistRef(id: id, name: name)])
        slots.organize = (following ? [pinItem("artist", id)] : []) + tasteItem("artist", id, name: name)
        slots.remind = remindItem(ReminderTarget(kind: .artist, id: id, title: name, subtitle: "Artist", artwork: artwork))
        slots.share = shareCatalog("artist", id)
        return slots
    }

    private func goToArtists(_ artists: [ArtistRef]) -> [MenuItem] {
        if artists.count == 1, let id = artists[0].id {
            return [MenuItem("Go to artist", icon: "artist") { [weak self] in self?.openFromSheet(.artist(id)) }]
        }
        if artists.count > 1 {
            return [MenuItem("Go to artist", icon: "artist", submenu: {
                artists.map { a in MenuItem(a.name) { [weak self] in self?.openFromSheet(.artist(a.id!)) } }
            })]
        }
        return []
    }

    /// Go to artist radio (plays at once) and Go to artist mix (the mix page), skipping excluded artists.
    func artistGoItems(_ artists: [ArtistRef]) -> [MenuItem] {
        let open = artists.filter { $0.id != nil && !library.excluded("artist", $0.id) }
        func oneOrMore(_ label: String, _ icon: String, _ name: @escaping (ArtistRef) -> String, _ run: @escaping (ArtistRef) -> Void) -> [MenuItem] {
            if open.isEmpty { return [] }
            if open.count == 1 { return [MenuItem(label, icon: icon) { run(open[0]) }] }
            return [MenuItem(label, icon: icon, submenu: { open.map { a in MenuItem(name(a)) { run(a) } } })]
        }
        return oneOrMore("Go to artist radio", "radio", { "\($0.name) Radio" }) { [weak self] a in self?.startRadio(type: "artist", id: a.id!, title: a.name) }
            + oneOrMore("Go to artist mix", "playlist", { "\($0.name) Mix" }) { [weak self] a in self?.openFromSheet(.mix("artist-\(a.id!)")) }
    }

    /// A station. Its own song (`first`) plays at once and the server's picks, which can take ten
    /// seconds, follow behind it. Whatever is started meanwhile stays.
    func startRadio(type: String, id: String, title: String, first: Track? = nil) {
        guard let api else { return }
        let context = PlayContext(type: "radio", id: id)
        let name = "\(title) Radio"
        say("Starting \(name)…")
        // Another device gets the whole list in one piece: nothing can be added to it there later.
        let here = devices.remote == nil
        let atOnce = here ? first.flatMap { $0.isUnavailable ? nil : $0 } : nil
        if let atOnce {
            player.awaitingSongs = true
            player.play([atOnce], at: 0, context: context, title: name)
        }
        let station = atOnce == nil ? nil : player.currentEntry?.uid
        let started = player.starts
        Task {
            defer { if atOnce != nil { player.awaitingSongs = false } }
            do {
                let picks = try await api.radio(type: type, id: id)
                if let station {
                    // Skipping within the station is fine; another list isn't.
                    guard player.context == context, player.entries.contains(where: { $0.uid == station }) else { return }
                    player.extend(picks.filter { $0.id != first?.id })
                } else {
                    guard player.starts == started else { return }
                    let list = (first.map { [$0] } ?? []) + picks.filter { $0.id != first?.id }
                    guard !list.isEmpty else { return say("No radio for \(title) yet.") }
                    player.play(list, at: 0, context: context, title: name)
                }
            } catch {
                say(station == nil ? "Couldn’t start the radio. Please try again."
                    : "Couldn’t load the rest of \(name).")
            }
        }
    }

    // MARK: Playlists, mixes, folders

    private func playlistSlots(_ p: PlaylistSummary, title: String, songs: [Track]?, onDeleted: (() -> Void)?) -> MenuSlots {
        var slots = collectionSlots(title: title, songs: songs, load: { [weak self] in try await self?.api?.playlist(p.id).tracks ?? [] },
                                    device: ("playlist", p.id))
        slots.organize = [moveToFolderItem("playlist", p.id), pinItem("playlist", p.id)] + tasteItem("playlist", p.id, name: title)
        let url = p.origin.map { "https://music.youtube.com/playlist?list=\($0.playlistId)" }
            ?? (api?.server.appending(path: "playlist/\(p.id)").absoluteString ?? "")
        slots.remind = remindItem(ReminderTarget(kind: .playlist, id: p.id, title: title, subtitle: "Playlist", artwork: p.artwork))
        slots.share = sharePlaylist(url)
        if p.readOnly == true {
            slots.library = [libraryItem(true) { [weak self] in self?.deletePlaylist(p, onDeleted: onDeleted) }]
        } else {
            slots.edit = [MenuItem("Edit details…", icon: "edit", editGroup: .details) { [weak self] in self?.sheet = .editPlaylist(p.id) }]
            slots.end = [MenuItem("Delete", icon: "trash", danger: true) { [weak self] in self?.deletePlaylist(p, onDeleted: onDeleted) }]
        }
        return slots
    }

    /// Deletes a playlist (or unfollows a YouTube one) with no question: Undo, as the web does.
    func deletePlaylist(_ p: PlaylistSummary, onDeleted: (() -> Void)? = nil) {
        let followed = p.readOnly == true
        Task {
            do {
                let outcome = try await edits.run(Edits.deletePlaylist(p.id, name: p.name))
                libraryVersion += 1
                if let api { await library.refreshTree(api) }
                onDeleted?()
                if outcome.queued { return say("Saved on this iPhone. It syncs when you're back online.") }
                offer = Offer(title: followed ? "Removed from Your Library" : "Deleted \(p.name)", label: "Undo") { [weak self] in
                    self?.restore("playlist", p.id, name: p.name)
                }
            } catch {
                say("Couldn’t delete the playlist. \(error.localizedDescription)")
            }
        }
    }

    func restore(_ kind: String, _ id: String, name: String) {
        attempt("restore it") { [weak self] in
            guard let self, let api = self.api else { return }
            try await api.call("POST", "/api/\(kind == "folder" ? "folders" : "playlists")/\(id)/restore")
            self.libraryVersion += 1
            await self.library.refreshTree(api)
            self.say("Restored \(name)")
        }
    }

    private func mixSlots(_ m: Mix, title: String, songs: [Track]?) -> MenuSlots {
        var slots = collectionSlots(title: title, songs: songs, load: { [weak self] in try await self?.api?.mix(m.id).tracks ?? [] }, device: nil)
        let saved = library.tree?.mixes.first { $0.mix.id == m.id }
        slots.library = [libraryItem(saved != nil) { [weak self] in self?.setMixSaved(m, saved == nil) }]
        if let saved { slots.organize = [pinItem("mix", saved.id)] }
        return slots
    }

    func setMixSaved(_ m: Mix, _ saved: Bool) {
        attempt(saved ? "add it to Your Library" : "remove it") { [weak self] in
            guard let self, let api = self.api else { return }
            try await api.call(saved ? "PUT" : "DELETE", "/api/library/mixes/\(m.id.queryEscaped)")
            await self.library.refreshTree(api)
            self.libraryVersion += 1
            self.say(saved ? "Added to Your Library" : "Removed from Your Library")
        }
    }

    private func folderMenu(_ f: Folder) -> [MenuItem] {
        var slots = MenuSlots()
        slots.play = [
            MenuItem("New playlist here", icon: "plus") { [weak self] in Task { await self?.createPlaylist(folderId: f.id) } },
            MenuItem("New folder here", icon: "folder") { [weak self] in Task { await self?.createFolder(parentId: f.id) } },
        ]
        slots.edit = [MenuItem("Rename", icon: "edit") { [weak self] in Task { await self?.renameFolder(f) } }]
        slots.organize = [moveToFolderItem("folder", f.id), pinItem("folder", f.id)]
        slots.end = [MenuItem("Delete folder", icon: "trash", danger: true) { [weak self] in self?.deleteFolder(f) }]
        return orderMenu(slots)
    }

    func createFolder(parentId: String? = nil) async {
        guard let name = await dialogs.prompt(title: "New folder", label: "Name", value: "New Folder", confirmLabel: "Create")?
            .trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return }
        perform(Edits.createFolder(name: name, parentId: parentId), done: "Created \(name)")
        if let api { try? await Task.sleep(for: .milliseconds(400)); await library.refreshTree(api) }
    }

    func renameFolder(_ f: Folder) async {
        guard let name = await dialogs.prompt(title: "Rename folder", label: "Name", value: f.name)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, name != f.name else { return }
        perform(Edits.renameFolder(f.id, name: name), done: nil)
        if let api { try? await Task.sleep(for: .milliseconds(400)); await library.refreshTree(api) }
    }

    func renamePlaylist(_ p: PlaylistSummary) async {
        guard let name = await dialogs.prompt(title: "Rename playlist", label: "Name", value: p.name)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, name != p.name else { return }
        perform(Edits.renamePlaylist(p.id, name: name, description: p.description), done: nil)
        if let api { try? await Task.sleep(for: .milliseconds(400)); await library.refreshTree(api) }
    }

    func deleteFolder(_ f: Folder) {
        Task {
            do {
                _ = try await edits.run(Edits.deleteFolder(f.id, name: f.name))
                if let api { await library.refreshTree(api) }
                libraryVersion += 1
                offer = Offer(title: "Deleted \(f.name)", label: "Undo") { [weak self] in self?.restore("folder", f.id, name: f.name) }
            } catch {
                say("Couldn’t delete the folder. \(error.localizedDescription)")
            }
        }
    }

    // MARK: Loading songs for cards

    /// Plays a list from its tile or menu, without opening it.
    func playCollection(_ target: CollectionTarget, context: PlayContext?, title: String) {
        guard let api else { return }
        let started = player.starts
        attempt("play it") { [weak self] in
            guard let self else { return }
            let tracks: [Track] = switch target {
            case .album(let a): try await api.album(a.id).songs
            case .artist(let id, _, _): try await api.artist(id).topTracks
            case .playlist(let p): try await api.playlist(p.id).tracks
            case .mix(let m): try await api.mix(m.id).tracks
            case .liked: try await self.loadLiked()
            case .local: try await self.loadLocal()
            case .clips: try await self.loadClips()
            case .chart(let list): list
            case .folder: []
            }
            // Something else was started while it loaded.
            guard self.player.starts == started else { return }
            guard tracks.contains(where: { !$0.isUnavailable }) else { return self.say("Nothing on “\(title)” can be played.") }
            self.player.play(tracks, context: context, title: title)
        }
    }

    func loadLiked() async throws -> [Track] { try await api?.likedTracks().map(\.track) ?? [] }

    func loadLocal() async throws -> [Track] {
        guard let api else { return [] }
        return try await LocalFilesPage.load(api).tracks
    }

    func loadClips() async throws -> [Track] {
        guard let api else { return [] }
        return try await ClipsPage.load(api).tracks
    }
}
