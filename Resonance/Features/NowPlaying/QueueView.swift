import SwiftUI

/// The queue sheet: big Queue title, context line, now playing, Next in queue, Next from and
/// the Shuffle / Repeat / Timer bar.
struct QueueView: View {
    @Environment(AppModel.self) private var model
    @State private var detent: PresentationDetent = .medium

    var body: some View {
        let player = model.player
        let upNext = player.upNext
        let rest = player.nextFrom
        let contextName = player.contextTitle
        VStack(spacing: 0) {
            QueueHeader(title: "Queue", subtitle: contextName.map { "Playing \($0)" } ?? "Up next", device: nil)
            List {
                if let current = player.currentEntry {
                    Section {
                        QueueRow(track: current.track, current: true, isPlaying: player.isPlaying) {
                            Haptics.tap()
                            player.toggle()
                        }
                    } header: {
                        sectionHeader("Now playing")
                    }
                }
                Section {
                    if upNext.isEmpty {
                        Text(rest.isEmpty ? "Nothing queued." : "Drag songs here to play them next.")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.text2)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 4, leading: PlayerStyle.sidePadding, bottom: 8, trailing: PlayerStyle.sidePadding))
                    } else {
                        ForEach(upNext) { entry in
                            QueueRow(track: entry.track, current: false)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    Haptics.tap()
                                    player.jump(to: entry.uid)
                                }
                        }
                        .onMove { from, to in player.moveUpcoming(from: from, to: to) }
                        .onDelete { offsets in offsets.map { upNext[$0].uid }.forEach(player.remove) }
                    }
                } header: {
                    HStack(alignment: .firstTextBaseline) {
                        sectionHeader("Next in queue")
                        Spacer()
                        if !upNext.isEmpty {
                            Button("Clear") {
                                Haptics.tap()
                                player.clearQueue()
                            }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                            .textCase(nil)
                        }
                    }
                }
                if !rest.isEmpty {
                    Section {
                        ForEach(rest.prefix(300)) { entry in
                            QueueRow(track: entry.track, current: false)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    Haptics.tap()
                                    player.jump(to: entry.uid)
                                }
                        }
                        .onMove { from, to in
                            let shift = upNext.count
                            player.moveUpcoming(from: IndexSet(from.map { $0 + shift }), to: to + shift)
                        }
                        .onDelete { offsets in offsets.map { rest[$0].uid }.forEach(player.remove) }
                    } header: {
                        sectionHeader(contextName.map { "Next from: \($0)" } ?? "Next up")
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .listSectionSpacing(6)
            .environment(\.editMode, .constant(.active))
            .overlay(alignment: .top) { ToastOverlay() }
            // A safe-area bar (not an inset) so the system blurs the songs scrolling under the
            // glass buttons, as Spotify's queue does.
            .safeAreaBar(edge: .bottom, spacing: 0) {
                QueueBottomBar(player: Playback(model: model), model: model)
            }
        }
        .glassSheet(detent: $detent)
        .accessibilityIdentifier("queue")
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(Theme.text)
            .textCase(nil)
    }
}

/// The top of the queue sheet: big title and one context line, with an optional device name
/// in the accent colour.
struct QueueHeader: View {
    let title: String
    let subtitle: String?
    let device: String?
    var deviceSymbol: String = "laptopcomputer"

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(Theme.text)
            if subtitle != nil || device != nil {
                HStack(spacing: 5) {
                    if let subtitle {
                        Text(subtitle).foregroundStyle(Theme.text2)
                    }
                    if let device {
                        Image(systemName: deviceSymbol)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                        Text(device)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.accent)
                            .lineLimit(1)
                    }
                }
                .font(.system(size: 15))
                .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, PlayerStyle.sidePadding)
        .padding(.top, PlayerStyle.sheetTitleTop)
        .padding(.bottom, 8)
    }
}

/// One song in the queue: 48 pt cover, title and artist, green with an equalizer for the
/// current song (with a pause button) and the reorder handle on the others.
struct QueueRow: View {
    let track: Track
    let current: Bool
    var isPlaying = false
    var onToggle: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(path: track.artworkUrl, size: 48, shape: .rounded)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    if current {
                        EqualizerBars(playing: isPlaying, color: Theme.accent, height: 11)
                    }
                    Text(track.title)
                        .font(.system(size: 16))
                        .foregroundStyle(current ? Theme.accent : Theme.text)
                        .lineLimit(1)
                }
                Text(track.artistLine)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.text2)
                    .lineLimit(1)
            }
            if let onToggle {
                Spacer(minLength: 8)
                Button(action: onToggle) {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.bg)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Theme.text))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPlaying ? "Pause" : "Play")
            }
        }
        .padding(.vertical, 8)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 0, leading: PlayerStyle.sidePadding, bottom: 0, trailing: PlayerStyle.sidePadding))
        .contentShape(Rectangle())
    }
}

/// The bottom Shuffle / Repeat / Timer bar of the queue.
struct QueueBottomBar: View {
    let player: Playback
    let model: AppModel

    var body: some View {
        let sleepText = player.sleepLabel
        let hasSleep = player.hasSleep
        HStack(spacing: 8) {
            Button {
                player.toggleShuffle()
            } label: {
                barLabel("shuffle", "Shuffle", on: player.shuffle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.shuffle ? "Shuffle on" : "Shuffle off")

            Button {
                player.cycleRepeat()
            } label: {
                barLabel(player.repeatMode == .one ? "repeat.1" : "repeat",
                         player.repeatMode == .one ? "Repeat one" : "Repeat",
                         on: player.repeatMode != .off)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Repeat \(player.repeatMode.rawValue)")

            Menu {
                ForEach([5, 10, 15, 30, 45, 60], id: \.self) { m in
                    Button("\(m) minutes") {
                        player.setSleep(minutes: m)
                        model.say("Sleep timer set: playback stops in \(m) minutes")
                    }
                }
                Button {
                    player.sleepAtEnd()
                    model.say("Sleep timer set: playback stops at the end of this song")
                } label: {
                    if player.sleepAtEndOn {
                        Label("End of song", systemImage: "checkmark")
                    } else {
                        Text("End of song")
                    }
                }
                if hasSleep {
                    Divider()
                    Button("Turn off sleep timer") {
                        player.setSleep(minutes: nil)
                        model.say("Sleep timer off")
                    }
                }
            } label: {
                barLabel("timer", "Timer", on: hasSleep, brightWhenOff: true)
            }
            .accessibilityLabel(sleepText ?? "Sleep timer")
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
    }

    private func barLabel(_ symbol: String, _ title: String, on: Bool, brightWhenOff: Bool = false) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .frame(height: 24)
                .contentTransition(.identity)
            Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
        }
        .foregroundStyle(on ? Theme.accent : (brightWhenOff ? Theme.text : Color.white.opacity(0.55)))
        .frame(maxWidth: .infinity)
        .frame(height: 58)
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .transaction { $0.animation = nil; $0.disablesAnimations = true }
    }
}
