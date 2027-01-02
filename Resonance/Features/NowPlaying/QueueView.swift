import SwiftUI

/// The queue sheet: big Queue title, context line, now playing, Next in queue, Next from and
/// the Shuffle / Repeat / Timer bar. The same sheet whichever device plays (batch 25): every
/// change goes there through `Playback`, and the device's name shows in green when it isn't
/// this iPhone.
struct QueueView: View {
    @Environment(AppModel.self) private var model
    @State private var detent: PresentationDetent = .medium

    var body: some View {
        let player = Playback(model: model)
        let contextName = player.contextTitle
        // Once: a queue can hold thousands.
        let upcoming = player.upcoming
        let queued = Array(upcoming.prefix { $0.queued }), others = upcoming.dropFirst(queued.count)
        let lines = QueueLine.lines(current: player.track, playing: player.isPlaying, upNext: queued,
                                    rest: others.filter { !$0.autoplay }, autoplay: others.filter(\.autoplay),
                                    list: contextName, more: player.moreCount)
        VStack(spacing: 0) {
            QueueHeader(title: "Queue", subtitle: contextName.map { "Playing \($0)" } ?? "Up next",
                        device: player.remote?.device.name,
                        deviceSymbol: player.remote?.device.symbol ?? "laptopcomputer")
            QueueList(
                lines: lines,
                jump: { Haptics.tap(); player.jump(to: $0) },
                add: { uid in
                    guard let slot = player.upcoming.first(where: { $0.uid == uid }) else { return }
                    player.queueNext(slot)
                    model.say("Added to queue")
                },
                remove: { remove($0, player) },
                move: { Haptics.tap(); player.move($0, before: $1, queued: $2) }
            ) { row($0, player) }
            .ignoresSafeArea(.container, edges: .bottom)
            .overlay(alignment: .top) { ToastOverlay() }
            // A safe-area bar (not an inset) so the system blurs the songs scrolling under the
            // glass buttons, as Spotify's queue does.
            .safeAreaBar(edge: .bottom, spacing: 0) {
                QueueBottomBar(player: player, model: model)
            }
        }
        .glassSheet(detent: $detent)
        .accessibilityIdentifier("queue")
        .task(id: player.remote?.state.queue.map(\.trackId)) { await player.loadRemoteQueue() }
    }

    /// Removes a song, with Undo, which puts it back where it was (web `QueueSheet`).
    private func remove(_ uid: String, _ player: Playback) {
        let songs = player.upcoming
        guard let at = songs.firstIndex(where: { $0.uid == uid }) else { return }
        let next = songs[safe: at + 1]?.uid
        player.remove([uid])
        model.offer = AppModel.Offer(title: "Removed from queue", label: "Undo") {
            Playback(model: model).restore(songs[at], before: next)
        }
    }

    @ViewBuilder private func row(_ line: QueueLine, _ player: Playback) -> some View {
        switch line {
        case .nowHeading:
            sectionHeader("Now playing").queueText(top: 8, bottom: 6)
        case .current(let track, let playing):
            QueueRow(track: track, current: true, isPlaying: playing) {
                Haptics.tap()
                player.toggle()
            }
            .padding(.horizontal, PlayerStyle.sidePadding)
        case .heading(let part, let title, let clear):
            HStack(alignment: .firstTextBaseline) {
                sectionHeader(title)
                Spacer()
                if clear {
                    Button("Clear") {
                        Haptics.tap()
                        player.clearUpNext()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                } else if part == .autoplay {
                    Text("Similar to what you played")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.text2)
                }
            }
            .queueText(top: 14, bottom: 6)
        case .note(let text):
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(Theme.text2)
                .queueText(top: 4, bottom: 8)
        case .song(let slot):
            // The same row whichever device plays; a tap plays it there.
            QueueRow(track: slot.track, current: false)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(Theme.text)
            .textCase(nil)
    }
}

private extension View {
    /// A line of the queue that isn't a song.
    func queueText(top: CGFloat, bottom: CGFloat) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: top, leading: PlayerStyle.sidePadding, bottom: bottom, trailing: PlayerStyle.sidePadding))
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
