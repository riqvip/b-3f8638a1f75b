import Dispatch
import Foundation
import SwiftUI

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
    struct Seen: Hashable { var state: RemoteState; var at: Date }
    struct Result: Sendable { var ok: Bool; var version: Int?; var error: String?; var state: RemoteState? }

    private(set) var me: String?
    private(set) var list: [Device] = []
    private(set) var states: [String: Seen] = [:]
    private(set) var connected = false
    /// The device you chose to control in the picker, until it goes away.
    var focusId: String?
    private var lastActive: String?
    /// A command's expected effect, shown until the device reports it (or 3 s pass).
    private var expected: (device: String, patch: [String: JSONValue], at: Date, until: Date)?

    @ObservationIgnored var api: API?
    @ObservationIgnored var player: Player!
    @ObservationIgnored var onLikes: ([String], Bool) -> Void = { _, _ in }
    @ObservationIgnored var onDownloadsChanged: () -> Void = {}
    @ObservationIgnored var say: (String) -> Void = { _ in }
    @ObservationIgnored var offer: (String, String, @escaping () -> Void) -> Void = { _, _, _ in }

    @ObservationIgnored private var task: URLSessionWebSocketTask?
    @ObservationIgnored private let session = URLSession(configuration: .default)
    @ObservationIgnored private var backoff = 1.0
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var pending: [String: CheckedContinuation<Result, Never>] = [:]
    @ObservationIgnored private var applied: [(id: String, result: Result)] = []
    @ObservationIgnored private var version = 0
    @ObservationIgnored private var signature = ""
    @ObservationIgnored private var lastSent: (position: Double, at: Date, paused: Bool)?
    @ObservationIgnored let clock = ServerClock()
    @ObservationIgnored private var lastPing = Date.distantPast
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var handoffOffered = false
    @ObservationIgnored private var followUid: String?
    @ObservationIgnored private var followLoading = false
    @ObservationIgnored private var stopped = true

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

    /// The device your controls act on: your pick while it's online; while following, the
    /// leader; else this phone while it plays; else the one that started playing last.
    var target: Device? {
        let online = list.filter(\.online)
        if let g = group, g.role == "follower" { return online.first { $0.id == g.leader } }
        if let f = focusId, let d = online.first(where: { $0.id == f }) { return d }
        if player.isPlaying || player.isBuffering { return online.first { $0.id == me } }
        if let d = playingDevices.first { return d }
        if let a = lastActive, let d = online.first(where: { $0.id == a }) { return d }
        return nil
    }

    /// Another device you control, with its state (the mini player shows it instead).
    var remote: (device: Device, state: RemoteState, at: Date)? {
        guard let d = target, d.id != me, let seen = states[d.id] else { return nil }
        if let e = expected, e.device == d.id, Date() < e.until {
            var s = seen.state
            apply(e.patch, to: &s)
            return (d, s, e.patch["position_ms"] != nil ? e.at : seen.at)
        }
        return (d, seen.state, seen.at)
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
    func loadDemo(_ demo: DemoData, controlling: Bool) {
        me = "device-phone"
        list = demo.devices
        states = ["device-mac": Seen(state: demo.macState, at: Date())]
        connected = true
        demoMode = true
        if controlling { focusId = "device-mac" }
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
        send(["type": .string("hello"), "role": .string("player"), "kind": .string("phone")])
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
                switch message {
                case .string(let text): self.handle(Data(text.utf8))
                case .data(let data): self.handle(data)
                @unknown default: break
                }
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
        guard let task, let inner = try? encoder.encode(value), let innerJSON = try? JSONDecoder().decode(JSONValue.self, from: inner) else { return }
        let message: [String: JSONValue] = ["type": .string(type), key: innerJSON]
        guard let data = try? JSONEncoder().encode(message), let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { _ in }
    }

    private func typed<T: Decodable>(_ value: JSONValue?, _ type: T.Type) -> T? {
        guard let value, let data = try? JSONEncoder().encode(value) else { return nil }
        return try? decoder.decode(T.self, from: data)
    }

    // MARK: Messages

    private func handle(_ data: Data) {
        guard let m = try? JSONDecoder().decode(JSONValue.self, from: data), let type = m["type"]?.stringValue else { return }
        switch type {
        case "welcome":
            connected = true
            backoff = 1
            me = m["device_id"]?.stringValue
            list = typed(m["devices"], [Device].self) ?? []
            var next: [String: Seen] = [:]
            if case .object(let raw)? = m["states"] {
                for (id, value) in raw { if let s = typed(value, RemoteState.self) { next[id] = Seen(state: s, at: Date()) } }
            }
            states = next
            clock.reset()
            pingBurst()
            if anotherDevicePlaying(), !player.isPlaying, group == nil {
                player.yieldToAnotherDevice()
            }
            report(force: true)
            offerHandoff()
        case "time":
            if let t0 = m["t0"]?.doubleValue, let server = m["server_ms"]?.doubleValue { clock.pong(t0: t0, serverMs: server) }
        case "devices":
            list = typed(m["devices"], [Device].self) ?? list
            for d in list where d.playing { lastActive = d.id }
            Task { await syncFollower() }
        case "departed":
            if let id = m["device_id"]?.stringValue {
                states.removeValue(forKey: id)
                if lastActive == id { lastActive = nil }
                if focusId == id { focusId = nil }
                if expected?.device == id { expected = nil }
            }
        case "state":
            guard let id = m["device_id"]?.stringValue, let s = typed(m["state"], RemoteState.self) else { return }
            let wasPaused = states[id]?.state.paused ?? true
            states[id] = Seen(state: s, at: Date())
            if !s.paused { lastActive = id }
            if let e = expected, e.device == id, matches(s, e.patch) { expected = nil }
            if id == group?.leader && isFollowing { Task { await syncFollower() } }
            if id != me, s.trackId != nil, !s.paused, wasPaused,
               !player.isPlaying, group == nil {
                player.yieldToAnotherDevice()
            }
        case "command":
            guard let id = m["id"]?.stringValue, let action = m["action"] else { return }
            Task { await onCommand(id, action, reason: m["reason"]?.stringValue) }
        case "command_result":
            guard let id = m["id"]?.stringValue, let c = pending.removeValue(forKey: id) else { return }
            c.resume(returning: Result(ok: m["ok"]?.boolValue ?? false, version: m["version"]?.intValue, error: m["error"]?.stringValue, state: typed(m["state"], RemoteState.self)))
        case "likes":
            let ids = m["track_ids"]?.arrayValue?.compactMap(\.stringValue) ?? []
            onLikes(ids, m["liked"]?.boolValue ?? true)
        case "downloads_changed":
            if m["device_id"]?.stringValue == me { onDownloadsChanged() }
        case "superseded":
            // Another connection of this phone took over (a reconnect race): start again.
            task?.cancel(with: .goingAway, reason: nil)
            closed()
        default:
            break
        }
    }

    // MARK: Player side

    private func onCommand(_ id: String, _ action: JSONValue, reason: String?) async {
        if let cached = applied.first(where: { $0.id == id })?.result {
            reply(id, cached)
            return
        }
        var result: Result
        do {
            try await apply(action, reason: reason)
            version += 1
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
        var m: [String: JSONValue] = ["type": .string("command_result"), "id": .string(id), "ok": .bool(r.ok)]
        if let v = r.version { m["version"] = .number(Double(v)) }
        if let e = r.error { m["error"] = .string(e) }
        send(m)
    }

    struct Failure: LocalizedError { var errorDescription: String? }

    private func apply(_ a: JSONValue, reason: String?) async throws {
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
            let found = try await songs(queue.map(\.trackId))
            let kept = queue.compactMap { q in found[q.trackId].map { (q, $0) } }
            guard !kept.isEmpty else { throw Failure(errorDescription: "nothing playable") }
            let current = a["current_uid"]?.stringValue
            let index = kept.firstIndex { $0.0.uid == current } ?? 0
            let context = typed(a["context"], RemoteContext.self)
            let order = a["original_order"]?.arrayValue?.compactMap(\.stringValue)
            let positions = order.map { Dictionary($0.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a }) }
            p.loadQueue(kept.map(\.1), uids: kept.map(\.0.uid), index: index,
                        context: context.map { PlayContext(type: $0.type, id: $0.id) }, title: context?.name,
                        position: (a["position_ms"]?.doubleValue ?? 0) / 1000, play: !(a["paused"]?.boolValue ?? false),
                        queued: kept.map { $0.0.queued ?? false },
                        order: positions.map { pos in kept.enumerated().map { pos[$1.0.uid] ?? $0 } })
            if let s = a["shuffle"]?.boolValue { p.adoptShuffle(s) }
            if let r = a["repeat"]?.stringValue, let mode = RepeatMode(rawValue: r) { p.setRepeat(mode) }
            if let sleep = typed(a["sleep"], SleepState.self) {
                if sleep.endOfSong { p.sleepAtEnd() } else { p.setSleep(seconds: Double(sleep.leftMs ?? 0) / 1000) }
            }
        case "continue_from":
            let ids = a["track_ids"]?.arrayValue?.compactMap(\.stringValue) ?? []
            let found = try await songs(ids)
            let picked = a["index"]?.intValue ?? 0
            let tracks = ids.compactMap { found[$0] }
            guard !tracks.isEmpty else { throw Failure(errorDescription: "nothing playable") }
            let start = ids.prefix(picked).filter { found[$0] != nil }.count
            let context = typed(a["context"], RemoteContext.self)
            p.continueFrom(tracks, at: min(start, tracks.count - 1), context: context.map { PlayContext(type: $0.type, id: $0.id) }, title: context?.name)
        case "queue_add":
            let ids = a["track_ids"]?.arrayValue?.compactMap(\.stringValue) ?? []
            let found = try await songs(ids)
            let tracks = ids.compactMap { found[$0] }
            if a["next"]?.boolValue == true { p.playNext(tracks) } else { p.addToQueue(tracks) }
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

    /// Playable songs by ID (the batch route takes 500 at a time).
    private func songs(_ ids: [String]) async throws -> [String: Track] {
        guard let api else { return [:] }
        let tracks = try await api.tracks(ids)
        return Dictionary(tracks.filter { !$0.isUnavailable }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func snapshot() -> RemoteState {
        let p = player!
        let entry = p.currentEntry
        let playing = p.isPlaying && entry != nil
        let upcoming = p.entries.dropFirst(p.index + 1)
        let track = entry.map { e in
            RemoteTrack(id: e.track.id, title: e.track.title,
                        artists: e.track.artists.compactMap { a in a.id.map { RemoteArtist(id: $0, name: a.name) } },
                        album: e.track.album.flatMap { al in al.id.map { RemoteAlbum(id: $0, title: al.title) } },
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
            queue: upcoming.prefix(100).map { QueueRef(uid: $0.uid, trackId: $0.track.id, queued: $0.queued ? true : nil) },
            queueTotal: upcoming.count, currentUid: entry?.uid,
            context: p.context.map { RemoteContext(type: $0.type, id: $0.id, name: p.contextTitle) },
            anchorMs: anchor, following: isFollowing ? group?.leader : nil,
            sleep: p.sleepAtEndOfSong ? SleepState(leftMs: nil, endOfSong: true)
                : p.sleepAt.map { SleepState(leftMs: max(0, Int($0.timeIntervalSinceNow * 1000)), endOfSong: false) })
    }

    /// Sends this phone's state when something changed (or always, with `force`), and every
    /// 5 s while playing.
    private func report(force: Bool = false) {
        guard connected else { return }
        var s = snapshot()
        let p = player!
        let sig = [s.trackId ?? "", s.currentUid ?? "", "\(s.paused)", "\(s.volume)", "\(s.muted)", "\(s.shuffle)", s.repeat,
                   s.queue.map { $0.uid + ($0.queued == true ? "*" : "") }.joined(separator: ","),
                   "\(s.context?.type ?? ""):\(s.context?.id ?? "")", "\(p.sleepAtEndOfSong)", "\(p.sleepAt?.timeIntervalSince1970 ?? 0)",
                   group?.role ?? ""].joined(separator: "|")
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
            element.key != me && !element.value.state.paused && element.value.state.trackId != nil
        }
    }

    private func tick() {
        guard connected else { return }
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
        if player.current?.id != trackId || followUid != ls.currentUid {
            followLoading = true
            defer { followLoading = false }
            guard let song = try? await songs([trackId])[trackId] else { return }
            player.applyingRemote = true
            player.loadQueue([song], index: 0, context: ls.context.map { PlayContext(type: $0.type, id: $0.id) }, title: ls.context?.name,
                             position: max(0, target), play: true)
            player.applyingRemote = false
            followUid = ls.currentUid
            return
        }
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
        guard connected else { return Result(ok: false, error: "disconnected") }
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

    /// Controls the device shown in the mini player. Settings that depend on the current state
    /// carry its version and are retried once against fresh state if another controller got in.
    func control(_ action: [String: JSONValue]) async {
        guard let r = remote else { return }
        let type = action["type"]?.stringValue ?? ""
        expect(r.device.id, r.state, action)
        let absolute = ["volume", "seek", "mute"].contains(type)
        var res = await command(r.device.id, action, expectedVersion: absolute ? nil : r.state.version)
        if !res.ok && res.error == "stale_version" && type != "toggle" {
            let seen = res.state?.version ?? r.state.version
            var fresh: Int?
            for _ in 0..<20 {
                if let v = states[r.device.id]?.state.version, v != seen { fresh = v; break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            res = await command(r.device.id, action, expectedVersion: fresh ?? states[r.device.id]?.state.version)
        }
        if !res.ok {
            expected = nil
            explain(res.error, r.device.name)
        }
    }

    func control(_ type: String, _ fields: [String: JSONValue] = [:]) {
        Task { await control(fields.merging(["type": .string(type)]) { a, _ in a }) }
    }

    /// Moves the music to `to` (the device picker).
    func transfer(to: String) async {
        let t = target
        let from: String? = if let t, t.id != me { t.id } else if player.current != nil { me } else { nil }
        guard let from, from != to else { return }
        guard connected else { return say("Not connected to your server right now.") }
        let res = await command(from, ["type": .string("transfer"), "to": .string(to), "play": .bool(true)])
        if res.ok {
            focusId = to
            Haptics.success()
            say("Playing on \(to == me ? "this iPhone" : name(to))")
        } else {
            explain(res.error, name(to))
        }
    }

    /// Controls `id` from now on (it keeps playing whatever it plays).
    func focus(_ id: String) { focusId = id }

    /// Plays songs on a chosen device (Play on…), which you then control.
    func playOn(_ id: String, _ tracks: [Track], context: PlayContext?) async {
        focusId = id
        if id == me {
            player.applyingRemote = true
            player.play(tracks, at: 0, context: context, title: nil)
            player.applyingRemote = false
            return
        }
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let queue = tracks.prefix(5000).enumerated().map { i, t in JSONValue.object(["uid": .string("o\(stamp)-\(i)"), "track_id": .string(t.id)]) }
        guard !queue.isEmpty else { return }
        let res = await command(id, ["type": .string("play_queue"), "queue": .array(queue), "current_uid": .string("o\(stamp)-0"),
                                     "position_ms": .number(0), "paused": .bool(false),
                                     "context": context.map { .object(["type": .string($0.type), "id": $0.id.map(JSONValue.string) ?? .null]) } ?? .null])
        if res.ok { say("Playing on \(name(id))") } else { explain(res.error, name(id)) }
    }

    func follow(_ id: String) async {
        guard let leader = target?.id ?? me, leader != id else { return }
        let res = await command(id, ["type": .string("follow"), "leader": .string(leader)])
        if !res.ok { explain(res.error, name(id)) }
    }

    func unfollow(_ id: String) async {
        let res = await command(id, ["type": .string("unfollow")])
        if !res.ok { explain(res.error, name(id)) }
    }

    func ungroup() async {
        guard let member = list.first(where: { $0.group != nil && $0.online }) else { return }
        let res = await command(member.id, ["type": .string("ungroup")])
        if !res.ok { explain(res.error, member.name) }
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
    private func forward(_ f: Forward) -> Bool {
        guard connected, let r = remote, r.device.canPlay else { return false }
        let id = r.device.id
        let device = r.device.name
        let send: ([String: JSONValue]) -> Void = { action in
            Task { [weak self] in
                guard let self else { return }
                let res = await self.command(id, action)
                if !res.ok { self.explain(res.error, device) }
            }
        }
        switch f {
        case .play(let tracks, let index, let context, _):
            let playable = Array(tracks.filter { !$0.isUnavailable }.prefix(5000))
            guard !playable.isEmpty else { return true }
            let picked = tracks[safe: index].flatMap { t in playable.firstIndex { $0.id == t.id } } ?? 0
            let stamp = Int(Date().timeIntervalSince1970 * 1000)
            let queue = playable.enumerated().map { i, t in JSONValue.object(["uid": .string("p\(stamp)-\(i)"), "track_id": .string(t.id)]) }
            send(["type": .string("play_queue"), "queue": .array(queue), "current_uid": .string("p\(stamp)-\(picked)"), "position_ms": .number(0),
                  "context": context.map { .object(["type": .string($0.type), "id": $0.id.map(JSONValue.string) ?? .null]) } ?? .null,
                  "paused": .bool(false)])
        case .queue(let tracks, let next):
            send(["type": .string("queue_add"), "track_ids": .array(tracks.map { .string($0.id) }), "next": .bool(next)])
            say(next ? "Playing next on \(device)" : "Added to the queue on \(device)")
        }
        return true
    }

    private func explain(_ error: String?, _ name: String) {
        switch error {
        case "device_offline", "timeout": say("\(name) isn't open right now.")
        case "disconnected": say("Not connected to your server right now.")
        default: say("\(name) couldn't do that (\(error ?? "unknown error")).")
        }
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
        expected = (device, (prev?.patch ?? [:]).merging(patch) { _, b in b },
                    patch["position_ms"] != nil ? now : (prev?.at ?? now), now.addingTimeInterval(3))
    }

    private func apply(_ patch: [String: JSONValue], to s: inout RemoteState) {
        if let v = patch["volume"]?.doubleValue { s.volume = v }
        if let v = patch["muted"]?.boolValue { s.muted = v }
        if let v = patch["paused"]?.boolValue { s.paused = v }
        if let v = patch["shuffle"]?.boolValue { s.shuffle = v }
        if let v = patch["repeat"]?.stringValue { s.repeat = v }
        if let v = patch["position_ms"]?.intValue { s.positionMs = v }
    }

    private func matches(_ s: RemoteState, _ patch: [String: JSONValue]) -> Bool {
        if let v = patch["volume"]?.doubleValue, abs(s.volume - v) > 0.01 { return false }
        if let v = patch["muted"]?.boolValue, s.muted != v { return false }
        if let v = patch["paused"]?.boolValue, s.paused != v { return false }
        if let v = patch["shuffle"]?.boolValue, s.shuffle != v { return false }
        if let v = patch["repeat"]?.stringValue, s.repeat != v { return false }
        if let v = patch["position_ms"]?.doubleValue, abs(Double(s.positionMs) - v) > 2000 { return false }
        return true
    }
}
