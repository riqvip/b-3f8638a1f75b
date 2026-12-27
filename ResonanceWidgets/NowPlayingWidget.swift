import SwiftUI
import WidgetKit

nonisolated struct SongEntry: TimelineEntry {
    var date: Date
    var song: WidgetSong?

    static let sample = SongEntry(date: .now, song: WidgetSong(id: "", title: "Song title", artist: "Artist", color: "#5a3a22", playing: true, saved: true))
}

nonisolated struct SongProvider: TimelineProvider {
    func placeholder(in context: Context) -> SongEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (SongEntry) -> Void) {
        let song = WidgetShare.group?.song()
        completion(song == nil && context.isPreview ? .sample : SongEntry(date: .now, song: song?.at(.now)))
    }

    /// The app asks for a new one on every change. Without the app nothing comes any more, so after
    /// the song's end this shows it as stopped by itself.
    func getTimeline(in context: Context, completion: @escaping (Timeline<SongEntry>) -> Void) {
        let song = WidgetShare.group?.song()
        var entries = [SongEntry(date: .now, song: song?.at(.now))]
        if let song, let until = song.playingUntil, until > .now { entries.append(SongEntry(date: until, song: song.at(until))) }
        completion(Timeline(entries: entries, policy: .never))
    }
}

struct NowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetShare.Kind.nowPlaying, provider: SongProvider()) { entry in
            NowPlayingView(song: entry.song)
        }
        .configurationDisplayName("Now Playing")
        .description("The song that’s playing, here or on another device.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

struct NowPlayingView: View {
    var song: WidgetSong?
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let song {
                if family == .systemSmall { small(song) } else { medium(song) }
            } else {
                empty
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .widgetURL(AppLink.player)
        .containerBackground(for: .widget) {
            let color = Color(hex: song?.color ?? "#262626")
            LinearGradient(colors: [color, color.mix(with: .black, by: 0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private func small(_ song: WidgetSong) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Cover(file: song.cover).frame(width: 74, height: 74).shadow(color: .black.opacity(0.35), radius: 5, y: 3)
                Spacer(minLength: 0)
                mark(song)
            }
            Spacer(minLength: 6)
            HStack(alignment: .bottom, spacing: 8) {
                names(song, size: 14)
                Spacer(minLength: 0)
                playPause(song)
            }
        }
    }

    private func medium(_ song: WidgetSong) -> some View {
        HStack(spacing: 14) {
            Cover(file: song.cover, radius: 9).aspectRatio(1, contentMode: .fit).shadow(color: .black.opacity(0.35), radius: 6, y: 3)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    Text(song.device.map { "On \($0)" } ?? "On this iPhone").font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                    Spacer(minLength: 4)
                    mark(song)
                }
                Spacer(minLength: 4)
                names(song, size: 16)
                Spacer(minLength: 8)
                HStack(spacing: 10) {
                    // Saves only: taking a song out by a stray tap would lose its place in the playlist.
                    Button(intent: LikeSongAction(.like)) { RoundButton(symbol: song.saved ? "heart.fill" : "heart") }
                        .accessibilityLabel(song.saved ? "Saved" : "Save this song")
                    playPause(song)
                    Button(intent: SkipSongAction(.next)) { RoundButton(symbol: "forward.end.fill") }.accessibilityLabel("Next song")
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func names(_ song: WidgetSong, size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(song.title).font(.system(size: size, weight: .semibold)).lineLimit(1)
            Text(song.artist).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
        }
    }

    private func playPause(_ song: WidgetSong) -> some View {
        // What the button shows is what it does, also when the widget is behind.
        Button(intent: PlayPauseAction(song.playing ? .pause : .play)) { RoundButton(symbol: song.playing ? "pause.fill" : "play.fill", main: true) }
            .buttonStyle(.plain)
            .accessibilityLabel(song.playing ? "Pause" : "Play")
    }

    private func mark(_ song: WidgetSong) -> some View {
        Image(systemName: "waveform").font(.system(size: 14, weight: .semibold)).opacity(song.playing ? 0.9 : 0.35).accessibilityHidden(true)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "waveform").font(.system(size: 22, weight: .semibold))
            Spacer(minLength: 0)
            Text(WidgetShare.group == nil ? "Not available" : "Nothing playing").font(.system(size: 14, weight: .semibold))
            Text(WidgetShare.group == nil ? "Resonance was installed without its shared folder." : "Play something in Resonance.")
                .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.72))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
