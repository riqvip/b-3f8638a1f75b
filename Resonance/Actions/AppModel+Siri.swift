import AppIntents
import Foundation

/// What Siri's "play …" finds and does.
extension AppModel {
    /// "Play music": what was playing last goes on, else the list your save button fills.
    static let siriLastQueue = "last"

    /// `only`: the kind Siri needs, as when it asks which playlist a song goes to. `exact`: only what the
    /// library has by that very name.
    func siriMusic(said: String, only: SpokenMusic.Kind? = nil, exact: Bool = false) async throws -> [SiriMusic] {
        try await readyForAction(devices: false)
        guard let api else { throw ActionError.signedOut }
        var spoken = SpokenMusic(said)
        if let only { spoken.kind = only }
        guard !spoken.words.isEmpty else { return only == nil ? try await siriAnything() : [] }
        async let library = musicChoices()
        async let known = try? api.librarySearch(spoken.terms)
        let own = await library.flatMap(\.items)
        let found = await known
        var hits: [(score: Int, music: SiriMusic)] = []
        func add(_ score: Int?, _ music: SiriMusic) { if let score { hits.append((score, music)) } }
        // Of equal names yours comes first, then the kind meant most often.
        for choice in found.map({ MusicChoice.merged(own, $0) }) ?? own {
            // Mixes are listed there too, but nobody saved them.
            let mine = choice.kind != .mix && own.contains { $0.id == choice.id }
            let kind: SpokenMusic.Kind = switch choice.kind {
            case .liked, .playlist, .mix: .playlist
            case .artist: .artist
            case .album: .album
            }
            if let only, only != kind { continue }
            add(spoken.score(choice.name, artist: choice.artistName, kind: kind).map { $0 + SpokenMusic.rank(kind, mix: choice.kind == .mix, mine: mine) }, SiriMusic(choice))
        }
        let songs = only == nil || only == .song
        for song in found?.tracks ?? [] where songs && !song.isUnavailable {
            add(spoken.score(song.title, artist: song.artistLine, kind: .song).map { $0 + SpokenMusic.rank(.song, mine: isLiked(song.id)) }, SiriMusic(song))
        }
        // Nothing here by that very name: YouTube Music has it, as in Search.
        if exact { hits.removeAll { $0.score < 90 } }
        if songs, !exact, hits.allSatisfy({ $0.score < 90 }), connectivity.online, let online = try? await api.search(spoken.terms) {
            for (place, song) in online.results.items.compactMap({ if case .song(let s) = $0 { s } else { nil } }).enumerated() {
                // The first result is worth trusting also when Siri heard the name a little differently.
                let score = spoken.score(song.title, artist: song.artistLine, kind: .song) ?? (place == 0 ? 40 : nil)
                add(score.map { $0 + 1 }, SiriMusic(song))
            }
        }
        var seen = Set<String>()
        // `sorted` keeps no order among equals, so the place decides there.
        let best = hits.enumerated().sorted { ($0.element.score, -$0.offset) > ($1.element.score, -$1.offset) }.map(\.element.music)
        return Array(best.filter { seen.insert($0.id).inserted }.prefix(5))
    }

    func siriMusic(links: [URL]) async throws -> [SiriMusic] {
        try await readyForAction(devices: false)
        guard let api else { throw ActionError.signedOut }
        var out: [SiriMusic] = []
        for link in links.prefix(3) {
            guard let found = try? await api.send("GET", "/api/search/link?url=\(link.absoluteString.queryEscaped)", as: LinkResult.self) else { continue }
            if let song = found.track { out.append(SiriMusic(song)) }
            else if let album = found.album { out.append(SiriMusic(MusicChoice.album(album))) }
            else if let list = found.playlist { out.append(SiriMusic(MusicChoice(kind: .playlist, itemId: list.id, name: list.name))) }
            else if let artist = found.artist { out.append(SiriMusic(MusicChoice.artist(artist))) }
        }
        return out
    }

    func siriAnything() async throws -> [SiriMusic] {
        try await readyForAction(devices: false)
        if let song = player.current {
            return [.playlist(SiriPlaylist(id: Self.siriLastQueue, title: player.contextTitle ?? song.title, mix: false))]
        }
        if library.tree == nil, let api { await library.refresh(api) }
        let save = library.chosenSave.map { MusicChoice(kind: .playlist, itemId: $0.id, name: $0.name) }
        return [SiriMusic(save ?? .liked)]
    }

    /// The music behind IDs Siri kept.
    func siriMusic(_ ids: [String]) async -> [SiriMusic] {
        guard (try? await readyForAction(devices: false)) != nil, let api else { return [] }
        let songs = ids.filter { $0.hasPrefix("song:") }.map { String($0.dropFirst(5)) }
        let tracks = songs.isEmpty ? [:] : ((try? await api.tracksByAskedId(songs)) ?? [:])
        var out: [SiriMusic] = []
        for id in ids {
            if id.hasPrefix("song:") {
                if let song = tracks[String(id.dropFirst(5))] { out.append(SiriMusic(song)) }
            } else if id.hasPrefix("video:") {
                if let song = try? await api.resolve(videoId: String(id.dropFirst(6))) { out.append(SiriMusic(song)) }
            } else if id == Self.siriLastQueue {
                out += (try? await siriAnything()) ?? []
            } else if let choice = await musicChoice(id) {
                out.append(SiriMusic(choice))
            }
        }
        return out
    }

    /// Always on this iPhone, as Play Music unless told otherwise.
    func playForSiri(_ music: SiriMusic, shuffled: Bool, repeated: Bool, queue: SiriQueuePlace?) async throws {
        try await readyForAction(devices: false)
        if music.id == Self.siriLastQueue {
            player.applyingRemote = true
            player.resume()
            player.applyingRemote = false
            return try await soundHere()
        }
        let song: Track? = if case .song(let s) = music { try await siriSong(s) } else { nil }
        if let queue {
            let songs: [Track] = if let song { [song] } else if let choice = await musicChoice(music.id) { try await actionSongs(choice) } else { [] }
            guard !songs.isEmpty else { throw ActionError("There is nothing to add to the queue.") }
            if queue == .next { player.playNext(songs) } else { player.addToQueue(songs) }
            return
        }
        // "A station based on this song" often arrives as playing that song: it goes on, similar ones follow.
        if let song, player.isPlaying, player.current?.id == song.id { return try await stationForSiri(song) }
        if let song {
            guard player.isPlayableNow(song), !song.isUnavailable else { throw ActionError("“\(song.title)” can’t be played right now.") }
            if let me = devices.me { devices.focus(me) } else { devices.focusId = nil }
            player.applyingRemote = true
            // Alone, as a tap in Search plays it: similar songs follow.
            player.play([song], at: 0, context: PlayContext(type: "search"), title: nil)
            player.applyingRemote = false
            try await soundHere()
        } else {
            guard let choice = await musicChoice(music.id) else { throw ActionError("That isn’t in Resonance any more.") }
            try await playByAction(choice, on: .here, shuffled: shuffled)
        }
        if repeated { player.setRepeat(song == nil ? .all : .one) }
        widgets?.publish()
    }

    private func siriSong(_ song: SiriSong) async throws -> Track {
        // "This song" needs no server.
        if let playing = Playback(model: self).track, song.id == "song:\(playing.id)" { return playing }
        guard let api else { throw ActionError.signedOut }
        do {
            let found: Track? = if song.id.hasPrefix("video:") { try await api.resolve(videoId: String(song.id.dropFirst(6))) }
                else { try await api.tracksByAskedId([String(song.id.dropFirst(5))]).values.first }
            guard let found else { throw ActionError("“\(song.title)” isn’t there any more.") }
            return found
        } catch let error as APIError { throw ActionError("Couldn’t load “\(song.title)”. \(error.message)") }
    }

    // MARK: Besides playing

    /// The music a reminder told to Siri is about.
    func reminderTarget(said: SpokenReminder) async throws -> ReminderTarget {
        if said.playing { return ReminderTarget(try await playingByAction().song) }
        guard let music = try await siriMusic(said: said.music, exact: !said.sure).first else {
            throw ActionError(said.sure ? "I found no music called “\(said.music)”." : "Resonance only reminds you about music.")
        }
        if case .song(let song) = music { return ReminderTarget(try await siriSong(song)) }
        guard let choice = await musicChoice(music.id) else { throw ActionError("That isn’t in Resonance any more.") }
        return choice.reminder
    }

    func addForSiri(_ music: SiriMusic, to list: SiriPlaylist) async throws {
        try await readyForAction()
        let songs: [Track]
        switch music {
        case .song(let song): songs = [try await siriSong(song)]
        case .artist(let artist): throw ActionError("Say which song of \(artist.name) to add.")
        case .album, .playlist:
            guard let choice = await musicChoice(music.id) else { throw ActionError("That isn’t in Resonance any more.") }
            songs = try await actionSongs(choice)
        }
        guard !songs.isEmpty else { throw ActionError("There is nothing to add.") }
        if list.id == MusicChoice.liked.id {
            if songs.count == 1 {
                _ = try await saveByAction(songs[0], .like, intoLiked: true)
                return
            }
            let ids = songs.map(\.id).filter { !likedTracks.contains($0) }
            guard !ids.isEmpty else { return }
            do { _ = try await edits.run(Edits.like(ids, true, label: "Liked \(ids.count) songs")) }
            catch { throw ActionError("Couldn’t save them. \(error.localizedDescription)") }
            return noteLikes(ids, true)
        }
        var known = await editablePlaylists()
        if !known.contains(where: { list.id == "playlist:\($0.id)" }), let api {
            // Made since the library was last loaded, here or on another device.
            await library.refreshTree(api)
            known = await editablePlaylists()
        }
        guard let playlist = known.first(where: { list.id == "playlist:\($0.id)" }) else {
            throw ActionError("Nothing can be added to “\(list.title)”.")
        }
        // What is in it already stays as it is.
        let new = songs.filter { !library.playlistsWith($0.id).contains(playlist.id) }
        if !new.isEmpty { _ = try await addByAction(new, to: playlist) }
    }

    /// Likes a song the way the save button does; albums and artists go to the library.
    func saveForSiri(_ music: SiriMusic, _ like: Bool) async throws {
        try await readyForAction()
        switch music {
        case .song(let song):
            let song = try await siriSong(song)
            _ = try await saveByAction(song, like ? .like : .unlike)
        case .album(let album): try await saveForSiri("album", album.id, album.title, like)
        case .artist(let artist): try await saveForSiri("artist", artist.id, artist.name, like)
        case .playlist(let list): throw ActionError("“\(list.title)” is a playlist. Only songs, albums and artists can be liked.")
        }
    }

    private func saveForSiri(_ kind: String, _ choice: String, _ name: String, _ like: Bool) async throws {
        guard let id = MusicChoice.parse(choice)?.itemId else { throw ActionError("That isn’t in Resonance any more.") }
        do { _ = try await edits.run(Edits.like(kind, id, like, label: "\(like ? "Liked" : "Unliked") “\(name)”")) }
        catch { throw ActionError("Couldn’t save it. \(error.localizedDescription)") }
        libraryVersion += 1
        await refreshLikes()
        if let api { await library.refresh(api) }
    }

    /// The playing song goes on, on whichever device it plays, and similar ones follow it.
    func stationForSiri(_ playing: Track? = nil) async throws {
        let song = if let playing { playing } else { try await playingByAction().song }
        guard let api else { throw ActionError.signedOut }
        let hold = BackgroundHold("station")
        defer { hold.end() }
        let picks: [Track]
        do { picks = try await api.radio(seedTrack: song.id, exclude: [song.id]).filter { $0.id != song.id } }
        catch let error as APIError { throw ActionError("Couldn’t load similar songs. \(error.message)") }
        guard !picks.isEmpty else { throw ActionError("There are no songs like “\(song.title)” yet.") }
        let now = Playback(model: self)
        // Another song was started while they loaded.
        guard now.track?.id == song.id else { return }
        player.continueFrom(picks, at: 0, context: PlayContext(type: "radio", id: song.id), title: "\(song.title) Radio")
        if !now.isPlaying { try await playPauseByAction(.play) }
        widgets?.publish()
    }

    /// Tells iOS which list was started in the app. It learns from that what to offer in Siri
    /// Suggestions and which app "play …" is meant for; what an action starts it knows by itself.
    func tellSiri(_ context: PlayContext, title: String?) {
        guard let choice = MusicChoice(context, title: title) else { return }
        var spoken = SiriPlayAction()
        spoken.audioEntity = SiriMusic(choice)
        spoken.playbackAttributes = player.shuffle ? [.shuffle] : []
        IntentDonationManager.shared.donate(intent: PlayMusicAction(choice))
        IntentDonationManager.shared.donate(intent: spoken)
    }
}
