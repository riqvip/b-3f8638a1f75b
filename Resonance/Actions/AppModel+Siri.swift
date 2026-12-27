import AppIntents
import Foundation

/// What Siri's "play …" finds and does.
extension AppModel {
    /// "Play music": what was playing last goes on, else the list your save button fills.
    static let siriLastQueue = "last"

    func siriMusic(said: String) async throws -> [SiriMusic] {
        try await readyForAction(devices: false)
        guard let api else { throw ActionError.signedOut }
        let spoken = SpokenMusic(said)
        guard !spoken.words.isEmpty else { return try await siriAnything() }
        async let library = musicChoices()
        async let known = try? api.librarySearch(spoken.terms)
        let own = await library.flatMap(\.items)
        let found = await known
        var hits: [(score: Int, music: SiriMusic)] = []
        func add(_ score: Int?, _ music: SiriMusic) { if let score { hits.append((score, music)) } }
        // Of equal names yours comes first, then the kind meant most often.
        for choice in found.map({ MusicChoice.merged(own, $0) }) ?? own {
            let mine = own.contains { $0.id == choice.id } ? 2 : 0
            let (kind, before): (SpokenMusic.Kind, Int) = switch choice.kind {
            case .liked, .playlist: (.playlist, 6)
            case .artist: (.artist, 5)
            case .mix: (.playlist, 1)
            case .album: (.album, 2)
            }
            add(spoken.score(choice.name, artist: choice.artistName, kind: kind).map { $0 + before + mine }, SiriMusic(choice))
        }
        for song in found?.tracks ?? [] where !song.isUnavailable {
            add(spoken.score(song.title, artist: song.artistLine, kind: .song).map { $0 + 4 }, SiriMusic(song))
        }
        // Nothing here by that very name: YouTube Music has it, as in Search.
        if hits.allSatisfy({ $0.score < 90 }), connectivity.online, let online = try? await api.search(spoken.terms) {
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
        guard let api else { throw ActionError.signedOut }
        if music.id == Self.siriLastQueue {
            player.applyingRemote = true
            player.resume()
            player.applyingRemote = false
            return try await soundHere()
        }
        var song: Track?
        if case .song(let s) = music {
            do {
                if s.id.hasPrefix("video:") { song = try await api.resolve(videoId: String(s.id.dropFirst(6))) }
                else { song = try await api.tracksByAskedId([String(s.id.dropFirst(5))]).values.first }
            } catch let error as APIError { throw ActionError("Couldn’t load “\(s.title)”. \(error.message)") }
            guard song != nil else { throw ActionError("“\(s.title)” isn’t there any more.") }
        }
        if let queue {
            let songs: [Track] = if let song { [song] } else if let choice = await musicChoice(music.id) { try await actionSongs(choice) } else { [] }
            guard !songs.isEmpty else { throw ActionError("There is nothing to add to the queue.") }
            if queue == .next { player.playNext(songs) } else { player.addToQueue(songs) }
            return
        }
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
