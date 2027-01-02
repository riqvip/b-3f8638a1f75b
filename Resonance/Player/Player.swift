import AVFoundation
import MediaPlayer
import OSLog
import SwiftUI

nonisolated let playerLog = Logger(subsystem: "com.riqvip.resonance", category: "player")

enum RepeatMode: String, Codable, Sendable { case off, all, one }

/// What the player hands to the devices hub instead of playing here, while you control
/// another device (Devices 2.0: taps follow the music).
enum Forward {
    case play([Track], index: Int, context: PlayContext?, title: String?)
    case queue([Track], next: Bool)
    case continueFrom([Track], index: Int, context: PlayContext?, title: String?)
}

/// The phone's own player: the queue, AVPlayer streaming the server's AAC files, the lock screen,
/// and playback events like the web player sends.
@Observable
final class Player {
    struct Entry: Identifiable, Hashable {
        let uid: String
        let track: Track
        /// Position in the list as it was started, for turning shuffle off again. A song added in
        /// between has one in between.
        let seq: Double
        var queued: Bool
        var autoplay: Bool = false
        var id: String { uid }
    }

    private(set) var entries: [Entry] = []
    private(set) var index: Int = -1
    private(set) var isPlaying = false
    private(set) var isBuffering = false
    private(set) var position: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var shuffle = false
    private(set) var repeatMode: RepeatMode = .off
    private(set) var context: PlayContext?
    private(set) var contextTitle: String?
    private(set) var failure: SongFailure?
    var errorMessage: String? { failure?.message }
    var normalize = UserDefaults.standard.object(forKey: "normalize") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(normalize, forKey: "normalize")
            applyVolume()
            if !applyingSyncedPreferences { onNormalizeChange?(normalize) }
        }
    }
    var autoplay = UserDefaults.standard.object(forKey: "autoplay") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(autoplay, forKey: "autoplay")
            if autoplay { topUp() }
            if !applyingSyncedPreferences { onAutoplayChange?(autoplay) }
        }
    }
    /// Blend the end of a song into the next, 0 (off, gapless) to 12 s, like the web's slider.
    var crossfadeMs = UserDefaults.standard.integer(forKey: "crossfadeMs") {
        didSet {
            UserDefaults.standard.set(crossfadeMs, forKey: "crossfadeMs")
            if crossfadeMs == 0 { clearStaged() }
            if !applyingSyncedPreferences { onCrossfadeChange?(crossfadeMs) }
        }
    }
    @ObservationIgnored var onAutoplayChange: ((Bool) -> Void)?
    @ObservationIgnored var onNormalizeChange: ((Bool) -> Void)?
    @ObservationIgnored var onCrossfadeChange: ((Int) -> Void)?
    @ObservationIgnored private var applyingSyncedPreferences = false

    func applySyncedPreferences(autoplay: Bool?, normalize: Bool?, crossfadeMs: Int?) {
        applyingSyncedPreferences = true
        defer { applyingSyncedPreferences = false }
        if let autoplay, self.autoplay != autoplay { self.autoplay = autoplay }
        if let normalize, self.normalize != normalize { self.normalize = normalize }
        if let crossfadeMs {
            let clamped = max(0, min(12_000, crossfadeMs))
            if self.crossfadeMs != clamped { self.crossfadeMs = clamped }
        }
    }
    var eqEnabled = UserDefaults.standard.bool(forKey: "eqEnabled") {
        didSet { UserDefaults.standard.set(eqEnabled, forKey: "eqEnabled"); applyEQ() }
    }
    var eqGains: [Int] = (UserDefaults.standard.array(forKey: "eqGains") as? [Int]).flatMap { $0.count == 10 ? $0 : nil } ?? Array(repeating: 0, count: 10) {
        didSet { UserDefaults.standard.set(eqGains, forKey: "eqGains"); applyEQ() }
    }
    var eqPreset: String? { Equalizer.preset(for: eqGains) }
    /// The player's own volume (another device can set it), on top of the phone's.
    private(set) var volume: Double = UserDefaults.standard.object(forKey: "volume") as? Double ?? 1
    private(set) var muted = false
    /// Bumped on every change another device should hear about (queue, settings).
    private(set) var revision = 0
    /// Minutes left on the sleep timer, or "end of song".
    private(set) var sleepAt: Date?
    private(set) var sleepAtEndOfSong = false

    var current: Track? { entries[safe: index]?.track }
    var currentEntry: Entry? { entries[safe: index] }
    /// Songs added by hand that play next.
    var upNext: [Entry] { Array(entries.dropFirst(index + 1).prefix { $0.queued }) }
    /// The rest of the list that is playing.
    var nextFrom: [Entry] { Array(entries.dropFirst(index + 1).drop { $0.queued }) }
    var history: [Entry] { index > 0 ? Array(entries.prefix(index)) : [] }

    @ObservationIgnored var api: API?
    @ObservationIgnored let outbox = Outbox()
    @ObservationIgnored var downloads: Downloads?
    /// Set by the devices hub: returns true when it sent the action to another device.
    @ObservationIgnored var forward: ((Forward) -> Bool)?
    /// Shows a short message on this iPhone.
    @ObservationIgnored var say: (String) -> Void = { _ in }
    /// The same message on the devices that show this iPhone's music.
    @ObservationIgnored var announce: (String) -> Void = { _ in }
    /// Songs skipped by themselves since one last played.
    @ObservationIgnored private var autoSkips = 0
    /// A lock screen or headphone button. While this iPhone controls another device the
    /// button goes there instead (RemoteNowPlaying, batch 25).
    enum RemoteKey { case play, pause, toggle, next, previous, seek(Double) }
    @ObservationIgnored var remoteTransport: ((RemoteKey) -> Bool)?
    /// The lock screen card shows another device's song meanwhile: leave it alone.
    @ObservationIgnored var nowPlayingOwnedElsewhere = false
    /// While the hub applies a command from another device (never forwarded again).
    @ObservationIgnored var applyingRemote = false
    /// A list was started in the app itself, not by another device or an action.
    @ObservationIgnored var startedByHand: ((PlayContext, String?) -> Void)?
    /// Playing along with another device (Play together): no playback events of its own.
    @ObservationIgnored var following = false
    /// Where a restored queue starts when it is played.
    @ObservationIgnored private var resumeAt: TimeInterval?
    /// A new item is being prepared or replaced; don't report the previous item's time meanwhile.
    @ObservationIgnored private var loading = false
    /// Target of an in-flight seek (a restored queue or a seek); reported until it completes.
    @ObservationIgnored private var pendingPosition: TimeInterval?
    /// Another device has the music: keep the lock screen card cleared until this phone plays.
    @ObservationIgnored private var nowPlayingSuppressed = false
    /// Two players take turns, so the next song can start while this one fades out (crossfade).
    @ObservationIgnored private let decks = [AVPlayer(), AVPlayer()]
    @ObservationIgnored private var deck = 0
    /// The player of the current song.
    private var av: AVPlayer { decks[deck] }
    @ObservationIgnored private var timeObservers: [Any] = []
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var controlObservations: [NSKeyValueObservation] = []
    /// The next song, loaded and silent on the other player, ready to fade in.
    @ObservationIgnored private var staged: (uid: String, item: AVPlayerItem, loudness: Loudness, duration: Double?)?
    @ObservationIgnored private var staging = false
    /// The staged song that starts by itself when this one is over.
    @ObservationIgnored private var scheduled: String?
    @ObservationIgnored private var scheduling = false
    @ObservationIgnored private var stageFailed: (uid: String, at: Date)?
    /// The song fading out after a crossfade, and its fade.
    @ObservationIgnored private var outgoing: AVPlayer?
    @ObservationIgnored private var outgoingFade: Task<Void, Never>?
    @ObservationIgnored private var loadToken = 0
    @ObservationIgnored private var gain: Float = 1
    @ObservationIgnored private var fade: Task<Void, Never>?
    @ObservationIgnored private var prepared: [String: PrepareResult] = [:]
    @ObservationIgnored private var listen: (id: String, trackId: String, started: Bool, lastProgress: Date)?
    @ObservationIgnored private var loudness = Loudness()
    @ObservationIgnored private var demoClock: Task<Void, Never>?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored private var nextSeq = 0
    /// Entries that have played (by uid), so shuffle knows which earlier songs were skipped over.
    @ObservationIgnored private var played = Set<String>()
    @ObservationIgnored private var artworkFor: String?
    @ObservationIgnored private var autoplayTask: Task<Void, Never>?
    /// The last song is over and the music goes on as soon as autoplay's picks are here.
    @ObservationIgnored private var playWhenPicked = false
    /// Goes up with everything that starts music, to tell whether something was started since.
    @ObservationIgnored private(set) var starts = 0
    @ObservationIgnored private var stallWatch: Task<Void, Never>?
    /// A station whose first song plays while the rest is on its way: autoplay waits for them.
    @ObservationIgnored var awaitingSongs = false { didSet { if !awaitingSongs { topUp() } } }
    /// The current item plays the file on this phone, not the server's stream.
    @ObservationIgnored private var playingLocal = false

    static let pauseFade: Double = 0.2

    init() {
        for (i, player) in decks.enumerated() {
            player.automaticallyWaitsToMinimizeStalling = true
            timeObservers.append(player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
                MainActor.assumeIsolated { if let self, self.deck == i { self.tick(time.seconds) } }
            })
            controlObservations.append(Self.observeWaiting(player) { [weak self] waiting in
                Task { @MainActor in if let self, self.deck == i { self.waitingChanged(waiting) } }
            })
        }
        EQSettings.shared.set(enabled: eqEnabled, gains: eqGains)
        setUpRemoteCommands()
        observeSession()
    }

    var isDemo: Bool { api?.demo != nil }

    /// Sound really comes out: not loading, waiting, or refused by iOS.
    var isSounding: Bool { isPlaying && (isDemo || (!loading && av.timeControlStatus == .playing)) }

    // MARK: Starting lists

    /// Plays a list. `start` is the row that was tapped; nil means the list's play button, which
    /// with shuffle on begins anywhere.
    func play(_ tracks: [Track], at start: Int? = nil, context: PlayContext?, title: String?, shuffled: Bool? = nil) {
        if !applyingRemote, let forward, forward(.play(tracks, index: start ?? 0, context: context, title: title)) { return }
        let playable = tracks.enumerated().filter { !$0.element.isUnavailable && isPlayableNow($0.element) }
        guard !playable.isEmpty else { return }
        starts += 1
        playWhenPicked = false
        endPlay(reason: "skip")
        nextSeq = 0
        played = []
        var list = playable.map { makeEntry($0.element, queued: false) }
        if let s = shuffled { shuffle = s }
        var startIndex = start.flatMap { s in playable.firstIndex { $0.offset >= s } } ?? 0
        if shuffle {
            if start != nil {
                let first = list.remove(at: startIndex)
                list.shuffle()
                list.insert(first, at: 0)
            } else {
                list.shuffle()
            }
            startIndex = 0
        }
        entries = list
        index = startIndex
        self.context = context
        contextTitle = title
        isPlaying = true
        resumeAt = nil
        nowPlayingSuppressed = false
        bump()
        load(resetPosition: true)
        if !applyingRemote, let context { startedByHand?(context, title) }
    }

    func playNext(_ tracks: [Track]) {
        if !applyingRemote, let forward, forward(.queue(tracks, next: true)) { return }
        let songs = tracks.filter { !$0.isUnavailable }
        guard !songs.isEmpty else { return }
        if index < 0 { return play(tracks, context: PlayContext(type: "queue"), title: nil) }
        entries.insert(contentsOf: queuedEntries(songs, at: index + 1), at: index + 1)
        bump()
        if !applyingRemote { Haptics.success() }
    }

    func addToQueue(_ tracks: [Track]) {
        if !applyingRemote, let forward, forward(.queue(tracks, next: false)) { return }
        let songs = tracks.filter { !$0.isUnavailable }
        guard !songs.isEmpty else { return }
        if index < 0 { return play(tracks, context: PlayContext(type: "queue"), title: nil) }
        let at = index + 1 + upNext.count
        entries.insert(contentsOf: queuedEntries(songs, at: at), at: at)
        bump()
        if !applyingRemote { Haptics.success() }
    }

    /// More songs for the list that is playing, behind what is left of it and before autoplay's.
    func extend(_ tracks: [Track]) {
        let songs = tracks.filter { !$0.isUnavailable }
        guard !songs.isEmpty, index >= 0 else { return }
        let at = entries.indices.dropFirst(index + 1).first { entries[$0].autoplay } ?? entries.count
        entries.insert(contentsOf: songs.map { makeEntry($0, queued: false) }, at: at)
        bump()
        prefetchNext()
    }

    /// Songs placed right before an upcoming one (another device dropped them there, or undid
    /// a removal), joining "Next in queue" when `queued`.
    func insert(_ tracks: [Track], before uid: String, queued: Bool) {
        let songs = tracks.filter { !$0.isUnavailable }
        guard !songs.isEmpty, let at = entries.firstIndex(where: { $0.uid == uid }), at > index else { return }
        entries.insert(contentsOf: queuedEntries(songs, at: at, queued: queued), at: at)
        bump()
    }

    func remove(_ uid: String) {
        guard let i = entries.firstIndex(where: { $0.uid == uid }), i != index else { return }
        entries.remove(at: i)
        if i < index { index -= 1 }
        bump()
    }

    /// Moves one upcoming song before another (nil: to the end), optionally into or out of
    /// "Next in queue" (a command from another device).
    func move(uid: String, before: String?, queued: Bool?) {
        guard let from = entries.firstIndex(where: { $0.uid == uid }), from > index else { return }
        // "Before itself" (dropped just above its own row on another device) means before the
        // song that follows it, not the end of the queue.
        let target = before == uid ? entries.dropFirst(from + 1).first?.uid : before
        var entry = entries.remove(at: from)
        if let queued { entry.queued = queued }
        let to = target.flatMap { b in entries.firstIndex { $0.uid == b } }.map { max($0, index + 1) } ?? entries.count
        if queued != true {
            // It joins the songs it was dropped among: the list's or autoplay's.
            if let next = entries[safe: to], !next.queued, !next.autoplay {
                entry.autoplay = false
            } else if to - 1 > index, let previous = entries[safe: to - 1], previous.autoplay, !previous.queued {
                entry.autoplay = true
            }
        }
        entries.insert(entry, at: to)
        bump()
    }

    /// The songs after the current one.
    var upcoming: [Entry] { Array(entries.dropFirst(index + 1)) }

    func jump(to uid: String) {
        guard let i = entries.firstIndex(where: { $0.uid == uid }) else { return }
        starts += 1
        playWhenPicked = false
        endPlay(reason: "skip")
        // Hand-queued songs that were skipped over are dropped, as on the web.
        let skipped = entries[(index + 1)..<max(index + 1, i)].filter(\.queued).map(\.uid)
        index = i
        entries.removeAll { skipped.contains($0.uid) }
        index = entries.firstIndex(where: { $0.uid == uid }) ?? index
        isPlaying = true
        bump()
        load(resetPosition: true)
    }

    /// Everything after the current song goes (another device's "clear queue").
    func clearUpcoming() {
        entries = Array(entries.prefix(index + 1))
        bump()
    }

    /// Replaces the queue with songs sent from another device or restored from disk, at a
    /// position, playing or paused. `queued` marks hand-queued songs, `order` the unshuffled
    /// order of each entry.
    func loadQueue(_ tracks: [Track], uids: [String]? = nil, index start: Int, context: PlayContext?, title: String?,
                   position: TimeInterval, play: Bool, queued: [Bool]? = nil, order: [Double]? = nil,
                   autoplay: [Bool]? = nil) {
        guard !tracks.isEmpty else { return }
        starts += 1
        playWhenPicked = false
        endPlay(reason: "skip")
        entries = tracks.enumerated().map { i, t in
            Entry(uid: uids?[safe: i] ?? UUIDv7.make(), track: t, seq: order?[safe: i] ?? Double(i), queued: queued?[safe: i] ?? false,
                  autoplay: autoplay?[safe: i] ?? false)
        }
        nextSeq = Int((entries.map(\.seq).max() ?? 0).rounded(.up)) + 1
        index = max(0, min(start, entries.count - 1))
        // The other device's history is its own; its earlier songs count as played.
        played = Set(entries.prefix(index).map(\.uid))
        self.context = context
        contextTitle = title
        isPlaying = play
        self.position = max(0, position)
        nowPlayingSuppressed = false
        bump()
        if play {
            resumeAt = nil
            load(resetPosition: false)
        } else {
            // Ready to continue, but never starts by itself.
            av.replaceCurrentItem(with: nil)
            resumeAt = position
            duration = current?.duration ?? 0
            newPlay()
            updateNowPlaying()
        }
    }

    /// Continue from here (another device): the current song finishes, songs queued by hand
    /// stay first, then the list from `start` replaces the rest.
    func continueFrom(_ tracks: [Track], at start: Int, context: PlayContext?, title: String?) {
        guard !tracks.isEmpty else { return }
        // On the device this iPhone controls, as the web does (it continued here before, batch 25).
        if !applyingRemote, let forward, forward(.continueFrom(tracks, index: start, context: context, title: title)) { return }
        if index < 0 { return play(tracks, at: start, context: context, title: title) }
        starts += 1
        let history = entries.prefix(index).filter { $0.queued || played.contains($0.uid) }
        let kept = history + [entries[index]] + upNext
        // The list's earlier songs go behind everything as skipped over, like after a tap on that song,
        // so turning shuffle on takes the whole list (web `continueWith`).
        let earlier = tracks.prefix(start).filter { !$0.isUnavailable }
        let first = (kept.map(\.seq).min() ?? 0) - Double(earlier.count)
        let before = earlier.enumerated().map { i, t in Entry(uid: UUIDv7.make(), track: t, seq: first + Double(i), queued: false) }
        var rest = tracks.dropFirst(start).map { makeEntry($0, queued: false) }
        if shuffle, !rest.isEmpty {
            let chosen = rest.removeFirst()
            entries = kept + [chosen] + (before + rest).shuffled()
            index = history.count
        } else {
            entries = before + kept + rest
            index = before.count + history.count
        }
        self.context = context
        contextTitle = title
        bump()
    }

    func setVolume(_ value: Double) {
        volume = max(0, min(1, value))
        UserDefaults.standard.set(volume, forKey: "volume")
        if volume > 0 { muted = false }
        applyVolume()
        bump()
    }

    func setMuted(_ on: Bool) {
        muted = on
        applyVolume()
        bump()
    }

    func setRepeat(_ mode: RepeatMode) {
        repeatMode = mode
        bump()
    }

    /// Takes over shuffle from another device without reordering (the queue came in order).
    func adoptShuffle(_ on: Bool) {
        shuffle = on
        bump()
    }

    /// Nudges the speed to stay in step with a group's leader.
    func setRate(_ rate: Float) {
        guard !isDemo, isPlaying else { return }
        if abs(av.rate - rate) > 0.001 { av.rate = rate }
    }

    /// The file on this phone with the song playing now; nil when there is none. A song that was
    /// downloaded while it streamed keeps streaming until it is started again, but has its file.
    var playingFile: URL? {
        guard !isDemo else { return nil }
        if let url = (av.currentItem?.asset as? AVURLAsset)?.url, url.isFileURL { return url }
        return currentEntry.flatMap { downloads?.local($0.track.id)?.url }
    }

    /// Where playback really is now (the time observer only ticks four times a second).
    var livePosition: TimeInterval {
        guard !isDemo, isPlaying else { return position }
        if let pending = pendingPosition { return pending }
        guard !loading, av.currentItem != nil else { return position }
        let t = av.currentTime().seconds
        return t.isFinite ? t : position
    }

    /// How far the speakers run behind the engine, for playing in step with other devices.
    var outputLatency: TimeInterval { AVAudioSession.sharedInstance().outputLatency }

    private func bump() { revision &+= 1 }

    /// Offline, only downloaded songs play.
    func isPlayableNow(_ track: Track) -> Bool {
        guard let downloads, api?.demo == nil, !Connectivity.shared.online else { return true }
        return downloads.isStored(track.id)
    }

    private func makeEntry(_ track: Track, queued: Bool) -> Entry {
        nextSeq += 1
        return Entry(uid: UUIDv7.make(), track: track, seq: Double(nextSeq), queued: queued)
    }

    /// Songs put into the queue at `at`. In the list's own order they belong right behind the song
    /// before them, so turning shuffle off leaves what hasn't played ahead (`seqsAfter` on the web).
    private func queuedEntries(_ tracks: [Track], at: Int, queued: Bool = true) -> [Entry] {
        let base = entries[safe: at - 1]?.seq ?? Double(nextSeq)
        let following = entries.map(\.seq).filter { $0 > base }.min()
        if following == nil { nextSeq = Int(base.rounded(.up)) + tracks.count }
        return tracks.enumerated().map { i, t in
            let seq = following.map { base + ($0 - base) * Double(i + 1) / Double(tracks.count + 1) } ?? base + Double(i + 1)
            return Entry(uid: UUIDv7.make(), track: queued ? t.onItsOwn : t, seq: seq, queued: queued)
        }
    }

    // MARK: Controls

    func toggle() { isPlaying ? pause() : resume() }

    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        // A song that is still loading hasn't been heard: there is nothing to pause.
        if listen?.started == true { emit("pause") }
        stopOutgoing()
        fadeOut { [weak self] in self?.av.pause() }
        stopDemoClock()
        updateNowPlaying()
    }

    func resume() {
        guard current != nil else { return }
        isPlaying = true
        nowPlayingSuppressed = false
        if let at = resumeAt { resumeAt = nil; position = at }
        // The song is on its way and starts by itself when it's here.
        if loading && !isDemo { updateNowPlaying(); return }
        if av.currentItem == nil && !isDemo { load(resetPosition: false); return }
        if listen?.started == true { emit("resume") }
        startAudio()
        updateNowPlaying()
    }

    /// Another device has the music now (a transfer, or it started playing): stop our sound,
    /// clear the lock screen card and let the audio session go. The queue stays for later.
    func yieldToAnotherDevice() {
        let at = livePosition
        if isPlaying {
            isPlaying = false
            position = at
            emit("pause")
        }
        stopOutgoing()
        fade?.cancel()
        fade = nil
        av.pause()
        stopDemoClock()
        loading = false
        pendingPosition = nil
        artworkFor = nil
        nowPlayingSuppressed = true
        // Controlling the device that took over: the card and the session show its song now.
        if nowPlayingOwnedElsewhere { return }
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = nil
        center.playbackState = .stopped
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func next() {
        guard index >= 0 else { return }
        Haptics.tap()
        endPlay(reason: "skip")
        advance(manual: true)
    }

    func previous() {
        guard index >= 0 else { return }
        Haptics.tap()
        if position > 3 || index == 0 {
            seek(to: 0)
            return
        }
        endPlay(reason: "skip")
        index -= 1
        bump()
        isPlaying = true
        load(resetPosition: true)
    }

    /// 30 s into the song, or in a short one its last 3 s, and back to its first 3 s.
    nonisolated static func startsOver(from: TimeInterval, to: TimeInterval, duration: TimeInterval) -> Bool {
        from >= (duration > 0 ? min(30, duration - 3) : 30) && to < 3
    }

    func seek(to seconds: TimeInterval) {
        let target = max(0, min(seconds, duration > 0 ? duration - 0.5 : seconds))
        if listen?.started == true, Self.startsOver(from: position, to: target, duration: duration) {
            // Back to the start after a real listen is a new play, as on the web and on Spotify.
            endPlay(reason: "restart")
            newPlay()
            listen?.started = true
            emit("play_start", extra: EventExtra(tz: TimeZone.current.identifier), at: target)
        } else if listen?.started == true {
            emit("seek", extra: EventExtra(fromMs: Int(position * 1000), toMs: Int(target * 1000)), at: target)
        }
        position = target
        // Still on its way: it starts from there.
        if loading && !isDemo {
            resumeAt = nil
            updateNowPlaying()
            return
        }
        // A seek before the first play wins over the restored queue's saved spot.
        resumeAt = nil
        stopOutgoing()
        if !isDemo {
            pendingPosition = target
            av.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.pendingPosition == target else { return }
                    self.pendingPosition = nil
                }
            }
        }
        updateNowPlaying()
    }

    /// As in Spotify: turning shuffle on mid-list keeps the songs that played behind the current
    /// one and shuffles the ones skipped over together with the rest. Starting an album at its
    /// 11th song left only two songs to shuffle, so the button seemed to do nothing (0.40).
    /// Hand-queued songs stay next and autoplay stays last; turning it off restores list order.
    func toggleShuffle() {
        Haptics.selection()
        shuffle.toggle()
        guard let current = currentEntry else { bump(); return }
        let queued = upNext
        let others = entries.enumerated()
            .filter { $0.offset != index && !($0.offset > index && $0.element.queued) }
            .map(\.element)
        if shuffle {
            let history = entries.prefix(index).filter { played.contains($0.uid) }
            let kept = Set(history.map(\.uid))
            let autoplay = others.filter { $0.autoplay && !kept.contains($0.uid) }
            let pool = others.filter { !$0.autoplay && !kept.contains($0.uid) }
            entries = history + [current] + queued + pool.shuffled() + autoplay
            index = history.count
        } else {
            let sorted = others.sorted { $0.seq < $1.seq }
            // Songs queued by hand are used up once played: they stay behind.
            let behind: (Entry) -> Bool = { $0.seq < current.seq || ($0.queued && self.played.contains($0.uid)) }
            let before = sorted.filter(behind)
            entries = before + [current] + queued + sorted.filter { !behind($0) }
            index = before.count
        }
        bump()
    }

    func cycleRepeat() {
        Haptics.selection()
        repeatMode = switch repeatMode { case .off: .all; case .all: .one; case .one: .off }
        bump()
    }

    func setSleep(minutes: Int?) { setSleep(seconds: minutes.map { Double($0) * 60 }) }

    func setSleep(seconds: Double?) {
        sleepTask?.cancel()
        sleepAtEndOfSong = false
        sleepAt = nil
        bump()
        guard let seconds else { return }
        sleepAt = Date().addingTimeInterval(seconds)
        sleepTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.pause()
            self?.sleepAt = nil
            self?.bump()
        }
    }

    func sleepAtEnd() {
        setSleep(seconds: nil)
        sleepAtEndOfSong = true
        bump()
    }

    // MARK: Loading and the engine

    private func advance(manual: Bool) {
        if repeatMode == .one && !manual {
            seek(to: 0)
            newPlay()
            startAudio()
            return
        }
        if index + 1 < entries.count {
            // Hand-queued songs are used up once played.
            index += 1
            bump()
            isPlaying = true
            load(resetPosition: true)
        } else if repeatMode == .all, !entries.isEmpty {
            index = 0
            bump()
            isPlaying = true
            load(resetPosition: true)
        } else if autoplay, !following, let last = entries.last {
            // Usually the picks came while the song played (`topUp`); else the music goes on with
            // the first one as soon as they are here.
            playWhenPicked = true
            isBuffering = !isDemo
            fetchAutoplay(after: last)
        } else {
            stopAtEnd()
        }
    }

    private func stopAtEnd() {
        playWhenPicked = false
        isPlaying = false
        isBuffering = false
        av.pause()
        stopDemoClock()
        updateNowPlaying()
    }

    /// Asks for autoplay's songs while there is still something to play: at the end it would be
    /// silent until they come, and iOS suspends an app that plays nothing.
    private func topUp() {
        guard autoplay, !awaitingSongs, repeatMode == .off, !following, !isDemo, isPlaying, entries.count - 1 - index < 3, let last = entries.last else { return }
        fetchAutoplay(after: last)
    }

    /// Radio for the last song, 30 songs at a time like the web, put behind it.
    private func fetchAutoplay(after last: Entry) {
        guard let api, autoplayTask == nil else { return }
        let exclude = Array(entries.suffix(500).map(\.track.id))
        autoplayTask = Task { [weak self] in
            let hold = BackgroundHold("autoplay")
            defer { hold.end() }
            let tracks = try? await api.radio(seedTrack: last.track.id, exclude: exclude)
            guard let self else { return }
            self.autoplayTask = nil
            // The queue changed while they loaded: another list, or songs added behind it.
            guard self.entries.last?.uid == last.uid else {
                if self.playWhenPicked { self.playWhenPicked = false; self.advance(manual: true) } else { self.topUp() }
                return
            }
            guard let tracks, !tracks.isEmpty else {
                if self.playWhenPicked { return self.stopAtEnd() }
                // Busy, or no signal: again in a while, well before most songs are over.
                try? await Task.sleep(for: .seconds(30))
                self.topUp()
                return
            }
            self.entries += tracks.map { var e = self.makeEntry($0, queued: false); e.autoplay = true; return e }
            self.bump()
            if self.playWhenPicked {
                self.playWhenPicked = false
                self.advance(manual: true)
            } else {
                self.prefetchNext()
            }
        }
    }

    private func load(resetPosition: Bool, keepListen: Bool = false) {
        guard let entry = currentEntry else { return }
        played.insert(entry.uid)
        guard let api else { return }
        if !keepListen { loadToken += 1 }
        let token = loadToken
        failure = nil
        if resetPosition { position = 0; resumeAt = nil }
        pendingPosition = nil
        loading = true
        duration = entry.track.duration
        if !keepListen || listen == nil { newPlay() }
        updateNowPlaying()
        stopOutgoing()
        clearStaged()
        stallWatch?.cancel()
        if isDemo {
            loading = false
            av.replaceCurrentItem(with: nil)
            if isPlaying { startAudio() }
            return
        }
        if let local = downloads?.local(entry.track.id) {
            // Downloaded: play the file on the phone, no server needed.
            loudness = local.loudness
            gain = startGain
            let item = AVPlayerItem(url: local.url)
            playingLocal = true
            observe(item)
            av.replaceCurrentItem(with: item)
            attachEQ(item)
            isBuffering = false
            topUp()
            Task {
                guard token == loadToken else { return }
                if position > 0 {
                    pendingPosition = position
                    await av.seek(to: CMTime(seconds: position, preferredTimescale: 600))
                }
                guard token == loadToken else { return }
                pendingPosition = nil
                loading = false
                if isPlaying { startAudio() }
            }
            return
        }
        isBuffering = true
        playingLocal = false
        av.pause()
        // Empty until the new song is here: pause and play would go on with the old one.
        av.replaceCurrentItem(with: nil)
        topUp()
        // With the screen locked iOS suspends an app that is silent, also between two songs.
        let hold = BackgroundHold("next song")
        Task {
            defer { hold.end() }
            do {
                let prep: PrepareResult
                if let cached = prepared.removeValue(forKey: entry.track.id) { prep = cached } else { prep = try await api.prepare(entry.track.id) }
                guard token == loadToken else { return }
                if let ms = prep.durationMs { duration = Double(ms) / 1000 }
                loudness = Loudness(song: prep.loudnessLufs, album: prep.albumLoudnessLufs)
                gain = startGain
                let item = AVPlayerItem(asset: asset(for: prep.streamUrl))
                observe(item)
                av.replaceCurrentItem(with: item)
                attachEQ(item)
                // Where it was, or where the slider was moved while it loaded.
                if position > 0 {
                    pendingPosition = position
                    await av.seek(to: CMTime(seconds: position, preferredTimescale: 600))
                }
                guard token == loadToken else { return }
                pendingPosition = nil
                loading = false
                if isPlaying { startAudio(); watchStart(token: token) } else { isBuffering = false }
                prefetchNext()
            } catch {
                guard token == loadToken else { return }
                playerLog.error("prepare failed: \(error.localizedDescription, privacy: .public)")
                songFailed((error as? APIError)?.code ?? "unknown")
            }
        }
    }

    /// The current song can't play: skip it, go to a downloaded one, or stop (`SongFailure`).
    private func songFailed(_ code: String) {
        let failure = SongFailure(code: code)
        let title = current?.title ?? "This song"
        // Set to play, not just loaded while paused: only then does anything start by itself.
        let wanted = isPlaying
        self.failure = failure
        loading = false
        isBuffering = false
        pendingPosition = nil
        emit("error", extra: EventExtra(code: code))
        listen = nil
        isPlaying = false
        // Without this, pressing play would start the song that was loaded before this one.
        av.replaceCurrentItem(with: nil)
        updateNowPlaying()
        guard wanted else { return }
        switch failure.next(skipped: autoSkips, hasNext: index + 1 < entries.count || repeatMode == .all) {
        case .skip:
            autoSkips += 1
            tell("Skipped “\(title)”. \(failure.message)")
            advance(manual: true)
        case .giveUp:
            tell("Stopped: \(SongFailure.maxSkips) songs in a row couldn’t be played.")
        case .nextDownloaded:
            // Only said here: without a connection nothing reaches the other devices.
            let later = Array(entries.indices.dropFirst(index + 1)) + (repeatMode == .all ? Array(entries.indices.prefix(index)) : [])
            guard let i = later.first(where: { downloads?.isStored(entries[$0].track.id) == true }) else {
                say("Nothing else in this list is downloaded to this iPhone.")
                return
            }
            say("Offline: skipping songs that aren’t downloaded")
            index = i
            bump()
            isPlaying = true
            load(resetPosition: true)
        case .stay:
            break
        }
    }

    private func tell(_ message: String) {
        say(message)
        announce(message)
    }

    private func asset(for streamUrl: String) -> AVURLAsset {
        guard let api else { return AVURLAsset(url: URL(string: "about:blank")!) }
        let url = api.url(streamUrl)
        var cookies: [HTTPCookie] = []
        if let token = api.token, let host = url.host,
           let cookie = HTTPCookie(properties: [.name: "resonance_session", .value: token, .domain: host, .path: "/", .secure: url.scheme == "https" ? "TRUE" : "FALSE"]) {
            cookies.append(cookie)
        }
        return AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: cookies])
    }

    /// Warms the server's cache for the next song so it starts at once.
    private func prefetchNext() {
        guard let api, let next = entries[safe: index + 1]?.track, prepared[next.id] == nil,
              downloads?.isStored(next.id) != true else { return }
        Task { if let p = try? await api.prepare(next.id) { prepared[next.id] = p } }
    }

    private func observe(_ item: AVPlayerItem) {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.itemEnded() }
        }
        let token = loadToken
        if let stopObserver { NotificationCenter.default.removeObserver(stopObserver) }
        stopObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] note in
            // The connection was away for longer than what was buffered; the item's status doesn't say so.
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? any Error
            let message = error?.localizedDescription ?? "stopped before the end"
            MainActor.assumeIsolated { self?.itemFailed(message, token: token) }
        }
        statusObservation = Self.observeFailure(item) { [weak self] message in
            Task { @MainActor in self?.itemFailed(message, token: token) }
        }
    }

    @ObservationIgnored private var retriedToken = -1
    @ObservationIgnored private var stopObserver: NSObjectProtocol?

    /// The engine waits for data (or goes on).
    private func waitingChanged(_ waiting: Bool) {
        isBuffering = waiting || (loading && !playingLocal)
        stallWatch?.cancel()
        guard waiting, isPlaying else { return }
        let token = loadToken
        stallWatch = Task { [weak self] in
            try? await Task.sleep(for: .seconds(45))
            guard !Task.isCancelled, let self, token == self.loadToken, self.isPlaying, !self.loading,
                  self.av.timeControlStatus == .waitingToPlayAtSpecifiedRate else { return }
            self.itemFailed("stalled for 45 s", token: token)
        }
    }

    /// The stream failed: try once more from where it was (a just-made file can fail on the
    /// first try), then move on to the next song.
    private func itemFailed(_ message: String, token: Int) {
        guard token == loadToken else { return }
        playerLog.error("item failed: \(message, privacy: .public)")
        isBuffering = false
        if retriedToken != token {
            loadToken += 1
            retriedToken = loadToken
            prepared[current?.id ?? ""] = nil
            load(resetPosition: false, keepListen: true)
            return
        }
        // A damaged download fails every time: with a connection the song streams instead, and the
        // file is fetched again.
        if playingLocal, let downloads, let id = current?.id, Connectivity.shared.online {
            Task {
                let damaged = await downloads.isDamaged(id)
                guard token == loadToken else { return }
                guard damaged else { return songFailed("playback_failed") }
                downloads.discard(id)
                loadToken += 1
                retriedToken = loadToken
                load(resetPosition: false, keepListen: true)
            }
            return
        }
        songFailed("playback_failed")
    }

    /// Started but not moving after a while (no error either): load it again once.
    private func watchStart(token: Int) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard let self, token == self.loadToken, self.isPlaying, !self.isDemo else { return }
            guard self.av.timeControlStatus != .playing, self.av.currentTime().seconds < 0.5 else { return }
            playerLog.error("no progress 10 s after starting; status \(self.av.currentItem?.status.rawValue ?? -1)")
            self.itemFailed("it didn't start", token: token)
        }
    }

    private func itemEnded() {
        // The next song waits on the other player: it has just started by itself (`scheduleNext`),
        // or starts right here.
        if !sleepAtEndOfSong, repeatMode != .one, let s = staged, s.uid == entries[safe: index + 1]?.uid {
            startCrossfade(s, over: 0)
            return
        }
        unscheduleNext()
        emit("ended", at: duration)
        listen = nil
        if sleepAtEndOfSong {
            sleepAtEndOfSong = false
            isPlaying = false
            av.pause()
            updateNowPlaying()
            return
        }
        advance(manual: false)
    }

    /// `running`: it was set to start at an exact moment and does; telling it again would stutter.
    private func startAudio(fadeIn: Double = Player.pauseFade, running: Bool = false) {
        nowPlayingSuppressed = false
        try? AVAudioSession.sharedInstance().setActive(true)
        if isDemo {
            startDemoClock()
        } else {
            fade?.cancel()
            av.volume = fadeIn > 0 ? 0 : level
            if !running || av.rate == 0 { av.play() }
            av.automaticallyWaitsToMinimizeStalling = true
            if fadeIn > 0 { fadeTo(level, over: fadeIn) }
        }
        if listen?.started == false {
            listen?.started = true
            emit("play_start", extra: EventExtra(tz: TimeZone.current.identifier), at: position)
        }
        updateNowPlaying()
    }

    /// The gain of a song that starts by itself: its album's when the song after it follows on it.
    private var startGain: Float {
        guard normalize else { return 1 }
        return loudness.gain(onAlbum: followsOnAlbum(index, index + 1))
    }

    /// The gain of the song after the current one, which goes on at its level on an album.
    private func nextGain(_ loudness: Loudness) -> Float {
        guard normalize else { return 1 }
        return followsOnAlbum(index, index + 1) ? gain : loudness.gain(onAlbum: false)
    }

    private func followsOnAlbum(_ a: Int, _ b: Int) -> Bool {
        guard let a = entries[safe: a], let b = entries[safe: b] else { return false }
        // In the album's own order as it is played, whatever album the songs belong to otherwise.
        if context?.type == "album", !a.queued, !b.queued, !a.autoplay, !b.autoplay, b.seq == a.seq + 1 { return true }
        return b.track.follows(a.track)
    }

    private func applyVolume() {
        unscheduleNext()
        gain = startGain
        if isPlaying { fade?.cancel(); av.volume = level }
    }

    /// The engine's volume: loudness levelling times the player's own volume.
    private var level: Float { muted ? 0 : gain * Float(volume) }

    /// Fades the current song in along the web's equal-power curve (`fadeBetween` in dsp.ts).
    private func fadeTo(_ target: Float, over seconds: Double = Player.pauseFade) {
        fade?.cancel()
        let player = av
        let start = player.volume
        let steps = max(10, Int(seconds * 30))
        fade = Task { [weak self] in
            for step in 1...steps {
                try? await Task.sleep(for: .seconds(seconds / Double(steps)))
                guard !Task.isCancelled, self != nil else { return }
                player.volume = start + (target - start) * Float(sin(Double(step) / Double(steps) * .pi / 2))
            }
        }
    }

    // MARK: Crossfade and the equalizer

    /// How early the next song starts: the crossfade, at most half of this song (as on the web).
    private var crossfadeLead: Double { min(Double(crossfadeMs) / 1000, duration / 2) }

    /// Near the end of a song: load the next one silently on the other player. With crossfade on
    /// the two are faded across when it begins; without, the next one is set to start on the clock
    /// at the moment this one is over (ADR 0159), or right after it when that didn't work out.
    private func crossfadeIfDue() {
        guard isPlaying, !following, duration > 0, repeatMode != .one, !sleepAtEndOfSong else { return }
        let next = entries[safe: index + 1]
        if let s = staged, s.uid != next?.uid { clearStaged() }
        let left = duration - position
        guard let next, left > 0 else { return }
        if let s = staged {
            if crossfadeMs > 0 {
                if left <= crossfadeLead { startCrossfade(s, over: crossfadeLead) }
            } else if left <= 1.5 {
                scheduleNext(s)
            }
        } else if left <= crossfadeLead + 20 {
            stage(next)
        }
    }

    private func stage(_ entry: Entry) {
        // One that couldn't be prepared is asked for again after a while, not at every tick.
        if let failed = stageFailed, failed.uid == entry.uid, Date().timeIntervalSince(failed.at) < 5 { return }
        guard !staging, outgoing == nil, let api else { return }
        staging = true
        let other = decks[1 - deck]
        Task {
            defer { staging = false }
            let item: AVPlayerItem
            var loudness = Loudness()
            var length: Double?
            if let local = downloads?.local(entry.track.id) {
                item = AVPlayerItem(url: local.url)
                loudness = local.loudness
            } else {
                var found = prepared.removeValue(forKey: entry.track.id)
                if found == nil { found = try? await api.prepare(entry.track.id) }
                guard let prep = found else {
                    stageFailed = (entry.uid, Date())
                    return
                }
                item = AVPlayerItem(asset: asset(for: prep.streamUrl))
                loudness = Loudness(song: prep.loudnessLufs, album: prep.albumLoudnessLufs)
                length = prep.durationMs.map { Double($0) / 1000 }
            }
            // The queue may have moved on while this loaded.
            guard entries[safe: index + 1]?.uid == entry.uid, outgoing == nil else { return }
            attachEQ(item)
            other.volume = 0
            other.replaceCurrentItem(with: item)
            staged = (entry.uid, item, loudness, length)
        }
    }

    /// Without crossfade: both players run on the phone's clock, so the next song can be told to
    /// start exactly when this one's last sample is due. `itemEnded` then makes it the current one.
    private func scheduleNext(_ s: (uid: String, item: AVPlayerItem, loudness: Loudness, duration: Double?)) {
        let other = decks[1 - deck]
        let current = av
        guard scheduled == nil, !scheduling, current.rate == 1, let item = current.currentItem,
              s.item.status == .readyToPlay, s.item.isPlaybackLikelyToKeepUp || playsFile(s.item) else { return }
        scheduling = true
        let token = loadToken
        Task {
            defer { scheduling = false }
            // iOS refuses an exact start while a player may wait for data by itself.
            other.automaticallyWaitsToMinimizeStalling = false
            let ready = await other.preroll(atRate: 1)
            guard ready, token == loadToken, staged?.uid == s.uid, isPlaying, !loading, pendingPosition == nil,
                  current.rate == 1, item.duration.isNumeric, let timebase = item.timebase else { return }
            let clock = CMClock.hostTimeClock
            let end = timebase.convertTime(item.duration, to: clock)
            let left = CMTimeSubtract(end, clock.time).seconds
            guard left > 0.05, left < 5 else { return }
            other.volume = muted ? 0 : nextGain(s.loudness) * Float(volume)
            other.setRate(1, time: .zero, atHostTime: end)
            scheduled = s.uid
        }
    }

    /// Something else happens before the planned start (a pause, a seek, another volume): the next
    /// song goes back to waiting, and is planned again if this one plays on.
    private func unscheduleNext() {
        guard scheduled != nil else { return }
        scheduled = nil
        let other = decks[1 - deck]
        other.pause()
        other.volume = 0
        other.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func playsFile(_ item: AVPlayerItem) -> Bool { (item.asset as? AVURLAsset)?.url.isFileURL == true }

    private func clearStaged() {
        unscheduleNext()
        guard staged != nil else { return }
        staged = nil
        let other = decks[1 - deck]
        if other !== outgoing { other.replaceCurrentItem(with: nil) }
    }

    private func startCrossfade(_ s: (uid: String, item: AVPlayerItem, loudness: Loudness, duration: Double?), over seconds: Double) {
        staged = nil
        let gain = nextGain(s.loudness)
        // It plays already when its start was planned to the moment.
        let started = scheduled == s.uid
        scheduled = nil
        // The song that is ending counts as played to the end, as when it ends on its own.
        emit("ended", at: duration)
        listen = nil
        let old = av
        if let endObserver { NotificationCenter.default.removeObserver(endObserver); self.endObserver = nil }
        statusObservation = nil
        deck = 1 - deck
        index += 1
        if let uid = currentEntry?.uid { played.insert(uid) }
        bump()
        loadToken += 1
        position = 0
        duration = s.duration ?? current?.duration ?? 0
        loudness = s.loudness
        self.gain = gain
        newPlay()
        playingLocal = playsFile(s.item)
        observe(s.item)
        outgoing = old
        if seconds <= 0 {
            stopOutgoing()
            startAudio(fadeIn: 0, running: started)
            watchStart(token: loadToken)
            topUp()
            prefetchNext()
            return
        }
        let from = old.volume
        let steps = max(10, Int(seconds * 30))
        outgoingFade?.cancel()
        outgoingFade = Task { [weak self] in
            for step in 1...steps {
                try? await Task.sleep(for: .seconds(seconds / Double(steps)))
                guard !Task.isCancelled else { return }
                old.volume = from * Float(cos(Double(step) / Double(steps) * .pi / 2))
            }
            self?.stopOutgoing()
        }
        startAudio(fadeIn: seconds)
        watchStart(token: loadToken)
        topUp()
        prefetchNext()
    }

    /// Ends a crossfade's outgoing song at once (pause, seek, another song picked).
    private func stopOutgoing() {
        unscheduleNext()
        outgoingFade?.cancel()
        outgoingFade = nil
        guard let old = outgoing else { return }
        outgoing = nil
        old.pause()
        old.replaceCurrentItem(with: nil)
    }

    /// Turns the equalizer on or off for the song playing now and every song after it.
    private func applyEQ() {
        EQSettings.shared.set(enabled: eqEnabled, gains: eqGains)
        bump()
        // Songs loaded while it was off have no tap yet; give the current and staged ones one.
        if eqEnabled {
            if let item = av.currentItem, item.audioMix == nil { attachEQ(item) }
            if let item = staged?.item, item.audioMix == nil { attachEQ(item) }
        }
    }

    /// The tap only goes on while the equalizer is on, so with it off playback is untouched.
    private func attachEQ(_ item: AVPlayerItem) {
        guard eqEnabled, !isDemo else { return }
        let asset = item.asset
        Task {
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first else { return }
            if item.audioMix == nil { item.audioMix = Equalizer.audioMix(for: track) }
        }
    }

    private func fadeOut(then done: @escaping () -> Void) {
        fade?.cancel()
        let start = av.volume
        fade = Task { [weak self] in
            for step in 1...10 {
                try? await Task.sleep(for: .seconds(Self.pauseFade / 10))
                guard !Task.isCancelled, let self else { return }
                self.av.volume = start * (1 - Float(step) / 10)
            }
            done()
        }
    }

    private func tick(_ seconds: Double) {
        // While a song loads, the engine still reports the time of the one before it.
        guard !isDemo, isPlaying, !loading, seconds.isFinite else { return }
        position = seconds
        if autoSkips > 0, av.timeControlStatus == .playing { autoSkips = 0 }
        // Only publish a duration change, so views observing duration don't refresh every tick.
        if let d = av.currentItem?.duration.seconds, d.isFinite, d > 0, abs(d - duration) > 0.01 { duration = d }
        progressIfDue()
        crossfadeIfDue()
    }

    private func startDemoClock() {
        stopDemoClock()
        demoClock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(0.5))
                guard let self, self.isPlaying else { return }
                self.position += 0.5
                if self.duration > 0 && self.position >= self.duration { self.itemEnded(); return }
            }
        }
    }

    private func stopDemoClock() { demoClock?.cancel(); demoClock = nil }

    // MARK: Playback events

    private func newPlay() {
        guard let track = current else { listen = nil; return }
        listen = (id: UUIDv7.make(), trackId: track.id, started: false, lastProgress: Date())
    }

    private func endPlay(reason: String) {
        guard let p = listen, p.started else { listen = nil; return }
        emit("skip", extra: EventExtra(reason: reason))
        listen = nil
    }

    private func progressIfDue() {
        guard let p = listen, p.started, Date().timeIntervalSince(p.lastProgress) >= 15 else { return }
        listen?.lastProgress = Date()
        emit("progress")
    }

    private func emit(_ type: String, extra: EventExtra? = nil, at seconds: TimeInterval? = nil) {
        // In a group only the leader counts the listen.
        guard let p = listen, !following else { return }
        outbox.enqueue(PlaybackEvent(
            eventId: UUIDv7.make(), playId: p.id, type: type, trackId: p.trackId,
            positionMs: max(0, Int(((seconds ?? position)) * 1000)), clientTs: Format.now(),
            context: context, shuffle: shuffle, repeat: repeatMode.rawValue, extra: extra))
    }

    // MARK: Lock screen and the audio session

    private func setUpRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.button(.play) { $0.resume() } }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.button(.pause) { $0.pause() } }; return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.button(.toggle) { $0.toggle() } }; return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.button(.next) { $0.next() } }; return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.button(.previous) { $0.previous() } }; return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = e.positionTime
            MainActor.assumeIsolated { self?.button(.seek(time)) { $0.seek(to: time) } }
            return .success
        }
    }

    /// A lock screen button: to the device this iPhone controls, else to this player.
    private func button(_ key: RemoteKey, _ here: (Player) -> Void) {
        if remoteTransport?(key) == true { return }
        here(self)
    }

    private func observeSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init)
            MainActor.assumeIsolated {
                guard let self else { return }
                if type == .began, self.isPlaying { self.pause(); self.resumeAfterInterruption = true }
                if type == .ended, options?.contains(.shouldResume) == true, self.resumeAfterInterruption { self.resume() }
                if type == .ended { self.resumeAfterInterruption = false }
            }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            MainActor.assumeIsolated {
                // Headphones out pauses, as every music app does.
                if reason == .oldDeviceUnavailable { self?.pause() }
            }
        }
    }

    @ObservationIgnored private var resumeAfterInterruption = false

    func updateNowPlaying() {
        if nowPlayingOwnedElsewhere { return }
        let center = MPNowPlayingInfoCenter.default()
        if nowPlayingSuppressed {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        guard let track = current else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artistLine,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyAppEntityIdentifiers: SiriSong.nowPlaying(track.id),
        ]
        if let album = track.album?.title { info[MPMediaItemPropertyAlbumTitle] = album }
        if let existing = center.nowPlayingInfo?[MPMediaItemPropertyArtwork], artworkFor == track.id { info[MPMediaItemPropertyArtwork] = existing }
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
        if artworkFor != track.id, let path = track.artworkUrl {
            artworkFor = track.id
            Task {
                guard let image = await ImageLoader.shared.load(path, pixels: 512), current?.id == track.id, !nowPlayingSuppressed else { return }
                let art = Self.artwork(image)
                var updated = center.nowPlayingInfo ?? info
                updated[MPMediaItemPropertyArtwork] = art
                center.nowPlayingInfo = updated
            }
        }
    }

    // KVO and artwork handlers run on whatever thread AVFoundation and MediaPlayer use, so they're
    // made outside the main actor and hop back explicitly.
    nonisolated private static func observeWaiting(_ player: AVPlayer, _ change: @escaping @Sendable (Bool) -> Void) -> NSKeyValueObservation {
        player.observe(\.timeControlStatus, options: [.new]) { p, _ in change(p.timeControlStatus == .waitingToPlayAtSpecifiedRate) }
    }

    nonisolated private static func observeFailure(_ item: AVPlayerItem, _ failed: @escaping @Sendable (String) -> Void) -> NSKeyValueObservation {
        item.observe(\.status, options: [.new]) { i, _ in
            if i.status == .failed { failed(i.error?.localizedDescription ?? "unknown error") }
        }
    }

    nonisolated static func artwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    // MARK: Likes shown on the player

}
