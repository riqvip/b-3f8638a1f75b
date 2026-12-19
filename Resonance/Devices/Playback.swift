import SwiftUI

/// What the player screens show and control: this iPhone's own player, or the device you
/// control (Devices 2.0), whose state comes over the hub.
struct Playback {
    let model: AppModel

    var remote: (device: Device, state: RemoteState, at: Date)? { model.devices.remote }
    var isRemote: Bool { remote != nil }
    var deviceName: String? { remote?.device.name }

    var track: Track? {
        if let r = remote { return r.state.track?.asTrack }
        return model.player.current
    }

    var isPlaying: Bool { remote.map { !$0.state.paused } ?? model.player.isPlaying }
    var isBuffering: Bool { remote == nil && model.player.isBuffering && model.player.isPlaying }

    var position: Double {
        if let r = remote { return model.devices.position(r) }
        return model.player.position
    }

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
        let others = devices.others.filter { $0.canPlay && $0.id != r?.device.id }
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
                    Text("Tap a device to play there. Touch and hold to play on both together.")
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
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(name)
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    if let track {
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
                    .foregroundStyle(Theme.accent)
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
        let detail: String? = if mine { model.player.isPlaying ? model.player.current?.title : nil }
            else if let t = state?.track, playing { "\(t.title) · \(t.artistLine)" } else { nil }
        return Button {
            Haptics.tap()
            guard let id = mine ? devices.me : device?.id else { return }
            if mine && devices.me == nil { return }
            let somethingPlays = model.player.current != nil || devices.remote != nil
            if active && !mine { dismiss(); return }
            if somethingPlays {
                Task { await devices.transfer(to: id); dismiss() }
            } else {
                if mine { devices.focusId = nil } else { devices.focus(id) }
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
                        .foregroundStyle(Theme.text)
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
        .buttonStyle(.plain)
        .contextMenu {
            if !mine, let id = device?.id {
                if device?.group != nil {
                    Button { Task { await devices.unfollow(id) } } label: { Label("Leave Play together", systemImage: "person.2.slash") }
                } else {
                    Button { Task { await devices.follow(id) } } label: { Label("Play together", systemImage: "person.2.wave.2") }
                }
                Button { devices.focus(id); dismiss() } label: { Label("Control without moving the music", systemImage: "slider.horizontal.3") }
            }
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

/// The queue of the device you control: its next songs, tap to play one, swipe to remove.
struct RemoteQueueView: View {
    @Environment(AppModel.self) private var model
    @State private var tracks: [String: Track] = [:]
    @State private var detent: PresentationDetent = .medium

    var body: some View {
        let r = model.devices.remote
        let player = Playback(model: model)
        let contextName = r?.state.context?.name
        VStack(spacing: 0) {
            QueueHeader(title: "Queue",
                        subtitle: contextName.map { "Playing \($0) on" } ?? "Playing on",
                        device: r?.device.name,
                        deviceSymbol: r?.device.symbol ?? "laptopcomputer")
            List {
                if let r {
                    if let remoteTrack = r.state.track {
                        let t = remoteTrack.asTrack
                        Section {
                            QueueRow(track: t, current: true, isPlaying: !r.state.paused) {
                                Haptics.tap()
                                model.devices.control(r.state.paused ? "play" : "pause")
                            }
                        } header: {
                            sectionHeader("Now playing")
                        }
                    }
                    Section {
                        ForEach(r.state.queue, id: \.uid) { q in
                            let t = tracks[q.trackId]
                            Button {
                                Haptics.tap()
                                model.devices.control("queue_jump", ["uid": .string(q.uid)])
                            } label: {
                                if let t {
                                    QueueRow(track: t, current: false)
                                } else {
                                    QueueRow(track: Track(id: q.trackId, title: "…", artists: []), current: false)
                                }
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button("Remove", role: .destructive) {
                                    model.devices.control("queue_remove", ["uids": .array([.string(q.uid)])])
                                }
                            }
                        }
                        if r.state.queueTotal > r.state.queue.count {
                            Text("and \(r.state.queueTotal - r.state.queue.count) more")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.text2)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 4, leading: PlayerStyle.sidePadding, bottom: 8, trailing: PlayerStyle.sidePadding))
                        }
                    } header: {
                        sectionHeader(contextName.map { "Next from: \($0)" } ?? "Next up")
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .listSectionSpacing(6)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                QueueBottomBar(player: player, model: model)
            }
        }
        .glassSheet(detent: $detent)
        .task(id: r?.state.queue.map(\.trackId)) {
            guard let ids = r?.state.queue.map(\.trackId), let api = model.api else { return }
            let missing = ids.filter { tracks[$0] == nil }
            guard !missing.isEmpty, let found = try? await api.tracks(missing) else { return }
            for t in found { tracks[t.id] = t }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(Theme.text)
            .textCase(nil)
    }
}
