import Dispatch
import Foundation
import OSLog
import SwiftUI
import UIKit

private nonisolated let deviceLog = Logger(subsystem: "com.riqvip.resonance", category: "devices")

/// Waits at most a moment for a best-effort goodbye send without blocking the completion queue.
nonisolated final class GoodbyeSignal: @unchecked Sendable {
    private let done = DispatchSemaphore(value: 0)
    func finish() { done.signal() }
    func wait(_ timeout: TimeInterval) { _ = done.wait(timeout: .now() + timeout) }
}

/// The phone in the server's devices hub (`/ws`, docs/api.md §3). It is always a player: it
/// reports what it plays and takes commands, also in the background while audio plays. It
/// controls other devices too: their state shows in the mini player, taps follow the music,
/// and music moves both ways with the whole queue. Play together keeps it in step with a leader.
@Observable
final class Devices {
    /// A device's last report, when it came, and where its song is shown from then on.
    struct Seen: Hashable {
        var state: RemoteState
        var at: Date
        var anchor: PositionAnchor

        /// `sampled`: when the position was right, by this iPhone's clock.
        init(state: RemoteState, at: Date, sampled: Date? = nil, after prev: PositionAnchor? = nil) {
            self.state = state
            self.at = at
            let report = PositionAnchor(ms: Double(max(0, state.positionMs)), at: sampled ?? at, playing: !state.paused,
                                        song: state.trackId ?? state.currentUid ?? "")
            anchor = .next(prev, report, now: at)
        }
    }
    struct Result: Sendable { var ok: Bool; var version: Int?; var error: String?; var state: RemoteState? }

    private(set) var me: String?
    private(set) var list: [Device] = []
    private(set) var states: [String: Seen] = [:]
    private(set) var connected = false
    /// The device you chose to control in the picker, until it goes away.
    var focusId: String?
    private var lastActive: String?
    /// Devices a command just failed to reach, shown as not open until they report again.
    private var unreachable: Set<String> = []
    /// Devices that said goodbye: gone until they connect again.
    private var departed: Set<String> = []
    /// A command's expected effect, shown until the device reports it (or 3 s pass).
    private var expected: Expected?
    private struct Expected {
        var device: String
        var patch: [String: JSONValue]
        var until: Date
        /// Where the song is shown meanwhile, after a seek, play or pause.
        var anchor: PositionAnchor?
    }

    @ObservationIgnored var api: API?
    @ObservationIgnored var player: Player!
    @ObservationIgnored var onLikes: ([String], Bool) -> Void = { _, _ in }
    @ObservationIgnored var onNewReleases: () -> Void = {}
    @ObservationIgnored var onNotices: () -> Void = {}
    @ObservationIgnored var onDownloadsChanged: () -> Void = {}
    @ObservationIgnored var onPreferences: (JSONValue?) -> Void = { _ in }
    @ObservationIgnored var say: (String) -> Void = { _ in }
    @ObservationIgnored var offer: (String, String, @escaping () -> Void) -> Void = { _, _, _ in }

    @ObservationIgnored private var task: URLSessionWebSocketTask?
    @ObservationIgnored private let session = URLSession(configuration: .default)
    @ObservationIgnored private var backoff = 1.0
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var pending: [String: CheckedContinuation<Result, Never>] = [:]
    @ObservationIgnored private var applied: [(id: String, result: Result)] = []
    /// Answers that couldn't be sent: the connection was down when the command was done.
    @ObservationIgnored private var unsent: [(id: String, result: Result)] = []
    @ObservationIgnored private var version = 0
    @ObservationIgnored private var signature = ""
    @ObservationIgnored private var lastSent: (position: Double, at: Date, paused: Bool)?
    @ObservationIgnored let clock = ServerClock()
    @ObservationIgnored private var lastPing = Date.distantPast
    /// When the server last said something.
    @ObservationIgnored private var heard = Date.distantPast
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var handoffOffered = false
    @ObservationIgnored private var followUid: String?
    @ObservationIgnored private var followLoading = false
    @ObservationIgnored private var stopped = true
    /// Commands are done in the order they came: a list can take seconds to load.
    @ObservationIgnored private var lastCommand: Task<Void, Never>?
    /// The latest list sent here, given up when a newer one arrives while it still loads.
    @ObservationIgnored private var listCommand: Task<Void, Never>?
    @ObservationIgnored private var listTurn = 0
    /// A pause that came while a list was loading: the list then starts paused.
    @ObservationIgnored private var pausesWaiting = 0
    /// Buttons for another device go out one after another, each knowing what the last one did.
    @ObservationIgnored private var lastSend: Task<Void, Never>?
    @ObservationIgnored private var doneVersion: [String: Int] = [:]
    /// Songs of another device's queue the server doesn't know: not asked for at every report.
    @ObservationIgnored private var unknownTracks = Set<String>()
    /// How often a song's Canvas changed (made, chosen or trimmed on any device).
    private(set) var canvasChanges: [String: Int] = [:]
    /// A list's sort was changed on another device.
    @ObservationIgnored var onViews: (JSONValue?) -> Void = { _ in }

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    // MARK: Who plays what

    var mine: Device? { list.first { $0.id == me } }
    var group: DeviceGroup? { mine?.group }
    var isFollowing: Bool { group?.role == "follower" }

    /// Every online device playing right now, most recently started first.
    var playingDevices: [Device] {
        list.filter { $0.online && $0.playing }.sorted { ($0.playingSince ?? "") > ($1.playingSince ?? "") }
    }

    var others: [Device] { list.filter { $0.id != me && $0.online } }

    /// Devices the picker lists besides this iPhone, also those that dropped off recently.
    var listed: [Device] { DevicePresence.listed(list, me: me, departed: departed, now: Date()) }

    /// Offline, or a command didn't reach it: its last song is frozen and marked as such.
    func isAsleep(_ device: Device) -> Bool { DevicePresence.isAsleep(device, unreachable: unreachable) }

    /// The device your controls act on (see `DevicePresence.target`).
    var target: Device? {
        DevicePresence.target(list, me: me, localPlaying: player.isPlaying || player.isBuffering, focus: focusId,
                              leader: group?.role == "follower" ? group?.leader : nil, lastActive: lastActive,
                              departed: departed, now: Date())
    }

    /// Another device you control, with its state (the mini player shows it instead).
    var remote: (device: Device, state: RemoteState, at: Date)? {
        // Without a network nothing reaches it: this iPhone shows its own music instead.
        // (A dropped socket alone, as after the background, reconnects in a moment.)
        guard connected || Connectivity.shared.network else { return nil }
        guard let d = target, d.id != me, let seen = states[d.id] else { return nil }
        var s = seen.state
        var anchor = seen.anchor
        if let e = expected, e.device == d.id, Date() < e.until {
            apply(e.patch, to: &s)
            if let sent = e.anchor, sent.song == anchor.song { anchor = sent }
        }
        // One that isn't open: nothing plays, loads or fails there as far as anyone can tell.
        if isAsleep(d) {
            s.paused = true
            s.busy = nil
            s.error = nil
        }
        s.positionMs = Int(anchor.ms.rounded())
        return (d, s, anchor.at)
    }

    /// A remote's position now, moving on while it plays.
    func position(_ r: (device: Device, state: RemoteState, at: Date)) -> Double {
        let extra = r.state.paused ? 0 : Date().timeIntervalSince(r.at) * 1000
        let dur = Double(r.state.track?.durationMs ?? Int.max)
        return min(dur, Double(r.state.positionMs) + extra) / 1000
    }

    func name(_ id: String?) -> String {
        guard let id else { return "another device" }
        if id == me { return "this iPhone" }
        return list.first { $0.id == id }?.name ?? "another device"
    }

    // MARK: Demo mode

    /// Devices for screenshots: this phone, a Mac playing, a speaker, an offline iPad.
    func loadDemo(_ demo: DemoData, controlling: Bool, asleep: Bool = false) {
        me = "device-phone"
        list = demo.devices
        states = ["device-mac": Seen(state: demo.macState, at: Date())]
        connected = true
        demoMode = true
        if controlling { focusId = "device-mac" }
        if asleep {
            // The Mac dropped off three minutes ago without a goodbye.
            list = list.map { d in
                guard d.id == "device-mac" else { return d }
                var d = d
                d.online = false
                d.playing = false
                d.lastSeenAt = Format.iso.string(from: Date().addingTimeInterval(-180))
                return d
            }
            focusId = nil
            lastActive = "device-mac"
            freeze("device-mac")
        }
    }

    /// Stops a device's progress where it is now.
    private func freeze(_ id: String) {
        guard let anchor = states[id]?.anchor, anchor.playing else { return }
        states[id]?.anchor = anchor.turned(playing: false, now: Date())
    }

    @ObservationIgnored private var demoMode = false

    // MARK: Connection

    func start() {
        guard stopped, let api, api.demo == nil else { return }
        stopped = false
        player.forward = { [weak self] f in self?.forward(f) ?? false }
        connect()
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                self?.tick()
            }
        }
    }

    /// Tells the hub this phone is leaving on purpose (closed from the app switcher or signed
    /// out) so it drops the device now instead of keeping it as the asleep last device.
    func goodbye(timeout: TimeInterval = 0.25) {
        guard connected, let task else { return }
        let signal = GoodbyeSignal()
        task.send(.string(#"{"type":"goodbye"}"#)) { _ in signal.finish() }
        signal.wait(timeout)
    }

    func stop() {
        stopped = true
        ticker?.cancel(); ticker = nil
        retry?.cancel(); retry = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        connected = false
        me = nil
        list = []
        states = [:]
        unreachable = []
        departed = []
        lastActive = nil
        player.forward = nil
    }

    /// Back in the foreground or online: reconnect now instead of waiting for the backoff.
    /// After the app was suspended the old socket may look connected but be dead, so a
    /// foreground wake replaces it with a fresh one.
    func wake(reconnect: Bool = false) {
        guard !stopped else { return }
        if reconnect || task == nil || !connected {
            retry?.cancel()
            retry = nil
            backoff = 1
            task?.cancel(with: .goingAway, reason: nil)
            task = nil
            connected = false
            signature = ""
            for (_, c) in pending { c.resume(returning: Result(ok: false, error: "disconnected")) }
            pending = [:]
            connect()
        }
    }

    private func connect() {
        guard let api, !stopped else { return }
        var comps = URLComponents(url: api.url("/ws"), resolvingAgainstBaseURL: false)
        comps?.scheme = api.server.scheme == "https" ? "wss" : "ws"
        guard let url = comps?.url else { return }
        var req = URLRequest(url: url)
        req.setValue(api.server.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")), forHTTPHeaderField: "Origin")
        if let cookie = api.cookieHeader { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
        task?.cancel(with: .goingAway, reason: nil)
        let t = session.webSocketTask(with: req)
        t.maximumMessageSize = 8 * 1024 * 1024
        task = t
        t.resume()
        send(["type": .string("hello"), "role": .string("player"), "kind": .string("phone"),
              "version": .string(OwnNotice.installedBuild)])
        receive(t)
    }

    private func receive(_ t: URLSessionWebSocketTask) {
        Task { [weak self] in
            while true {
                let message: URLSessionWebSocketTask.Message
                do { message = try await t.receive() } catch {
                    guard let self, t === self.task else { return }
                    self.closed()
                    return
                }
                guard let self, t === self.task else { return }
                self.heard = Date()
                let came = ServerClock.localMs()
                // Read away from the main thread, one after the other so they stay in order.
                let data: Data
                switch message {
                case .string(let text): data = Data(text.utf8)
                case .data(let bytes): data = bytes
                @unknown default: continue
                }
                guard let read = await Incoming.read(data), t === self.task else { continue }
                self.handle(read, came: came)
            }
        }
    }

    private func closed() {
        connected = false
        task = nil
        signature = ""
        for (_, c) in pending { c.resume(returning: Result(ok: false, error: "disconnected")) }
        pending = [:]
        guard !stopped else { return }
        let wait = backoff
        backoff = min(30, backoff * 2)
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.connect()
        }
    }

    private func send(_ message: [String: JSONValue]) {
        guard let task, let data = try? JSONEncoder().encode(message), let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { _ in }
    }

    private func sendEncodable(_ type: String, _ key: String, _ value: some Encodable) {
        guard let task, let inner = try? encoder.encode(value) else { return }
        task.send(.string(#"{"type":"\#(type)","\#(key)":\#(String(decoding: inner, as: UTF8.self))}"#)) { _ in }
    }

    private func typed<T: Decodable>(_ value: JSONValue?, _ type: T.Type) -> T? {
        guard let value, let data = try? JSONEncoder().encode(value) else { return nil }
        return try? decoder.decode(T.self, from: data)
    }

    /// When a device's report was made, by this iPhone's clock (the server stamps it).
    private func sampled(_ s: RemoteState, _ now: Date) -> Date {
        guard let reported = DevicePresence.time(s.reportedAt) else { return now }
        return min(now, Date(timeIntervalSince1970: reported - (clock.offset ?? 0) / 1000))
    }

    // MARK: Messages

    private func handle(_ read: Incoming, came: Double) {
        let m = read.message
        switch read.type {
        case "welcome":
            connected = true
            backoff = 1
            me = m["device_id"]?.stringValue
            list = read.devices ?? []
            var next: [String: Seen] = [:]
            do {
                let now = Date()
                for (id, s) in read.states {
                    // One that's gone stays where it last was.
                    let online = list.first { $0.id == id }?.online ?? false
                    next[id] = Seen(state: s, at: now, sampled: online ? sampled(s, now) : now)
                }
            }
            states = next
            unreachable = []
            departed = []
            for d in list where !d.online { freeze(d.id) }
            unknownTracks = []
            doneVersion = [:]
            // A long queue that loaded while the connection was down: the server still waits to
            // hear that the music arrived, to stop the device it came from.
            let answers = unsent
            unsent = []
            for answer in answers { reply(answer.id, answer.result) }
            // While nothing plays, show the device that played last (batch 25, as on the web).
            lastActive = DevicePresence.lastPlayed(next.mapValues(\.state)) ?? lastActive
            clock.reset()
            pingBurst()
            if anotherDevicePlaying(), !player.isPlaying, group == nil {
                player.yieldToAnotherDevice()
            }
            report(force: true)
            offerHandoff()
        case "time":
            if let t0 = m["t0"]?.doubleValue, let server = m["server_ms"]?.doubleValue { clock.pong(t0: t0, serverMs: server, at: came) }
        case "devices":
            let wasOnline = Dictionary(list.map { ($0.id, $0.online) }, uniquingKeysWith: { a, _ in a })
            if let rows = read.devices {
                for d in rows where d.online { departed.remove(d.id) }
                list = rows.filter { !departed.contains($0.id) }
            }
            for d in list {
                // One that returns gets a fresh state report; until then it is reachable.
                if d.online { if wasOnline[d.id] == false { unreachable.remove(d.id) } }
                else { freeze(d.id) }
                if d.playing { lastActive = d.id }
            }
            Task { await syncFollower() }
        case "departed":
            if let id = m["device_id"]?.stringValue {
                departed.insert(id)
                unreachable.remove(id)
                list.removeAll { $0.id == id }
                states.removeValue(forKey: id)
                if lastActive == id { lastActive = nil }
                if focusId == id { focusId = nil }
                if expected?.device == id { expected = nil }
            }
        case "state":
            guard let id = m["device_id"]?.stringValue, let s = read.state else { return }
            let wasPaused = states[id]?.state.paused ?? true
            let shown = lastActive.flatMap { states[$0]?.state }
            // The report of a command sent from here carries on from what's shown already.
            let sent = expected.flatMap { $0.device == id && matches(s, $0) ? $0 : nil }
            let now = Date()
            states[id] = Seen(state: s, at: now, sampled: sampled(s, now), after: sent?.anchor ?? states[id]?.anchor)
            departed.remove(id)
            unreachable.remove(id)
            if sent != nil { expected = nil }
            // Paused, the device shown changes only to one that played more recently.
            if !s.paused || (id != lastActive && DevicePresence.playedLater(s, than: shown)) {
                lastActive = id
            }
            // The device this iPhone controls: its song and queue in full, for the same rows,
            // colours and cards as this iPhone's own music (batch 25).
            if id == remote?.device.id {
                let ids = (s.trackId.map { [$0] } ?? []) + s.queue.map(\.trackId)
                Task { [weak self] in await self?.loadQueueTracks(ids) }
            }
            if id == group?.leader && isFollowing { Task { await syncFollower() } }
            if id != me, s.trackId != nil, !s.paused, wasPaused,
               !player.isPlaying, group == nil {
                player.yieldToAnotherDevice()
            }
        case "notice":
            // "Skipped …" from the device this iPhone shows; other devices' music isn't on screen.
            if let id = m["device_id"]?.stringValue, id == remote?.device.id, let message = m["message"]?.stringValue { say(message) }
        case "command":
            guard let id = m["id"]?.stringValue, let action = m["action"] else { return }
            enqueue(id, action, reason: m["reason"]?.stringValue)
        case "command_result":
            guard let id = m["id"]?.stringValue, let c = pending.removeValue(forKey: id) else { return }
            c.resume(returning: Result(ok: m["ok"]?.boolValue ?? false, version: m["version"]?.intValue, error: m["error"]?.stringValue, state: read.state))
        case "likes":
            let ids = m["track_ids"]?.arrayValue?.compactMap(\.stringValue) ?? []
            onLikes(ids, m["liked"]?.boolValue ?? true)
        case "views":
            onViews(m["views"])
        case "canvas_changed":
            for id in m["track_ids"]?.arrayValue?.compactMap(\.stringValue) ?? [] { canvasChanges[id, default: 0] += 1 }
        case "downloads_changed":
            if m["device_id"]?.stringValue == me { onDownloadsChanged() }
        case "new_releases_changed":
            onNewReleases()
        case "notices_changed":
            onNotices()
        case "preferences":
            onPreferences(m["values"])
        case "superseded":
            // Another connection of this phone took over (a reconnect race): start again.
            task?.cancel(with: .goingAway, reason: nil)
            closed()
        default:
            break
        }
    }

    // MARK: Player side

    private func enqueue(_ id: String, _ action: JSONValue, reason: String?) {
        let type = action["type"]?.stringValue ?? ""
        // The volume has nothing to do with the list, so it never waits for one.
        if type == "volume" || type == "mute" {
            Task { await onCommand(id, action, reason: reason, turn: listTurn) }
            return
        }
        let list = type == "play_queue" || type == "continue_from"
        if list {
            listTurn += 1
            listCommand?.cancel()
        }
        if type == "pause" { pausesWaiting += 1 }
        let turn = listTurn
        let before = lastCommand
        let task = Task { [weak self] in
            await before?.value
            if type == "pause" { self?.pausesWaiting -= 1 }
            await self?.onCommand(id, action, reason: reason, turn: turn)
        }
        lastCommand = task
        if list { listCommand = task }
    }

    /// `turn`: which list this belongs to; one that a newer list replaced isn't started any more.
    private func onCommand(_ id: String, _ action: JSONValue, reason: String?, turn: Int) async {
        if let cached = applied.first(where: { $0.id == id })?.result {
            reply(id, cached)
            return
        }
        var result: Result
        do {
            try await apply(action, reason: reason, turn: turn)
            version += 1
            result = Result(ok: true, version: version)
        } catch where turn != listTurn {
            // Replaced by a newer list while it loaded: nothing went wrong.
            result = Result(ok: true, version: version)
        } catch {
            result = Result(ok: false, error: String(error.localizedDescription.prefix(120)))
        }
        applied.append((id, result))
        if applied.count > 200 { applied.removeFirst() }
        reply(id, result)
        report(force: true)
    }

    private func reply(_ id: String, _ r: Result) {
        guard connected else {
            unsent.append((id, r))
            return
        }
        var m: [String: JSONValue] = ["type": .string("command_result"), "id": .string(id), "ok": .bool(r.ok)]
        if let v = r.version { m["version"] = .number(Double(v)) }
        if let e = r.error { m["error"] = .string(e) }
        send(m)
    }

    struct Failure: LocalizedError { var errorDescription: String? }

    private func apply(_ a: JSONValue, reason: String?, turn: Int) async throws {
        let p = player!
        let type = a["type"]?.stringValue ?? ""
        p.applyingRemote = true
        defer { p.applyingRemote = false }
        switch type {
        case "play": p.resume()
        case "pause":
            let was = p.isPlaying
            if reason == "playing_elsewhere" || reason == "group_ended" {
                p.yieldToAnotherDevice()
            } else {
                p.pause()
            }
            if reason == "playing_elsewhere" {
                p.setSleep(seconds: nil)
                if was { say("Playing on another device now") }
            }
            if reason == "group_ended" { say("Stopped playing together") }
        case "toggle": p.toggle()
        case "next": p.next()
        case "previous": p.previous()
        case "seek": p.seek(to: (a["position_ms"]?.doubleValue ?? 0) / 1000)
        case "volume": p.setVolume(a["value"]?.doubleValue ?? p.volume)
        case "mute": p.setMuted(a["on"]?.boolValue ?? false)
        case "shuffle": if p.shuffle != (a["on"]?.boolValue ?? false) { p.toggleShuffle() }
        case "repeat": p.setRepeat(RepeatMode(rawValue: a["mode"]?.stringValue ?? "off") ?? .off)
        case "play_queue":
            let queue = typed(a["queue"], [QueueRef].self) ?? []
            let current = a["current_uid"]?.stringValue
            let picked = queue.firstIndex { $0.uid == current } ?? 0
            // The picked song stays even when it can't be played: the player tries it, says why
            // it was skipped and plays the next (it started the list from the top before).
            let found = try await meanwhile { try await self.songs(queue.map(\.trackId), keeping: queue[safe: picked]?.trackId) }
            guard turn == listTurn else { return }
            let kept = queue.compactMap { q in found[q.trackId].map { (q, $0) } }
            // Gone altogether: the next one in the list, never an earlier one.
            let index = queue.prefix(picked).filter { found[$0.trackId] != nil }.count
            guard index < kept.count else { throw Failure(errorDescription: "nothing playable") }
            let position = kept[index].0.uid == current ? (a["position_ms"]?.doubleValue ?? 0) / 1000 : 0
            let context = typed(a["context"], RemoteContext.self)
            let own = try await meanwhile { await self.songs(of: context?.list) }
            guard turn == listTurn else { return }
            let order = a["original_order"]?.arrayValue?.compactMap(\.stringValue)
            let positions = order.map { Dictionary($0.enumerated().map { ($1, Double($0)) }, uniquingKeysWith: { a, _ in a }) }
            p.loadQueue(kept.map { $0.0.queued == true || $0.0.autoplay == true ? $0.1 : own[$0.1.id] ?? $0.1 }, uids: kept.map(\.0.uid), index: index,
                        context: context?.list, title: context?.name,
                        position: position, play: !(a["paused"]?.boolValue ?? false) && pausesWaiting == 0,
                        queued: kept.map { $0.0.queued ?? false },
                        order: positions.map { pos in kept.enumerated().map { pos[$1.0.uid] ?? Double($0) } },
                        autoplay: kept.map { $0.0.autoplay ?? false })
            if let s = a["shuffle"]?.boolValue { p.adoptShuffle(s) }
            if let r = a["repeat"]?.stringValue, let mode = RepeatMode(rawValue: r) { p.setRepeat(mode) }
            if let sleep = typed(a["sleep"], SleepState.self) {
                if sleep.endOfSong { p.sleepAtEnd() } else { p.setSleep(seconds: Double(sleep.leftMs ?? 0) / 1000) }
            }
        case "continue_from":
            let ids = a["track_ids"]?.arrayValue?.compactMap(\.stringValue) ?? []
            let picked = a["index"]?.intValue ?? 0
            let found = try await meanwhile { try await self.songs(ids, keeping: ids[safe: picked]) }
            guard turn == listTurn else { return }
            let tracks = ids.compactMap { found[$0] }
            let start = ids.prefix(picked).filter { found[$0] != nil }.count
            guard start < tracks.count else { throw Failure(errorDescription: "nothing playable") }
            let context = typed(a["context"], RemoteContext.self)
            let own = try await meanwhile { await self.songs(of: context?.list) }
            guard turn == listTurn else { return }
            p.continueFrom(tracks.map { own[$0.id] ?? $0 }, at: start, context: context?.list, title: context?.name)
        case "queue_add":
            let ids = a["track_ids"]?.arrayValue?.compactMap(\.stringValue) ?? []
            let found = try await meanwhile { try await self.songs(ids) }
            let tracks = ids.compactMap { found[$0] }
            // A drop at an exact spot, or an undone removal, on the device controlling this one.
            if let before = a["before_uid"]?.stringValue, p.upcoming.contains(where: { $0.uid == before }) {
                p.insert(tracks, before: before, queued: a["queued"]?.boolValue ?? false)
            } else if a["next"]?.boolValue == true { p.playNext(tracks) } else { p.addToQueue(tracks) }
        case "queue_remove":
            for uid in a["uids"]?.arrayValue?.compactMap(\.stringValue) ?? [] { p.remove(uid) }
        case "queue_move":
            guard let uid = a["uid"]?.stringValue else { throw Failure(errorDescription: "invalid_command") }
            p.move(uid: uid, before: a["before_uid"]?.stringValue, queued: a["queued"]?.boolValue)
        case "queue_jump":
            guard let uid = a["uid"]?.stringValue, p.entries.dropFirst(p.index + 1).contains(where: { $0.uid == uid }) else {
                throw Failure(errorDescription: "not in the queue")
            }
            p.jump(to: uid)
        case "queue_clear": p.clearUpcoming()
        case "sleep_timer":
            if a["end_of_song"]?.boolValue == true { p.sleepAtEnd() }
            else if let minutes = a["minutes"]?.doubleValue { p.setSleep(seconds: minutes * 60) }
            else { p.setSleep(seconds: nil) }
        default:
            // transfer, follow, unfollow and ungroup are the hub's own.
            throw Failure(errorDescription: "invalid_command")
        }
    }

    /// Loads something for a command. Taps on this iPhone meanwhile are its own, not the command's.
    private func meanwhile<T>(_ load: () async throws -> T) async rethrows -> T {
        player.applyingRemote = false
        defer { player.applyingRemote = true }
        return try await load()
    }

    /// Songs of the controlled device's queue, by id: its reports carry ids only (batch 25).
    private(set) var queueTracks: [String: Track] = [:]
    @ObservationIgnored private var loadingTracks = Set<String>()

    /// Fetches the ones not known yet; the queue shows each as soon as it arrives.
    func loadQueueTracks(_ ids: [String]) async {
        let missing = Array(Set(ids.filter { queueTracks[$0] == nil && !loadingTracks.contains($0) && !unknownTracks.contains($0) }))
        guard !missing.isEmpty, let api else { return }
        loadingTracks.formUnion(missing)
        defer { loadingTracks.subtract(missing) }
        // Under the ID its queue has: one combined since comes back under another.
        guard let found = try? await api.tracksByAskedId(missing) else { return }
        for (id, t) in found { queueTracks[id] = t }
        unknownTracks.formUnion(missing.filter { found[$0] == nil })
    }

    /// Songs as they are played from an album or one of its releases, by their ID, for queues known
    /// only by song IDs: they keep that album's name, link and cover on every device (web
    /// `played-album.svelte.ts`).
    private(set) var albumSongs: [String: [String: Track]] = [:]
    @ObservationIgnored private var askedAlbums = Set<String>()

    /// Empty for another kind of list, or when the album can't be read: songs then stay as they are.
    func songs(of context: PlayContext?) async -> [String: Track] {
        guard let context, let key = Self.albumKey(context), let id = context.id, let api else { return [:] }
        if let known = albumSongs[key] { return known }
        guard let album = try? await api.album(id, release: context.releaseId) else { return [:] }
        let songs = Dictionary(album.songs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // The last few: a queue comes from one album at a time.
        if albumSongs.count >= 8 { albumSongs = [:]; askedAlbums = [] }
        albumSongs[key] = songs
        return songs
    }

    /// The song as that album's, once it is read; the first time asks for it.
    func placed(_ track: Track, in context: PlayContext?) -> Track {
        guard let context, let key = Self.albumKey(context) else { return track }
        if let songs = albumSongs[key] { return songs[track.id] ?? track }
        if askedAlbums.insert(key).inserted { Task { _ = await songs(of: context) } }
        return track
    }

    private static func albumKey(_ context: PlayContext) -> String? {
        guard context.type == "album", let id = context.id else { return nil }
        return "\(id) \(context.releaseId ?? "")"
    }

    /// Playable songs by the ID that was sent; `keeping` stays even when it can't be played.
    private func songs(_ ids: [String], keeping: String? = nil) async throws -> [String: Track] {
        guard let api else { return [:] }
        return try await api.tracksByAskedId(ids).filter { !$0.value.isUnavailable || $0.key == keeping }
    }

    private func snapshot() -> RemoteState {
        let p = player!
        let entry = p.currentEntry
        let playing = p.isPlaying && entry != nil
        let upcoming = p.entries.dropFirst(p.index + 1)
        let track = entry.map { e in
            RemoteTrack(id: e.track.id, title: e.track.title,
                        artists: e.track.artists.compactMap { a in a.id.map { RemoteArtist(id: $0, name: a.name) } },
                        album: e.track.album.flatMap { al in al.id.map { RemoteAlbum(id: $0, title: al.title, releaseId: al.releaseId) } },
                        artworkUrl: e.track.artworkUrl.flatMap { $0.hasPrefix("/") && !$0.hasPrefix("//") ? $0 : nil },
                        durationMs: e.track.durationMs ?? (p.duration > 0 ? Int(p.duration * 1000) : nil))
        }
        let position = p.livePosition
        var anchor: Double?
        if playing {
            // When the song's start was heard, by the server's clock (a group leader must send
            // one; before the first clock answer this phone's own clock stands in).
            anchor = ((clock.now() ?? ServerClock.localMs()) - position * 1000 + p.outputLatency * 1000).rounded()
        }
        return RemoteState(
            version: version, trackId: entry?.track.id, track: track,
            positionMs: max(0, Int(position * 1000)), paused: !playing,
            volume: p.volume, muted: p.muted, shuffle: p.shuffle, repeat: p.repeatMode.rawValue,
            queue: upcoming.prefix(100).map {
                QueueRef(uid: $0.uid, trackId: $0.track.id, queued: $0.queued ? true : nil, autoplay: $0.autoplay ? true : nil)
            },
            queueTotal: upcoming.count, currentUid: entry?.uid,
            context: p.context.map { RemoteContext(type: $0.type, id: $0.id, name: p.contextTitle) },
            anchorMs: anchor, following: isFollowing ? group?.leader : nil,
            sleep: p.sleepAtEndOfSong ? SleepState(leftMs: nil, endOfSong: true)
                : p.sleepAt.map { SleepState(leftMs: max(0, Int($0.timeIntervalSinceNow * 1000)), endOfSong: false) },
            playedAt: nil,
            // Loading and failing show on the device controlling this one too (batch 25).
            busy: entry != nil && p.isBuffering ? "loading" : nil,
            error: entry == nil ? nil : p.failure.flatMap { Self.reportedError($0.message, retryable: $0.retryable) })
    }

    /// The server takes 1–200 characters without control characters.
    nonisolated static func reportedError(_ message: String, retryable: Bool = true) -> RemoteError? {
        plain(message, max: 200).map { RemoteError(message: $0, retryable: retryable) }
    }

    /// Text the server passes on: at most `max` characters, none of them control characters.
    nonisolated static func plain(_ text: String, max: Int) -> String? {
        var scalars = String.UnicodeScalarView()
        for s in text.unicodeScalars.prefix(max) {
            scalars.append(CharacterSet.controlCharacters.contains(s) ? " " : s)
        }
        let clean = String(scalars).trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? nil : clean
    }

    /// Shows a message about this iPhone's music on the devices controlling it.
    func announce(_ message: String) {
        guard connected, let text = Self.plain(message, max: 300) else { return }
        send(["type": .string("notice"), "message": .string(text)])
    }

    /// Sends this phone's state when something changed (or always, with `force`), and every
    /// 5 s while playing.
    private func report(force: Bool = false) {
        guard connected else { return }
        var s = snapshot()
        let p = player!
        let sig = [s.trackId ?? "", s.currentUid ?? "", "\(s.paused)", "\(s.volume)", "\(s.muted)", "\(s.shuffle)", s.repeat,
                   s.queue.map { $0.uid + ($0.queued == true ? "*" : $0.autoplay == true ? "~" : "") }.joined(separator: ","),
                   "\(s.context?.type ?? ""):\(s.context?.id ?? "")", "\(p.sleepAtEndOfSong)", "\(p.sleepAt?.timeIntervalSince1970 ?? 0)",
                   group?.role ?? "", s.busy ?? "", s.error?.message ?? ""].joined(separator: "|")
        var force = force
        if sig != signature {
            if !signature.isEmpty { version += 1 }
            signature = sig
            force = true
        }
        let now = Date()
        if !force, let last = lastSent {
            let expectedPos = last.paused ? last.position : last.position + now.timeIntervalSince(last.at) * 1000
            let jumped = abs(expectedPos - Double(s.positionMs)) > 1500
            let due = !s.paused && now.timeIntervalSince(last.at) >= 5
            if !jumped && !due { return }
            if jumped { version += 1 }
        }
        s.version = version
        sendEncodable("state", "state", s)
        lastSent = (Double(s.positionMs), now, s.paused)
    }

    /// Whether another device is playing right now (not this phone, and not its group).
    private func anotherDevicePlaying() -> Bool {
        states.contains { element in
            // One that went to sleep in the middle of a song keeps its last report.
            element.key != me && !element.value.state.paused && element.value.state.trackId != nil
                && (list.first { $0.id == element.key }?.online ?? false)
        }
    }

    private func tick() {
        guard connected else { return }
        // Past the grace a closed device stops being the last one.
        if let id = lastActive, !list.contains(where: { $0.id == id && DevicePresence.withinGrace($0, now: Date()) }) {
            lastActive = nil
        }
        report()
        if Date().timeIntervalSince(lastPing) > 30 { pingBurst() }
        if isFollowing { Task { await syncFollower() } }
        else if player.following { leaveFollow() }
    }

    private func pingBurst() {
        lastPing = Date()
        for i in 0..<5 {
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(150 * i))
                guard let self else { return }
                self.send(self.clock.ping())
            }
        }
    }

    /// Opening the app while another device plays offers to move the music here, once.
    private func offerHandoff() {
        guard !handoffOffered, !player.isPlaying, let me else { return }
        handoffOffered = true
        guard let other = playingDevices.first(where: { $0.id != me && $0.group == nil }) else { return }
        offer("Playing on \(other.name)", "Continue here") { [weak self] in
            self?.focusId = other.id
            Task { await self?.transfer(to: me) }
        }
    }

    // MARK: Play together (follower side)

    private func syncFollower() async {
        guard let g = group, g.role == "follower" else {
            if player.following { leaveFollow() }
            return
        }
        player.following = true
        guard let leader = states[g.leader], !followLoading else { return }
        let ls = leader.state
        guard let trackId = ls.trackId, !ls.paused else {
            player.setRate(1)
            if player.isPlaying { player.pause() }
            return
        }
        let target: Double
        if let now = clock.now(), let anchor = ls.anchorMs {
            target = (now - anchor + player.outputLatency * 1000) / 1000
        } else {
            target = Double(ls.positionMs) / 1000 + Date().timeIntervalSince(leader.at)
        }
        // Compared with what the leader called it: a song combined since has another ID here, and
        // one that can't be played has none.
        let leading = "\(ls.currentUid ?? "") \(trackId)"
        if followUid != leading {
            followLoading = true
            defer { followLoading = false }
            guard let found = try? await songs([trackId]) else { return }
            followUid = leading
            guard let song = found[trackId] else { return player.pause() }
            let own = ls.track?.album?.id == ls.context?.id ? await songs(of: ls.context?.list) : [:]
            player.applyingRemote = true
            player.loadQueue([own[song.id] ?? song], index: 0, context: ls.context?.list, title: ls.context?.name,
                             position: max(0, target), play: true)
            player.applyingRemote = false
            return
        }
        guard player.current != nil else { return }
        if !player.isPlaying { player.resume(); return }
        let step = ServerClock.step((player.livePosition - target) * 1000)
        if step.seek {
            player.setRate(1)
            player.seek(to: max(0, target))
        } else {
            player.setRate(step.rate)
        }
    }

    private func leaveFollow() {
        player.following = false
        player.setRate(1)
        followUid = nil
    }

    // MARK: Controlling other devices

    /// Sends a command to a device and waits for its answer (5 s on the server, plus slack).
    func command(_ target: String, _ action: [String: JSONValue], expectedVersion: Int? = nil) async -> Result {
        if demoMode { return Result(ok: true, version: 1) }
        // Right after the app opens the connection is on its way: wait a moment for it.
        guard await whenConnected() else { return Result(ok: false, error: "disconnected") }
        let id = UUID().uuidString.lowercased()
        var m: [String: JSONValue] = ["type": .string("command"), "id": .string(id), "target": .string(target), "action": .object(action)]
        if let expectedVersion { m["expected_version"] = .number(Double(expectedVersion)) }
        return await withCheckedContinuation { c in
            pending[id] = c
            send(m)
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(8))
                if let c = self?.pending.removeValue(forKey: id) { c.resume(returning: Result(ok: false, error: "timeout")) }
            }
        }
    }

    /// Before a Shortcuts action: iOS may have started the app for it, or woken it up with a connection
    /// that looks open and is dead. False: go on without the other devices.
    func readyForAction() async -> Bool {
        guard !demoMode else { return true }
        guard !stopped, Connectivity.shared.network else { return false }
        let slept = UIApplication.shared.applicationState != .active && !player.isPlaying && Date().timeIntervalSince(heard) > 10
        if !connected || slept { wake(reconnect: slept && connected) }
        return await whenConnected(within: 5)
    }

    private func whenConnected(within seconds: Double = 8) async -> Bool {
        for _ in 0..<Int(seconds * 10) where !connected {
            guard !stopped, Connectivity.shared.network else { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return connected
    }

    /// Waits until this iPhone has heard a state of the device that is new enough.
    private func whenState(_ id: String, within seconds: Double = 2, _ fresh: (Int) -> Bool) async -> Int? {
        for _ in 0..<Int(seconds * 10) {
            if let v = states[id]?.state.version, fresh(v) { return v }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return states[id]?.state.version
    }

    /// Settings that depend on the current state carry its version and are retried once against
    /// fresh state if another controller got in.
    /// The answer is what went wrong, already shown.
    @discardableResult
    private func send(_ action: [String: JSONValue], to r: (device: Device, state: RemoteState, at: Date)) async -> String? {
        let type = action["type"]?.stringValue ?? ""
        let absolute = ["volume", "seek", "mute"].contains(type)
        let id = r.device.id
        // The one before this has been done, but its new state may still be on its way here.
        if !absolute, let done = doneVersion[id] { _ = await whenState(id) { $0 >= done } }
        var version = states[id]?.state.version ?? r.state.version
        var res = await command(id, action, expectedVersion: absolute ? nil : version)
        for _ in 0..<3 where !res.ok && res.error == "stale_version" && type != "toggle" {
            // The refusal carries the state it was compared with, when that one is newer.
            let refused = version
            if let v = res.state?.version, v != refused { version = v }
            else { version = await whenState(id) { $0 != refused } ?? refused }
            res = await command(id, action, expectedVersion: version)
        }
        if res.ok, !absolute, let v = res.version { doneVersion[id] = v }
        if !res.ok {
            expected = nil
            return explain(res.error, r.device.name, id: r.device.id)
        } else if let e = expected, e.device == r.device.id, let sent = e.anchor, sent.song == states[r.device.id]?.anchor.song {
            // Done there: small seeks aren't reported at once, so the bar goes on from here.
            states[r.device.id]?.anchor = sent
        }
        return nil
    }

    /// Controls the device shown in the mini player. What it changes shows in the same moment:
    /// noted a moment later, a bar let go jumped back to the old spot first.
    func control(_ type: String, _ fields: [String: JSONValue] = [:]) { _ = sending(type, fields) }

    /// The same, waiting for the device's answer: what went wrong, already shown.
    func controlAndWait(_ type: String, _ fields: [String: JSONValue] = [:]) async -> String? {
        await sending(type, fields)?.value
    }

    private func sending(_ type: String, _ fields: [String: JSONValue]) -> Task<String?, Never>? {
        guard let r = remote else { return nil }
        let action = fields.merging(["type": .string(type)]) { a, _ in a }
        expect(r.device.id, r.state, action)
        if type == "volume" || type == "mute" {
            return Task { await send(action, to: r) }
        }
        let before = lastSend
        let mine = Task { [weak self] () -> String? in
            await before?.value
            return await self?.send(action, to: r)
        }
        lastSend = Task { _ = await mine.value }
        return mine
    }

    /// Moves the music to `to` (the device picker). The answer is what went wrong, already shown.
    @discardableResult
    func transfer(to: String) async -> String? {
        let t = target
        let from: String? = if let t, t.id != me { t.id } else if player.current != nil { me } else { nil }
        guard let from, from != to else { return nil }
        // The music last played on a device that's closed now: it can't hand over, so this
        // iPhone picks up its last song, place and queue from what it last reported.
        if to == me, from != me, list.first(where: { $0.id == from })?.online == false, await takeOver(from) {
            focusId = to
            Haptics.success()
            say("Playing on this iPhone")
            return nil
        }
        guard connected else {
            say(DevicePresence.failure("disconnected", name: name(to)))
            return DevicePresence.failure("disconnected", name: name(to))
        }
        let res = await command(from, ["type": .string("transfer"), "to": .string(to), "play": .bool(true)])
        if res.ok {
            focusId = to
            Haptics.success()
            say("Playing on \(to == me ? "this iPhone" : name(to))")
            return nil
        }
        let destinationOff = list.first { $0.id == to }?.online == false
        return explain(res.error, name(to), id: destinationOff ? to : from)
    }

    /// Loads a closed device's last reported song and queue here and plays it.
    private func takeOver(_ from: String) async -> Bool {
        guard let s = states[from]?.state, let trackId = s.trackId else { return false }
        do {
            let found = try await songs([trackId] + s.queue.map(\.trackId))
            guard let first = found[trackId] else { return false }
            let own = await songs(of: s.context?.list)
            let rest = s.queue.compactMap { q in found[q.trackId].map { (q, q.queued == true || q.autoplay == true ? $0 : own[$0.id] ?? $0) } }
            let started = s.track?.album?.id == s.context?.id ? own[first.id] ?? first : first
            player.loadQueue([started] + rest.map(\.1), index: 0,
                             context: s.context?.list, title: s.context?.name,
                             position: Double(max(0, s.positionMs)) / 1000, play: true,
                             queued: [false] + rest.map { $0.0.queued ?? false },
                             autoplay: [false] + rest.map { $0.0.autoplay ?? false })
            return true
        } catch {
            deviceLog.error("could not pick up the closed device's music: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Controls `id` from now on (it keeps playing whatever it plays).
    func focus(_ id: String) { focusId = id }

    /// Plays songs on a chosen device (Play on…), which you then control. The answer is what went
    /// wrong, already shown.
    @discardableResult
    func playOn(_ id: String, _ tracks: [Track], context: PlayContext?, title: String? = nil, shuffled: Bool? = nil) async -> String? {
        focusId = id
        if id == me {
            player.applyingRemote = true
            player.play(tracks, at: shuffled == nil ? 0 : nil, context: context, title: title, shuffled: shuffled)
            player.applyingRemote = false
            return nil
        }
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let uids = tracks.prefix(5000).indices.map { "o\(stamp)-\($0)" }
        let order = shuffled == true ? Array(uids.indices).shuffled() : Array(uids.indices)
        guard let first = order.first else { return nil }
        let queue = order.map { JSONValue.object(["uid": .string(uids[$0]), "track_id": .string(tracks[$0].id)]) }
        var action: [String: JSONValue] = ["type": .string("play_queue"), "queue": .array(queue), "current_uid": .string(uids[first]),
                                           "position_ms": .number(0), "paused": .bool(false), "context": Self.sent(context, title)]
        if let shuffled { action["shuffle"] = .bool(shuffled) }
        // The list's own order, for when shuffle is turned off there.
        if shuffled == true { action["original_order"] = .array(uids.map(JSONValue.string)) }
        let res = await command(id, action)
        guard res.ok else { return explain(res.error, name(id), id: id) }
        say("Playing on \(name(id))")
        return nil
    }

    func follow(_ id: String) async {
        guard let leader = target?.id ?? me, leader != id else { return }
        let res = await command(id, ["type": .string("follow"), "leader": .string(leader)])
        if !res.ok { explain(res.error, name(id), id: id) }
    }

    func unfollow(_ id: String) async {
        let res = await command(id, ["type": .string("unfollow")])
        if !res.ok { explain(res.error, name(id), id: id) }
    }

    func ungroup() async {
        guard let member = list.first(where: { $0.group != nil && $0.online }) else { return }
        let res = await command(member.id, ["type": .string("ungroup")])
        if !res.ok { explain(res.error, member.name, id: member.id) }
    }

    func rename(_ newName: String) async {
        guard let api, let me else { return }
        if let d = try? await api.renameDevice(me, name: newName) {
            list = list.map { $0.id == d.id ? d : $0 }
        } else {
            say("Couldn't rename this iPhone.")
        }
    }

    /// Taps follow the music: while you control another device, playing and queueing go there.
    /// The list with its name, which the other device may not know.
    private static func sent(_ context: PlayContext?, _ title: String?) -> JSONValue {
        guard let context else { return .null }
        var c: [String: JSONValue] = ["type": .string(context.type), "id": context.id.map(JSONValue.string) ?? .null]
        if let release = context.releaseId { c["release_id"] = .string(release) }
        if let title, !title.isEmpty { c["name"] = .string(title) }
        return .object(c)
    }

    private func forward(_ f: Forward) -> Bool {
        // Shown as playing there, so that is where it goes, also while the connection comes back.
        guard let r = remote, r.device.canPlay else { return false }
        let id = r.device.id
        let device = r.device.name
        let send: ([String: JSONValue]) -> Void = { action in
            Task { [weak self] in
                guard let self else { return }
                let res = await self.command(id, action)
                if !res.ok { self.explain(res.error, device, id: id) }
            }
        }
        switch f {
        case .play(let tracks, let index, let context, let title):
            let playable = Array(tracks.filter { !$0.isUnavailable }.prefix(5000))
            // The picked song, or the next playable one after it.
            let picked = tracks.prefix(index).filter { !$0.isUnavailable }.count
            guard picked < playable.count else { return true }
            let stamp = Int(Date().timeIntervalSince1970 * 1000)
            let queue = playable.enumerated().map { i, t in JSONValue.object(["uid": .string("p\(stamp)-\(i)"), "track_id": .string(t.id)]) }
            send(["type": .string("play_queue"), "queue": .array(queue), "current_uid": .string("p\(stamp)-\(picked)"), "position_ms": .number(0),
                  "context": Self.sent(context, title),
                  "paused": .bool(false)])
        case .queue(let tracks, let next):
            send(["type": .string("queue_add"), "track_ids": .array(tracks.map { .string($0.id) }), "next": .bool(next)])
            say(next ? "Playing next on \(device)" : "Added to the queue on \(device)")
        case .continueFrom(let tracks, let index, let context, let title):
            let playable = Array(tracks.filter { !$0.isUnavailable }.prefix(5000))
            // The picked song, or the next playable one after it.
            let picked = tracks.prefix(index).filter { !$0.isUnavailable }.count
            guard picked < playable.count else { return true }
            send(["type": .string("continue_from"), "track_ids": .array(playable.map { .string($0.id) }), "index": .number(Double(picked)),
                  "context": Self.sent(context, title)])
        }
        return true
    }

    @discardableResult
    private func explain(_ error: String?, _ name: String, id: String) -> String {
        if DevicePresence.meansNotOpen(error) {
            unreachable.insert(id)
            freeze(id)
        }
        let message = DevicePresence.failure(error, name: name)
        say(message)
        return message
    }

    // MARK: Expected state while a command is on its way

    private func expect(_ device: String, _ state: RemoteState, _ action: [String: JSONValue]) {
        var patch: [String: JSONValue] = [:]
        switch action["type"]?.stringValue {
        case "volume": patch["volume"] = action["value"]
        case "mute": patch["muted"] = action["on"]
        case "seek": patch["position_ms"] = action["position_ms"]
        case "play": patch["paused"] = .bool(false)
        case "pause": patch["paused"] = .bool(true)
        case "toggle": patch["paused"] = .bool(!state.paused)
        case "shuffle": patch["shuffle"] = action["on"]
        case "repeat": patch["repeat"] = action["mode"]
        default: return
        }
        let now = Date()
        let prev = expected.flatMap { $0.device == device && now < $0.until ? $0 : nil }
        var anchor = prev?.anchor
        if let shown = prev?.anchor ?? states[device]?.anchor {
            if let ms = patch["position_ms"]?.doubleValue {
                anchor = PositionAnchor(ms: ms, at: now, playing: !state.paused, song: shown.song)
            } else if let paused = patch["paused"]?.boolValue {
                // Paused, the bar stops where it is; played, it goes on from there.
                anchor = shown.turned(playing: !paused, now: now)
            }
        }
        expected = Expected(device: device, patch: (prev?.patch ?? [:]).merging(patch) { _, b in b },
                            until: now.addingTimeInterval(3), anchor: anchor)
    }

    private func apply(_ patch: [String: JSONValue], to s: inout RemoteState) {
        if let v = patch["volume"]?.doubleValue { s.volume = v }
        if let v = patch["muted"]?.boolValue { s.muted = v }
        if let v = patch["paused"]?.boolValue { s.paused = v }
        if let v = patch["shuffle"]?.boolValue { s.shuffle = v }
        if let v = patch["repeat"]?.stringValue { s.repeat = v }
    }

    /// Whether a report shows what the command did.
    private func matches(_ s: RemoteState, _ e: Expected) -> Bool {
        let patch = e.patch
        if let v = patch["volume"]?.doubleValue, abs(s.volume - v) > 0.01 { return false }
        if let v = patch["muted"]?.boolValue, s.muted != v { return false }
        if let v = patch["paused"]?.boolValue, s.paused != v { return false }
        if let v = patch["shuffle"]?.boolValue, s.shuffle != v { return false }
        if let v = patch["repeat"]?.stringValue, s.repeat != v { return false }
        if patch["position_ms"] != nil, let sent = e.anchor, abs(Double(s.positionMs) - sent.ms(at: Date())) > 2000 { return false }
        return true
    }
}
