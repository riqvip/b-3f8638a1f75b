import Foundation
import UIKit

/// What the Shortcuts actions do. iOS runs them in the app, also when it is closed or asleep and with
/// the iPhone locked, so nothing here may wait for a tap: no questions, and every failure is thrown.
extension AppModel {
    /// Waits for what a start brings back by itself: the last queue, and the other devices.
    /// `devices`: whether the action needs to know what the others play.
    func readyForAction(devices needed: Bool = true) async throws {
        guard signedIn, !signInEnded else { throw ActionError.signedOut }
        await restored?.value
        if needed { _ = await devices.readyForAction() }
    }

    // MARK: Playing

    func playByAction(_ choice: MusicChoice, on device: DeviceChoice, shuffled: Bool) async throws {
        defer { widgets?.publish() }
        let here = device.isHere || device.id == devices.me
        try await readyForAction(devices: !here)
        let hold = BackgroundHold("shortcut")
        defer { hold.end() }
        let before = player.starts
        let songs = try await actionSongs(choice)
        guard songs.contains(where: { !$0.isUnavailable && (!here || player.isPlayableNow($0)) }) else {
            throw ActionError(connectivity.online || !here ? "Nothing on “\(choice.name)” can be played."
                : "You're offline and nothing on “\(choice.name)” is downloaded.")
        }
        guard here else {
            // The same rule as in the app: only what can be played goes there.
            if let problem = await devices.playOn(device.id, songs.filter { !$0.isUnavailable }, context: choice.context,
                                                  title: choice.name, shuffled: shuffled) { throw ActionError(problem) }
            return
        }
        // Something else was started by hand while the list loaded.
        guard player.starts == before else { return }
        if let me = devices.me { devices.focus(me) } else { devices.focusId = nil }
        player.applyingRemote = true
        player.play(songs, context: choice.context, title: choice.name, shuffled: shuffled)
        player.applyingRemote = false
        try await soundHere()
    }

    /// iOS puts the app back to sleep once the action is over, unless sound is playing by then.
    func soundHere() async throws {
        for _ in 0..<250 {
            if player.isSounding { return }
            if let problem = player.errorMessage { throw ActionError(problem) }
            // Paused or moved elsewhere by hand meanwhile.
            guard player.isPlaying else { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw ActionError("“\(player.current?.title ?? "The song")” is taking long to load. Open Resonance to see how it goes.")
    }

    /// A list's songs in the order its page plays them.
    func actionSongs(_ choice: MusicChoice) async throws -> [Track] {
        guard let api else { throw ActionError.signedOut }
        do {
            switch choice.kind {
            case .liked:
                await loadSorts(api)
                let rows = try await api.likedTracks().map { SongRowItem(key: $0.track.id, track: $0.track, addedAt: $0.likedAt) }
                return TrackSorting.sorted(rows, by: listViews.sort("liked")).map(\.track)
            case .playlist:
                await loadSorts(api)
                let rows = try await api.playlist(choice.itemId).items.compactMap { item in
                    item.track.map { SongRowItem(key: item.id, track: $0, addedAt: item.addedAt) }
                }
                return TrackSorting.sorted(rows, by: listViews.sort("playlist:\(choice.itemId)")).map(\.track)
            case .mix: return try await api.mix(choice.itemId).tracks
            case .album: return try await api.album(choice.itemId).songs
            case .artist: return try await api.artist(choice.itemId).topTracks
            }
        } catch let error as APIError {
            throw ActionError("Couldn’t load “\(choice.name)”. \(error.message)")
        }
    }

    private func loadSorts(_ api: API) async {
        if listViews.server == nil { await listViews.load(api) }
    }

    /// Play, pause or the other one of the two, on the device the app's own buttons act on.
    func playPauseByAction(_ what: PlayPauseChoice) async throws {
        defer { widgets?.publish() }
        try await readyForAction()
        let now = Playback(model: self)
        guard now.track != nil else { throw ActionError("There is nothing to play yet. Start something in Resonance first.") }
        let play = switch what { case .toggle: !now.isPlaying; case .play: true; case .pause: false }
        guard play != now.isPlaying else { return }
        if now.isRemote {
            // It was closed with music on it: this iPhone goes on where it stopped.
            if play, now.isAsleep, let me = devices.me { return try await moveByAction(to: me) }
            if let problem = await devices.controlAndWait(play ? "play" : "pause") { throw ActionError(problem) }
        } else if play {
            player.resume()
            try await soundHere()
        } else {
            player.pause()
        }
    }

    func skipByAction(_ direction: SkipChoice) async throws {
        defer { widgets?.publish() }
        try await readyForAction()
        let now = Playback(model: self)
        guard now.track != nil else { throw ActionError.nothingPlaying }
        if now.isRemote {
            if let problem = await devices.controlAndWait(direction == .next ? "next" : "previous") { throw ActionError(problem) }
            return
        }
        if direction == .next { player.next() } else { player.previous() }
        if player.isPlaying { try await soundHere() }
    }

    func sleepByAction(_ what: SleepChoice, minutes: Int) async throws {
        try await readyForAction()
        let now = Playback(model: self)
        guard now.track != nil else { throw ActionError.nothingPlaying }
        if now.isRemote {
            let fields: [String: JSONValue] = switch what {
            case .minutes: ["minutes": .number(Double(minutes))]
            case .endOfSong: ["end_of_song": .bool(true)]
            case .off: [:]
            }
            if let problem = await devices.controlAndWait("sleep_timer", fields) { throw ActionError(problem) }
            return
        }
        switch what {
        case .minutes: player.setSleep(minutes: minutes)
        case .endOfSong: player.sleepAtEnd()
        case .off: player.setSleep(minutes: nil)
        }
    }

    // MARK: Devices

    func moveByAction(to device: DeviceChoice) async throws {
        try await readyForAction()
        guard let id = device.isHere ? devices.me : device.id else { throw ActionError("Not connected to your server right now.") }
        try await moveByAction(to: id)
    }

    private func moveByAction(to id: String) async throws {
        let now = Playback(model: self)
        guard now.track != nil else { throw ActionError.nothingPlaying }
        let from = now.remote?.device.id ?? devices.me
        guard from != id else { return }
        let hold = BackgroundHold("shortcut")
        defer { hold.end() }
        if let problem = await devices.transfer(to: id) { throw ActionError(problem) }
        if id == devices.me {
            // The server hands the music over a moment after it said yes.
            for _ in 0..<50 where !player.isPlaying { try await Task.sleep(for: .milliseconds(100)) }
            try await soundHere()
        }
    }

    /// This iPhone, then the others, open ones first.
    func deviceChoices() async -> [DeviceChoice] {
        guard signedIn else { return [.here] }
        _ = await devices.readyForAction()
        var known = devices.list
        if known.isEmpty, let api { known = (try? await api.devices()) ?? [] }
        return DeviceChoice.list(known, me: devices.me)
    }

    // MARK: The playing song

    func playingByAction() async throws -> (song: Track, playing: Bool, device: String) {
        try await readyForAction()
        let now = Playback(model: self)
        guard let song = now.track else { throw ActionError.nothingPlaying }
        return (song, now.isPlaying, now.deviceName ?? "This iPhone")
    }

    /// Likes the playing song the way the save button does: into Liked Songs or the chosen playlist.
    /// Answers with what to say.
    func likeByAction(_ what: LikeChoice) async throws -> String {
        defer { widgets?.publish() }
        return try await saveByAction(try await playingByAction().song, what)
    }

    /// `intoLiked`: into Liked Songs, whatever the save button fills.
    func saveByAction(_ song: Track, _ what: LikeChoice, intoLiked: Bool = false) async throws -> String {
        guard let api else { throw ActionError.signedOut }
        if !library.saveTargetLoaded || library.tree == nil { await library.refresh(api) }
        if likedTracks.isEmpty { await refreshLikes() }
        if library.saveTarget.target == "playlist", !intoLiked {
            guard let chosen = library.chosenSave else { throw ActionError("The playlist your save button uses isn’t loaded. Open Resonance once.") }
            let isIn = library.playlistsWith(song.id).contains(chosen.id)
            let add = switch what { case .toggle: !isIn; case .like: true; case .unlike: false }
            if add == isIn { return add ? "“\(song.title)” is already in \(chosen.name)" : "“\(song.title)” isn’t in \(chosen.name)" }
            if add { return try await addByAction([song], to: PlaylistChoice(id: chosen.id, name: chosen.name)) }
            guard await removeFromPlaylist(chosen.id, trackId: song.id) else { throw ActionError("Couldn’t remove it from \(chosen.name).") }
            return "Removed “\(song.title)” from \(chosen.name)"
        }
        let isLiked = likedTracks.contains(song.id)
        let like = switch what { case .toggle: !isLiked; case .like: true; case .unlike: false }
        if like == isLiked { return like ? "“\(song.title)” is already in Liked Songs" : "“\(song.title)” isn’t in Liked Songs" }
        do {
            _ = try await edits.run(Edits.like("track", song.id, like, label: "\(like ? "Liked" : "Unliked") “\(song.title)”"))
        } catch { throw ActionError("Couldn’t save it. \(error.localizedDescription)") }
        noteLikes([song.id], like)
        return like ? "Added “\(song.title)” to Liked Songs" : "Removed “\(song.title)” from Liked Songs"
    }

    func addPlayingByAction(to playlist: PlaylistChoice) async throws -> String {
        try await addByAction([try await playingByAction().song], to: playlist)
    }

    func addByAction(_ songs: [Track], to playlist: PlaylistChoice) async throws -> String {
        let what = songs.count == 1 ? "“\(songs[0].title)”" : "\(songs.count) songs"
        do {
            _ = try await edits.run(Edits.addToPlaylist(playlist.id, tracks: songs, label: "Added \(what) to \(playlist.name)"))
        } catch let error as APIError where error.code == "duplicate" {
            return "\(what) \(songs.count == 1 ? "is" : "are") already in \(playlist.name)"
        } catch {
            throw ActionError("Couldn’t add \(songs.count == 1 ? "it" : "them") to \(playlist.name). \(error.localizedDescription)")
        }
        libraryVersion += 1
        if let api { await library.refreshTree(api) }
        return "Added \(what) to \(playlist.name)"
    }

    /// The address to send to somebody: the song's song.link page, else the first service that has it.
    func actionLink(_ song: Track) async -> URL? {
        guard let api, let links = try? await library.links(api, "track", song.id) else { return nil }
        return (links.first { $0.service == "songlink" } ?? links.first).flatMap { URL(string: $0.url) }
    }

    // MARK: What can be picked

    func editablePlaylists() async -> [PlaylistChoice] {
        await loadTree()
        return library.playlists.filter { $0.readOnly != true }.map { PlaylistChoice(id: $0.id, name: $0.name) }
    }

    private func loadTree() async {
        if library.tree == nil, let api { await library.refresh(api) }
    }

    /// Everything of the library, a section for each kind. Mixes are the ones on Home.
    func musicChoices() async -> [(title: String, items: [MusicChoice])] {
        guard let api else { return [] }
        await loadTree()
        let home = try? await api.home()
        return MusicChoice.sections(playlists: library.playlists, mixes: MusicChoice.mixes(home), albums: library.albums, artists: library.artists)
    }

    /// The library first, then whatever else the server knows by that name.
    func musicChoices(matching search: String) async -> [MusicChoice] {
        let mine = await musicChoices().flatMap(\.items).filter { ActionText.matches($0.name, search) || ActionText.matches($0.detail ?? "", search) }
        guard let api, let found = try? await api.librarySearch(search) else { return mine }
        return MusicChoice.merged(mine, found)
    }

    /// The choice a shortcut was saved with. Without a connection it keeps working under a plain name.
    func musicChoice(_ id: String) async -> MusicChoice? {
        guard let (kind, itemId) = MusicChoice.parse(id), let api else { return nil }
        if kind == .liked { return .liked }
        await loadTree()
        do {
            switch kind {
            case .liked: return .liked
            case .playlist:
                if let p = library.playlist(itemId) { return MusicChoice(kind: .playlist, itemId: itemId, name: p.name) }
                return MusicChoice(kind: .playlist, itemId: itemId, name: try await api.playlist(itemId).name)
            case .album:
                if let a = library.albums.first(where: { $0.album.id == itemId }) { return .album(a.album) }
                return MusicChoice(kind: .album, itemId: itemId, name: try await api.album(itemId).title)
            case .artist:
                if let a = library.artists.first(where: { $0.artist.id == itemId }) { return MusicChoice(kind: .artist, itemId: itemId, name: a.artist.name) }
                return MusicChoice(kind: .artist, itemId: itemId, name: try await api.artist(itemId).name)
            case .mix: return MusicChoice(kind: .mix, itemId: itemId, name: try await api.mix(itemId).mix.title)
            }
        } catch let error as APIError where error.status == 404 {
            return nil
        } catch {
            return MusicChoice(kind: kind, itemId: itemId, name: kind.label)
        }
    }
}

nonisolated extension DeviceChoice {
    static func list(_ devices: [Device], me: String?) -> [DeviceChoice] {
        let others = devices.filter { $0.id != me && $0.canPlay }
        return [.here] + (others.filter(\.online) + others.filter { !$0.online }).map { DeviceChoice(id: $0.id, name: $0.name, symbol: $0.symbol) }
    }
}

nonisolated extension MusicChoice {
    /// The list as the player and the pages know it.
    var context: PlayContext { PlayContext(type: kind.rawValue, id: kind == .liked ? nil : itemId) }

    static func album(_ a: AlbumSummary) -> MusicChoice {
        MusicChoice(kind: .album, itemId: a.id, name: a.title, detail: "\(a.kindLabel) · \(a.artistLine)", artwork: a.artworkUrl)
    }

    /// Nil for what can't be picked: a search, the queue, a chart.
    init?(_ context: PlayContext, title: String?) {
        guard let kind = Kind(rawValue: context.type), let title, kind == .liked || context.id != nil else { return nil }
        self.init(kind: kind, itemId: context.id ?? "", name: title)
    }

    /// An album's artists, which its line in the list ends with.
    var artistName: String? {
        guard kind == .album, let detail, let dot = detail.range(of: " · ") else { return nil }
        return String(detail[dot.upperBound...])
    }

    static func playlist(_ p: PlaylistSummary) -> MusicChoice {
        MusicChoice(kind: .playlist, itemId: p.id, name: p.name, artwork: p.artwork)
    }

    static func artist(_ a: ArtistSummary) -> MusicChoice {
        MusicChoice(kind: .artist, itemId: a.id, name: a.name, artwork: a.artworkUrl)
    }

    /// The mixes on Home, each once.
    static func mixes(_ home: Home?) -> [Mix] {
        var seen = Set<String>()
        return (home?.sections ?? []).flatMap(\.items.items).compactMap { item in
            guard case .mix(let m) = item, seen.insert(m.id).inserted else { return nil }
            return m
        }
    }

    static func sections(playlists: [PlaylistSummary], mixes: [Mix], albums: [LikedAlbum], artists: [LikedArtist]) -> [(title: String, items: [MusicChoice])] {
        let all: [(title: String, items: [MusicChoice])] = [
            ("Playlists", [.liked] + told(playlists)),
            ("Mixes", mixes.map { MusicChoice(kind: .mix, itemId: $0.id, name: $0.title, artwork: $0.artworkUrls.first) }),
            ("Artists", artists.map { .artist($0.artist) }),
            ("Albums", albums.map { .album($0.album) }),
        ]
        return all.filter { !$0.items.isEmpty }
    }

    /// Playlists of the same name say how many songs they have, to tell them apart.
    private static func told(_ playlists: [PlaylistSummary]) -> [MusicChoice] {
        let names = Dictionary(grouping: playlists, by: { $0.name.lowercased() })
        return playlists.map { p in
            var choice = MusicChoice.playlist(p)
            if names[p.name.lowercased()]!.count > 1, let songs = p.trackCount { choice.detail = "Playlist · \(songs) \(songs == 1 ? "song" : "songs")" }
            return choice
        }
    }

    static func merged(_ mine: [MusicChoice], _ found: LibrarySearch) -> [MusicChoice] {
        var out = mine
        var seen = Set(mine.map(\.id))
        let more = found.playlists.map { MusicChoice.playlist($0) }
            + found.artists.map { MusicChoice.artist($0) }
            + found.albums.map { MusicChoice.album($0) }
        for choice in more where seen.insert(choice.id).inserted { out.append(choice) }
        return out
    }
}
