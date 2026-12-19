import SwiftUI

/// The song menu, item for item as the web's `song-menu.ts` builds it.
struct SongMenuOptions {
    /// Items for where the song is shown, like "Remove from this playlist" (danger ones).
    var extra: [MenuItem] = []
    /// Every selected song when several are selected.
    var selection: [Track] = []
    /// The playlist the list shows, if it is one.
    var playlistId: String?
    /// The list this row is in plays from this song after the current one.
    var continueFrom: (() -> Void)?
}

extension AppModel {
    func songMenu(_ song: Track, _ options: SongMenuOptions = SongMenuOptions()) -> [MenuItem] {
        if song.isUnavailable && options.selection.count <= 1 { return unavailableMenu(song, extra: options.extra) }
        let songs = options.selection.count > 1 ? options.selection : [song]
        let many = songs.count > 1
        var slots = MenuSlots()
        if many {
            slots.play = [MenuItem("Play \(songs.count) songs", icon: "play") { [weak self] in
                self?.player.play(songs, at: 0, context: nil, title: nil)
            }]
        }
        slots.addToPlaylist = MenuItem("Add to playlist", icon: "playlist", submenu: { [weak self] in
            self?.addToPlaylistItems(songs) ?? []
        })
        slots.remove = options.extra.filter { $0.danger && !($0.rowRemove && heartRemoves(song.id, many, options.playlistId)) }
        slots.save = saveItems(song, songs)
        var queue = [
            MenuItem("Add to queue", icon: "add-to-queue") { [weak self] in
                self?.player.addToQueue(songs)
                self?.say(many ? "Added \(songs.count) songs to queue" : "Added to queue")
            },
            MenuItem("Play next", icon: "play-next") { [weak self] in
                self?.player.playNext(songs)
                self?.say(many ? "Playing \(songs.count) songs next" : "Playing next")
            },
        ]
        if let continueFrom = options.continueFrom, !many, player.current != nil {
            queue.append(MenuItem("Continue from here", icon: "continue-from") { [weak self] in
                continueFrom()
                self?.say("Continuing from here after this song")
            })
        }
        slots.queue = queue + options.extra.filter { !$0.danger }
        slots.download = downloadItem(songs, many: many)
        let players = devices.list.filter { $0.online && $0.canPlay }
        if devices.connected && players.contains(where: { $0.id != devices.me }) {
            slots.playOn = MenuItem("Play on…", icon: "devices", submenu: { [weak self] in
                guard let self else { return [] }
                return players.map { d in
                    MenuItem(d.id == self.devices.me ? "This device" : d.name,
                             icon: d.kind == "phone" || d.kind == "tablet" ? "phone" : "monitor",
                             checked: d.id == self.devices.target?.id) { [weak self] in
                        Task { await self?.devices.playOn(d.id, songs, context: nil) }
                    }
                }
            })
        }
        if !many {
            slots.go = goItems(song)
            slots.organize = tasteItem("song", song.id, name: song.title)
            slots.share = MenuItem("Share", icon: "share", submenu: { [weak self] in self?.shareItems("track", song.id) ?? [] })
        }
        return orderMenu(slots)
    }

    /// A greyed-out song: search and places, no source editing.
    private func unavailableMenu(_ song: Track, extra: [MenuItem]) -> [MenuItem] {
        var slots = MenuSlots()
        slots.addToPlaylist = MenuItem("Add to playlist", icon: "playlist", submenu: { [weak self] in
            self?.addToPlaylistItems([song]) ?? []
        })
        slots.remove = extra
        let liked = isLiked(song.id)
        slots.save = [MenuItem(liked ? "Remove from Liked Songs" : "Add to Liked Songs", icon: liked ? "heart-filled" : "heart") { [weak self] in
            self?.setLiked(song.id, !liked, title: song.title)
        }]
        let query = "\(song.title) \(song.artistLine)".trimmingCharacters(in: .whitespaces)
        slots.go = [MenuItem("Search for it", icon: "search") { [weak self] in self?.searchFor(query) }] + placeItems(song)
        return orderMenu(slots)
    }

    func addToPlaylistItems(_ songs: [Track]) -> [MenuItem] {
        var items = [MenuItem("New playlist", icon: "plus") { [weak self] in
            Task { await self?.createPlaylist(with: songs.map(\.id)) }
        }]
        for (i, p) in library.playlists.filter({ $0.readOnly != true }).enumerated() {
            items.append(MenuItem(p.name, artwork: p.artwork, separatorBefore: i == 0) { [weak self] in
                Task { await self?.addToPlaylist(p.id, songs) }
            })
        }
        return items
    }

    /// Song radio, the artists, the album and About this song.
    func goItems(_ song: Track) -> [MenuItem] {
        [MenuItem("Go to song radio", icon: "radio") { [weak self] in self?.startRadio(song) }] + placeItems(song)
    }

    func placeItems(_ song: Track) -> [MenuItem] {
        var go: [MenuItem] = []
        let linked = song.artists.filter { $0.id != nil }
        if linked.count == 1, let id = linked[0].id {
            go.append(MenuItem("Go to artist", icon: "artist") { [weak self] in self?.openFromSheet(.artist(id)) })
        } else if linked.count > 1 {
            go.append(MenuItem("Go to artist", icon: "artist", submenu: {
                linked.map { a in MenuItem(a.name) { [weak self] in self?.openFromSheet(.artist(a.id!)) } }
            }))
        }
        if let album = song.album?.id {
            go.append(MenuItem("Go to album", icon: "disc") { [weak self] in self?.openFromSheet(.album(album)) })
        }
        go.append(MenuItem("About this song", icon: "info") { [weak self] in
            self?.sheet = .about(AboutTarget(kind: "song", id: song.id, title: song.title, subtitle: song.artistLine, artwork: song.artworkUrl))
        })
        return go
    }

    /// On the save button's own playlist its heart item already removes the song.
    private func heartRemoves(_ trackId: String, _ many: Bool, _ playlistId: String?) -> Bool {
        guard !many, let playlistId, let chosen = library.chosenSave, chosen.id == playlistId else { return false }
        return (library.memberships[trackId] ?? []).filter { $0.playlistId == playlistId }.count == 1
    }

    /// The save item, matching the save button: Liked Songs or the chosen playlist ("Save to <3").
    private func saveItems(_ song: Track, _ songs: [Track]) -> [MenuItem] {
        let many = songs.count > 1
        if !library.saveTargetKnown || (library.saveTarget.target == "playlist" && library.chosenSave == nil) {
            return [MenuItem("Save", icon: "heart", hint: "Loading…", disabled: true)]
        }
        if let chosen = library.chosenSave {
            var items: [MenuItem] = []
            let inIt = !many && library.playlistsWith(song.id).contains(chosen.id)
            if inIt {
                items.append(MenuItem("Remove from \(chosen.name)", icon: "heart-filled") { [weak self] in
                    Task {
                        if await self?.removeFromPlaylist(chosen.id, trackId: song.id) == true { self?.say("Removed from \(chosen.name)") }
                    }
                })
            } else {
                items.append(MenuItem("Save to \(chosen.name)", icon: "heart") { [weak self] in
                    Task {
                        if await self?.addToPlaylist(chosen.id, songs, quiet: true) == true { self?.say("Added to \(chosen.name)") }
                    }
                })
            }
            if !many && isLiked(song.id) {
                items.append(MenuItem("Remove from Liked Songs", icon: "trash") { [weak self] in self?.setLiked(song.id, false, title: song.title) })
            }
            return items
        }
        if !many {
            let liked = isLiked(song.id)
            return [MenuItem(liked ? "Remove from Liked Songs" : "Add to Liked Songs", icon: liked ? "heart-filled" : "heart") { [weak self] in
                self?.setLiked(song.id, !liked, title: song.title)
            }]
        }
        var items: [MenuItem] = []
        let likedCount = songs.filter { likedTracks.contains($0.id) }.count
        if likedCount < songs.count {
            items.append(MenuItem("Add to Liked Songs", icon: "heart") { [weak self] in
                for s in songs where self?.likedTracks.contains(s.id) == false { self?.setLiked(s.id, true, quiet: true) }
                self?.say("Added to Liked Songs")
            })
        }
        if likedCount > 0 {
            items.append(MenuItem(likedCount == songs.count ? "Remove from Liked Songs" : "Remove \(likedCount) from Liked Songs",
                                  icon: "heart-filled") { [weak self] in
                for s in songs where self?.likedTracks.contains(s.id) == true { self?.setLiked(s.id, false, quiet: true) }
                self?.say("Removed from Liked Songs")
            })
        }
        return items
    }

    /// One Download submenu: this device, and the server's own copy.
    private func downloadItem(_ songs: [Track], many: Bool) -> MenuItem? {
        let single = many ? nil : songs[0].id
        let here = single.map { downloads.wants("track", $0) } ?? false
        let fetched = songs.filter { $0.local != true && $0.clip != true }
        var sub: [MenuItem] = []
        sub.append(MenuItem(here ? "Remove from this device" : "To this device", icon: here ? "downloaded" : "download") { [weak self] in
            guard let self else { return }
            Task {
                do {
                    for s in songs { _ = try await self.downloads.setSong(s.id, !here) }
                    self.say(here ? "Removed from this device" : "Downloading to this device")
                } catch {
                    self.say("Couldn’t \(here ? "remove the download" : "start the download"). Please try again.")
                }
            }
        })
        if let single, downloads.failed[single] != nil {
            sub.append(MenuItem("Retry download", icon: "retry") { [weak self] in
                Task { await self?.downloads.retry(single) }
            })
        }
        if !fetched.isEmpty {
            let ids = fetched.map(\.id)
            sub += [
                MenuItem("To your server now", icon: "server", separatorBefore: true) { [weak self] in
                    self?.cacheAction("cache", ids, done: "Downloading in the background")
                },
                MenuItem("Keep on server", icon: "pin") { [weak self] in self?.cacheAction("keep", ids, done: "Will stay downloaded") },
                MenuItem("Stop keeping", icon: "pin") { [weak self] in self?.cacheAction("unkeep", ids, done: "Can be removed when space is needed") },
                MenuItem("Remove download from server", icon: "trash", danger: true) { [weak self] in
                    self?.cacheAction("remove", ids, done: ids.count > 1 ? "Removed their downloads from the server" : "Removed its download from the server")
                },
            ]
        }
        return MenuItem("Download", icon: here ? "downloaded" : "download", submenu: { sub })
    }

    func tasteItem(_ kind: String, _ id: String?, name: String?) -> [MenuItem] {
        guard let id else { return [] }
        let on = library.excluded(kind, id)
        return [MenuItem(on ? "Include in your taste profile" : "Exclude from your taste profile",
                         icon: on ? "add-circle" : "block", taste: true) { [weak self] in
            self?.setExcluded(kind, id, !on, name: name)
        }]
    }

    func startRadio(_ song: Track) {
        guard let api else { return }
        Task {
            do {
                let radio = try await api.radio(seedTrack: song.id, exclude: [])
                player.play([song] + radio, at: 0, context: PlayContext(type: "radio", id: song.id), title: "\(song.title) Radio")
            } catch {
                say("Couldn’t start the radio. Please try again.")
            }
        }
    }

    func searchFor(_ query: String) {
        showNowPlaying = false
        tab = .search
        searchQuery = query
    }
}
