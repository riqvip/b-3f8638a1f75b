import SwiftUI

/// What the player screens show and control: this iPhone's own player, or the device you
/// control (Devices 2.0), whose state comes over the hub.
struct Playback {
    let model: AppModel

    var remote: (device: Device, state: RemoteState, at: Date)? { model.devices.remote }
    var isRemote: Bool { remote != nil }
    var deviceName: String? { remote?.device.name }
    /// The device shown isn't open: its last song is frozen (web "Last played on …").
    var isAsleep: Bool { remote.map { model.devices.isAsleep($0.device) } ?? false }

    /// The song playing: in full once its details have loaded (cover colour, album), the
    /// reported short form until then.
    var track: Track? {
        if let r = remote {
            guard let t = r.state.track else { return nil }
            let track = model.devices.queueTracks[t.id] ?? t.asTrack
            // Played from an album, it is that album's there: the same name, link and cover here.
            guard let context, t.album?.id == context.id else { return track }
            return model.devices.placed(track, in: context)
        }
        return model.player.current
    }

    var isPlaying: Bool { remote.map { !$0.state.paused } ?? model.player.isPlaying }
    /// Loading the song, here or on the device you control (it reports it, batch 25).
    var isBuffering: Bool {
        if let r = remote { return r.state.busy != nil && !r.state.paused }
        return model.player.isBuffering && model.player.isPlaying
    }
    /// Why the song couldn't play, here or there.
    var errorMessage: String? { remote.map { $0.state.error?.message } ?? model.player.errorMessage }

    var position: Double {
        if let r = remote { return model.devices.position(r) }
        return model.player.position
    }

    /// The position this instant, read by views that draw every frame.
    var livePosition: Double { remote.map { model.devices.position($0) } ?? model.player.livePosition }

    var duration: Double {
        if let r = remote { return Double(r.state.track?.durationMs ?? 0) / 1000 }
        return model.player.duration
    }

    var shuffle: Bool { remote?.state.shuffle ?? model.player.shuffle }
    var repeatMode: RepeatMode { remote.flatMap { RepeatMode(rawValue: $0.state.repeat) } ?? model.player.repeatMode }
    var contextType: String? { remote.map { $0.state.context?.type } ?? model.player.context?.type }
    var contextTitle: String? { remote.map { $0.state.context?.name } ?? model.player.contextTitle }
    var sleepAtEndOn: Bool { remote.map { $0.state.sleep?.endOfSong == true } ?? model.player.sleepAtEndOfSong }

    /// "Stops in 12 min" / "Stops at the end of this song" (web `sleepLabel`).
    var sleepLabel: String? {
        if sleepAtEndOn { return "Stops at the end of this song" }
        if let r = remote, let left = r.state.sleep?.leftMs { return "Stops in \(max(1, Int((Double(left) / 60_000).rounded()))) min" }
        if remote == nil, let at = model.player.sleepAt { return "Stops in \(max(1, Int((at.timeIntervalSinceNow / 60).rounded()))) min" }
        return nil
    }

    var hasSleep: Bool { remote.map { $0.state.sleep != nil } ?? (model.player.sleepAt != nil || model.player.sleepAtEndOfSong) }

    func toggle() {
        if let r = remote { model.devices.control(r.state.paused ? "play" : "pause") } else { model.player.toggle() }
    }

    func next() { isRemote ? model.devices.control("next") : model.player.next() }
    func previous() { isRemote ? model.devices.control("previous") : model.player.previous() }

    func seek(to seconds: Double) {
        if isRemote { model.devices.control("seek", ["position_ms": .number((seconds * 1000).rounded())]) } else { model.player.seek(to: seconds) }
    }

    func toggleShuffle() {
        if let r = remote { Haptics.selection(); model.devices.control("shuffle", ["on": .bool(!r.state.shuffle)]) } else { model.player.toggleShuffle() }
    }

    func cycleRepeat() {
        if remote != nil {
            Haptics.selection()
            let next: RepeatMode = switch repeatMode { case .off: .all; case .all: .one; case .one: .off }
            model.devices.control("repeat", ["mode": .string(next.rawValue)])
        } else {
            model.player.cycleRepeat()
        }
    }

    func setSleep(minutes: Int?) {
        if isRemote {
            model.devices.control("sleep_timer", minutes.map { ["minutes": .number(Double($0))] } ?? [:])
        } else {
            model.player.setSleep(minutes: minutes)
        }
    }

    func sleepAtEnd() {
        if isRemote { model.devices.control("sleep_timer", ["end_of_song": .bool(true)]) } else { model.player.sleepAtEnd() }
    }

    // MARK: Lists (batch 25: the same green rows and play buttons whichever device plays)

    /// The list playing, here or on the device this iPhone controls.
    var context: PlayContext? {
        if let r = remote { return r.state.context?.list }
        return model.player.context
    }

    /// Whether a row is the song playing (green title, moving bars).
    func isCurrent(_ trackId: String) -> Bool { track?.id == trackId }

    /// Whether this release of an album is the one playing; `standard` is the album's default one,
    /// which a list without a release plays.
    func isRelease(_ list: PlayContext, standard: String?) -> Bool {
        list.isRelease(of: context, standard: standard)
    }

    /// Whether this list is the one playing and not paused (its play button shows Pause).
    func isPlaying(_ list: PlayContext) -> Bool { context == list && isPlaying }

    /// A list's play button: pauses or resumes it when it's the one playing, else starts it
    /// (on the device this iPhone controls, when it controls one).
    func playList(_ tracks: [Track], at start: Int? = nil, context list: PlayContext, title: String?) {
        if context == list { toggle() } else { model.player.play(tracks, at: start, context: list, title: title) }
    }

    // MARK: Queue

    /// One upcoming song, here or on the device this iPhone controls.
    struct Slot: Identifiable, Hashable {
        let uid: String
        let track: Track
        let queued: Bool
        let autoplay: Bool
        var id: String { uid }
    }

    var currentUid: String? { remote.map { $0.state.currentUid } ?? model.player.currentEntry?.uid }

    /// Everything after the current song. Another device's songs show once their details load
    /// (`loadRemoteQueue`).
    var upcoming: [Slot] {
        if let r = remote {
            let known = model.devices.queueTracks
            return r.state.queue.compactMap { q in
                known[q.trackId].map { track in
                    let listed = q.queued != true && q.autoplay != true
                    return Slot(uid: q.uid, track: listed ? model.devices.placed(track, in: context) : track,
                                queued: q.queued == true, autoplay: q.autoplay == true)
                }
            }
        }
        return model.player.upcoming.map { Slot(uid: $0.uid, track: $0.track, queued: $0.queued, autoplay: $0.autoplay) }
    }

    /// The first of them, without going through all.
    var nextUp: Slot? {
        if remote != nil { return upcoming.first }
        let player = model.player
        return player.entries[safe: player.index + 1].map { Slot(uid: $0.uid, track: $0.track, queued: $0.queued, autoplay: $0.autoplay) }
    }

    /// "Next in queue": the songs queued by hand.
    var upNext: [Slot] { Array(upcoming.prefix { $0.queued }) }
    /// "Next from": the rest of the list.
    var nextFrom: [Slot] { upcoming.drop { $0.queued }.filter { !$0.autoplay } }
    /// "Autoplay": similar songs added once the list ran out.
    var autoplayed: [Slot] { upcoming.drop { $0.queued }.filter(\.autoplay) }
    /// Songs the other device has beyond the 100 it reports.
    var moreCount: Int { remote.map { max(0, $0.state.queueTotal - $0.state.queue.count) } ?? 0 }

    /// Loads the details of the other device's queue songs (it reports ids only).
    func loadRemoteQueue() async {
        guard let r = remote else { return }
        await model.devices.loadQueueTracks(r.state.queue.map(\.trackId))
    }

    func jump(to uid: String) {
        if isRemote { model.devices.control("queue_jump", ["uid": .string(uid)]) } else { model.player.jump(to: uid) }
    }

    func remove(_ uids: [String]) {
        guard !uids.isEmpty else { return }
        if isRemote {
            model.devices.control("queue_remove", ["uids": .array(uids.map(JSONValue.string))])
        } else {
            uids.forEach(model.player.remove)
        }
    }

    /// Moves a song before another (nil: to the end), into or out of "Next in queue".
    func move(_ uid: String, before: String?, queued: Bool) {
        if isRemote {
            model.devices.control("queue_move", [
                "uid": .string(uid),
                "before_uid": before.map(JSONValue.string) ?? .null,
                "queued": .bool(queued),
            ])
        } else {
            model.player.move(uid: uid, before: before, queued: queued)
        }
    }

    /// Swiped right in the queue: to the end of "Next in queue"; a song already there gets
    /// another copy at its end (web `QueueSheet.addToQueue`).
    func queueNext(_ slot: Slot) {
        if slot.queued { return model.player.addToQueue([slot.track]) }
        move(slot.uid, before: upcoming.first { !$0.queued && $0.uid != slot.uid }?.uid, queued: true)
    }

    /// Puts a removed song back in front of the one it stood before (web `restoreToQueue`).
    func restore(_ slot: Slot, before: String?) {
        if isRemote {
            var args: [String: JSONValue] = ["track_ids": .array([.string(slot.track.id)]), "next": .bool(false)]
            if let before {
                args["before_uid"] = .string(before)
                args["queued"] = .bool(slot.queued)
            }
            model.devices.control("queue_add", args)
        } else if let before {
            model.player.insert([slot.track], before: before, queued: slot.queued)
        } else {
            model.player.addToQueue([slot.track])
        }
    }

    /// Empties "Next in queue".
    func clearUpNext() { remove(upNext.map(\.uid)) }
}

/// The device picker: this iPhone and every other device that can play. Tap one to move the
/// music there (or to control it when nothing plays), long-press for Play together.
struct DevicesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var volume: Double?
    @State private var renaming = false
    @State private var newName = ""
    @State private var detent: PresentationDetent = .medium

    var body: some View {
        let devices = model.devices
        let target = devices.target
        let r = devices.remote
        // A closed one is listed (greyed) even though it can't play right now.
        let others = devices.listed.filter { ($0.canPlay || !$0.online) && $0.id != r?.device.id }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Connect")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 20)
                    .padding(.top, PlayerStyle.sheetTitleTop)
                    .padding(.bottom, 14)
                if !devices.connected && !model.isDemo {
                    Label(model.offline ? "You're offline." : "Connecting to your server…", systemImage: "wifi.exclamationmark")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.text2)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 10)
                }
                deviceCard()
                if r != nil {
                    // While controlling another device, this iPhone and the rest stay one tap away.
                    VStack(spacing: 0) {
                        deviceRow(mine: true, device: devices.mine, name: "This iPhone", symbol: "iphone", active: target == nil || target?.id == devices.me)
                        ForEach(others) { d in
                            deviceRow(mine: false, device: d, name: d.name, symbol: d.symbol, active: target?.id == d.id)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 6)
                } else if !others.isEmpty {
                    Text("Other devices")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, 24)
                        .padding(.top, 22)
                        .padding(.bottom, 2)
                    VStack(spacing: 0) {
                        ForEach(others) { d in
                            deviceRow(mine: false, device: d, name: d.name, symbol: d.symbol, active: target?.id == d.id)
                        }
                    }
                    .padding(.horizontal, 8)
                }
                if !others.isEmpty || r != nil {
                    Text("Tap a device to play there, or to control what it's playing. Touch and hold for more.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.text2)
                        .padding(.horizontal, 24)
                        .padding(.top, 6)
                }
                if devices.list.contains(where: { $0.group != nil }) {
                    Button {
                        Task { await devices.ungroup() }
                    } label: {
                        actionLabel("Stop playing together", symbol: "person.2.slash", danger: true)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 8)
                    .padding(.top, 20)
                }
                if devices.connected {
                    Button {
                        newName = devices.mine?.name ?? ""
                        renaming = true
                    } label: {
                        actionLabel("Rename this iPhone", symbol: "pencil")
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 8)
                    .padding(.top, 20)
                }
            }
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .glassSheet(detent: $detent)
        .alert("Rename this iPhone", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { Task { await devices.rename(name) } }
            }
            Button("Cancel", role: .cancel) {}
        }
        .accessibilityIdentifier("devicesSheet")
    }

    @ViewBuilder private func deviceCard() -> some View {
        let devices = model.devices
        let r = devices.remote
        let name = r?.device.name ?? "This iPhone"
        let symbol = r?.device.symbol ?? "iphone"
        let playing = r.map { !$0.state.paused } ?? model.player.isPlaying
        let track: Track? = r?.state.track?.asTrack ?? model.player.current
        let asleep = r.map { devices.isAsleep($0.device) } ?? false
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(name)
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    if asleep {
                        Text(DevicePresence.closedDetail(track?.title))
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.text2)
                            .lineLimit(1)
                    } else if let track {
                        HStack(spacing: 6) {
                            EqualizerBars(playing: playing, color: Theme.accent, height: 12)
                            Text("\(track.title) – \(track.artistLine)")
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.accent)
                                .lineLimit(1)
                        }
                    } else {
                        Text(playing ? "Playing" : "Nothing playing")
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.text2)
                    }
                    if let g = r?.device.group {
                        Text(g.role == "leader" ? "Leading Play together" : "Playing together with \(devices.name(g.leader))")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.text2)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: symbol)
                    .font(.system(size: 40, weight: .regular))
                    .foregroundStyle(asleep ? Theme.text2 : Theme.accent)
                    .frame(width: 52, height: 44, alignment: .trailing)
            }
            if let r {
                HStack(spacing: 10) {
                    Image(systemName: "speaker.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.text2)
                    VolumeSlider(value: Binding(get: { volume ?? r.state.volume }, set: { volume = $0 })) { editing in
                        if !editing, let v = volume {
                            devices.control("volume", ["value": .number(v)])
                            volume = nil
                        }
                    }
                    Image(systemName: "speaker.wave.3.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.text2)
                }
                .accessibilityIdentifier("remoteVolume")
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.10)))
        .padding(.horizontal, 8)
    }

    private func deviceRow(mine: Bool, device: Device?, name: String, symbol: String, active: Bool) -> some View {
        let devices = model.devices
        let state = device.flatMap { devices.states[$0.id]?.state }
        let playing = mine ? model.player.isPlaying : (device?.playing ?? false)
        let closed = !mine && device.map { devices.isAsleep($0) } == true
        // Picking a device that's off would do nothing.
        let off = !mine && device?.online == false
        let detail: String? = if mine { model.player.isPlaying ? model.player.current?.title : nil }
            else if closed { DevicePresence.closedDetail(state?.track?.title) }
            else if let t = state?.track, playing { "\(t.title) · \(t.artistLine)" }
            // Its own music, which a tap would replace.
            else if let t = state?.track { "Paused · \(t.title)" } else { nil }
        return Button {
            Haptics.tap()
            guard let id = mine ? devices.me : device?.id else { return }
            if mine && devices.me == nil { return }
            if active { dismiss(); return }
            let hasMusic = model.player.current != nil || devices.remote != nil
            if DevicePresence.movesMusic(playing: playing, grouped: device?.group != nil, hasMusic: hasMusic) {
                Task { await devices.transfer(to: id); dismiss() }
            } else {
                devices.focus(id)
                dismiss()
            }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .regular))
                    .frame(width: 28)
                    .foregroundStyle(Theme.text2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.system(size: 17))
                        .foregroundStyle(off ? Theme.text2 : Theme.text)
                        .lineLimit(1)
                    if let detail {
                        Text(detail)
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.text2)
                            .lineLimit(1)
                    }
                    if let g = device?.group {
                        Text(g.role == "leader" ? "Leading Play together" : "Playing together with \(devices.name(g.leader))")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.text2)
                    }
                }
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.holdable)
        .disabled(off)
        .holdMenu(ActionSheetHeader(artwork: nil, title: name, subtitle: detail)) {
            guard !mine, !off, let id = device?.id else { return [] }
            return [
                device?.group != nil
                    ? MenuItem("Leave Play together", icon: "leave-together") { Task { await devices.unfollow(id) } }
                    : MenuItem("Play together", icon: "together") { Task { await devices.follow(id) } },
                playing
                    ? MenuItem("Move the music there", icon: "devices") { Task { await devices.transfer(to: id); dismiss() } }
                    : MenuItem("Control without moving the music", icon: "controls") { devices.focus(id); dismiss() },
            ]
        }
    }

    private func actionLabel(_ title: String, symbol: String, danger: Bool = false) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
            Text(title).font(.system(size: 15, weight: .semibold))
        }
        .foregroundStyle(danger ? Theme.danger : Theme.text)
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.12)))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Spotify's remote volume slider: green fill, thin white vertical knob, grey rest.
private struct VolumeSlider: View {
    @Binding var value: Double
    var onEditingChanged: (Bool) -> Void
    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let knobWidth: CGFloat = 4
            let usable = max(width - knobWidth, 1)
            let fraction = min(1, max(0, value))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.16)).frame(height: 7)
                Capsule().fill(Theme.accent)
                    .frame(width: max(7, usable * fraction + knobWidth / 2), height: 7)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.white)
                    .frame(width: knobWidth, height: 14)
                    .offset(x: usable * fraction)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if !dragging {
                            dragging = true
                            onEditingChanged(true)
                        }
                        value = max(0, min(1, Double((v.location.x - knobWidth / 2) / usable)))
                    }
                    .onEnded { v in
                        value = max(0, min(1, Double((v.location.x - knobWidth / 2) / usable)))
                        if dragging {
                            dragging = false
                            onEditingChanged(false)
                        }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("Volume")
            .accessibilityValue("\(Int((value * 100).rounded())) percent")
            .accessibilityAdjustableAction { direction in
                // As a drag does it: the change is only sent when it's let go.
                onEditingChanged(true)
                defer { onEditingChanged(false) }
                switch direction {
                case .increment: value = min(1, value + 0.05)
                case .decrement: value = max(0, value - 0.05)
                @unknown default: break
                }
            }
        }
        .frame(height: 24)
    }
}
