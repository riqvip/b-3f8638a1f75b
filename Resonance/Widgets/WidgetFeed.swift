import Foundation
import Observation
import OSLog
import WidgetKit

private nonisolated let widgetLog = Logger(subsystem: "com.riqvip.resonance", category: "widgets")

/// Writes what the widgets and Control Center show into the shared folder and has them drawn again.
final class WidgetFeed {
    private weak var model: AppModel?
    private let share: WidgetShare
    private let redraw: @MainActor ([String]) -> Void
    private var written: WidgetSong?
    /// Covers being fetched, so one song asks once.
    private var fetching: Set<String> = []
    private var library: Task<Void, Never>?

    init(model: AppModel, share: WidgetShare, redraw: @escaping @MainActor ([String]) -> Void = WidgetFeed.redraw) {
        self.model = model
        self.share = share
        self.redraw = redraw
        written = share.song()
        observeSong()
        observeLibrary()
    }

    static func redraw(_ kinds: [String]) {
        for kind in kinds {
            if kind.contains(".control.") { ControlCenter.shared.reloadControls(ofKind: kind) } else { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
        }
    }

    // MARK: The playing song

    private func observeSong() {
        withObservationTracking { _ = shown() } onChange: { [weak self] in
            Task { @MainActor in
                self?.publish()
                self?.observeSong()
            }
        }
    }

    /// The song on the device the app's own buttons act on.
    private func shown() -> (song: WidgetSong, cover: String?)? {
        guard let model, model.signedIn else { return nil }
        let now = Playback(model: model)
        guard let track = now.track else { return nil }
        let song = WidgetSong(id: track.id, title: track.title, artist: track.artistLine, color: ArtworkTint.adjustedHex(track.artworkColor),
                              playing: now.isPlaying && !now.isAsleep, device: now.deviceName, saved: model.isInSaveTarget(track.id))
        return (song, track.artworkUrl)
    }

    /// Called on every change, and by the actions before they end: iOS draws the widget right after.
    func publish() {
        guard let model, model.signedIn else { return }
        // Nothing yet after a start: the last song stays, but it isn't playing.
        guard var (song, path) = shown() else {
            if var last = written, last.playing {
                last.playing = false
                last.endsAt = nil
                write(last)
            }
            return
        }
        let now = Playback(model: model)
        if song.playing, now.repeatMode != .one, now.duration > 0 {
            song.endsAt = Date().addingTimeInterval(max(0, now.duration - now.position))
        }
        // The library and the likes aren't loaded at once after a start.
        let known = model.library.saveTargetLoaded && model.library.tree != nil && (model.library.saveTarget.target == "playlist" || !model.likedTracks.isEmpty)
        if !known, let written, written.id == song.id { song.saved = written.saved }
        if let path {
            let file = WidgetShare.file(path)
            if share.hasCover(file) { song.cover = file } else { fetchSongCover(path, file) }
        }
        write(song)
    }

    private func write(_ song: WidgetSong) {
        if let written, song.looksLike(written) { return }
        let was = written
        do { try share.write(song) } catch {
            widgetLog.error("could not write the song: \(error.localizedDescription, privacy: .public)")
            return
        }
        written = song
        redraw(was?.playing == song.playing ? [WidgetShare.Kind.nowPlaying] : [WidgetShare.Kind.nowPlaying, WidgetShare.Kind.playPause])
    }

    private func fetchSongCover(_ path: String, _ file: String) {
        guard fetching.insert(file).inserted else { return }
        let hold = BackgroundHold("widget cover")
        Task {
            defer { hold.end() }
            let kept = await keepCover(path, file)
            fetching.remove(file)
            // Without a cover now, the next change asks again.
            if kept { publish() }
        }
    }

    private func keepCover(_ path: String, _ file: String) async -> Bool {
        guard let data = await ImageLoader.shared.data(path, pixels: 512) else { return false }
        do { try share.write(cover: data, file) } catch {
            widgetLog.error("could not keep a cover: \(error.localizedDescription, privacy: .public)")
            return false
        }
        return true
    }

    /// The app is closed for good: nothing plays here any more.
    func closing() {
        guard var last = written, last.playing, last.device == nil else { return }
        last.playing = false
        last.endsAt = nil
        write(last)
    }

    /// Signed out: nothing of the library stays on the Home Screen.
    func clear() {
        library?.cancel()
        written = nil
        share.clear()
        redraw([WidgetShare.Kind.nowPlaying, WidgetShare.Kind.playlists, WidgetShare.Kind.playPause, WidgetShare.Kind.play])
    }

    // MARK: What can be picked

    /// Something may have been picked on a widget meanwhile.
    func cameForward() { refreshLibrary() }

    private func observeLibrary() {
        withObservationTracking {
            guard let library = model?.library else { return }
            _ = (library.tree, library.albums, library.artists)
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.refreshLibrary()
                self?.observeLibrary()
            }
        }
    }

    /// A moment later, so several changes in a row are written once.
    private func refreshLibrary() {
        library?.cancel()
        library = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await writeLibrary()
        }
    }

    func writeLibrary() async {
        guard let model, model.signedIn, model.library.tree != nil else { return }
        var picked = Set<String>()
        for widget in await Self.configured() {
            guard let settings = widget.widgetConfigurationIntent(of: PlaylistsWidgetSettings.self) else { continue }
            picked.formUnion(settings.picked.compactMap { $0?.id })
        }
        let sections = await model.musicChoices()
        var choices = sections.flatMap { section in section.items.map { (section.title, $0) } }
        // Picked from search: not in the library.
        for id in picked where !choices.contains(where: { $0.1.id == id }) {
            if let choice = await model.musicChoice(id) { choices.append(("More", choice)) }
        }
        guard !Task.isCancelled else { return }
        await write(choices)
        model.spotlight?.update(sections.flatMap(\.items))
        // Albums and artists are many: only the picked ones get their cover.
        let wanted = choices.filter { picked.contains($0.1.id) } + choices.filter { [.playlist, .mix].contains($0.1.kind) }.prefix(150)
        var added = false
        for (_, choice) in wanted {
            guard let path = choice.artwork else { continue }
            let file = WidgetShare.file(path)
            guard !share.hasCover(file) else { continue }
            guard !Task.isCancelled else { break }
            guard picked.contains(choice.id) || Downloads.allowCellular() || !Connectivity.shared.onCellular else { continue }
            if await keepCover(path, file) { added = true }
        }
        if added { await write(choices) }
        guard !Task.isCancelled else { return }
        let (share, song) = (share, written?.cover)
        await Task.detached(priority: .utility) {
            share.prune(keeping: Set(choices.compactMap { $0.1.artwork.map(WidgetShare.file) } + [song].compactMap { $0 }))
        }.value
    }

    private func write(_ choices: [(section: String, choice: MusicChoice)]) async {
        if await Self.write(choices, to: share) { redraw([WidgetShare.Kind.playlists, WidgetShare.Kind.play]) }
    }

    /// Whether there was something new to write. A file is looked for per line, so not on the main thread.
    @concurrent private nonisolated static func write(_ choices: [(section: String, choice: MusicChoice)], to share: WidgetShare) async -> Bool {
        let music = choices.map { section, choice in
            let file = choice.artwork.map(WidgetShare.file)
            return WidgetMusic(id: choice.id, name: choice.name, detail: choice.detail ?? choice.kind.label, section: section,
                               cover: file.flatMap { share.hasCover($0) ? $0 : nil })
        }
        guard music != share.music() else { return false }
        do { try share.write(music) } catch {
            widgetLog.error("could not write the library: \(error.localizedDescription, privacy: .public)")
            return false
        }
        return true
    }

    /// WidgetKit answers on its own thread, so this is made outside the main actor.
    private nonisolated static func configured() async -> [WidgetInfo] {
        await withCheckedContinuation { done in
            WidgetCenter.shared.getCurrentConfigurations { done.resume(returning: (try? $0.get()) ?? []) }
        }
    }
}

extension AppModel {
    /// Where the save button and Like Playing Song put a song: Liked Songs or the chosen playlist.
    func isInSaveTarget(_ trackId: String) -> Bool {
        guard library.saveTarget.target == "playlist" else { return isLiked(trackId) }
        return library.chosenSave.map { library.playlistsWith(trackId).contains($0.id) } ?? false
    }
}
