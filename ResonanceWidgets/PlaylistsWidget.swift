import SwiftUI
import WidgetKit

nonisolated struct PlaylistsEntry: TimelineEntry {
    var date: Date
    var music: [Tile]

    struct Tile: Hashable, Sendable {
        var choice: MusicChoice
        var cover: String?
    }
}

nonisolated struct PlaylistsProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> PlaylistsEntry {
        PlaylistsEntry(date: .now, music: Array(repeating: .init(choice: .liked), count: context.family == .systemSmall ? 1 : 4))
    }

    func snapshot(for settings: PlaylistsWidgetSettings, in context: Context) async -> PlaylistsEntry {
        let entry = entry(settings, context.family)
        return entry.music.isEmpty && context.isPreview ? placeholder(in: context) : entry
    }

    func timeline(for settings: PlaylistsWidgetSettings, in context: Context) async -> Timeline<PlaylistsEntry> {
        Timeline(entries: [entry(settings, context.family)], policy: .never)
    }

    private func entry(_ settings: PlaylistsWidgetSettings, _ family: WidgetFamily) -> PlaylistsEntry {
        let known = WidgetShare.group?.music() ?? []
        return PlaylistsEntry(date: .now, music: Self.tiles(settings.picked, known: known, count: family == .systemSmall ? 1 : 4))
    }

    /// What was picked, under its name of today; the library's first ones fill the places left open.
    static func tiles(_ picked: [MusicChoice?], known: [WidgetMusic], count: Int) -> [PlaylistsEntry.Tile] {
        let picked = picked.prefix(count).map { $0 }
        var rest = known.filter { music in !picked.contains { $0?.id == music.id } }.makeIterator()
        return (0..<count).compactMap { place in
            if let choice = picked.indices.contains(place) ? picked[place] : nil {
                let now = known.first { $0.id == choice.id }
                return .init(choice: now.flatMap(MusicChoice.init) ?? choice, cover: now?.cover)
            }
            guard let next = rest.next(), let choice = MusicChoice(next) else { return nil }
            return .init(choice: choice, cover: next.cover)
        }
    }
}

struct PlaylistsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetShare.Kind.playlists, intent: PlaylistsWidgetSettings.self, provider: PlaylistsProvider()) { entry in
            PlaylistsView(music: entry.music)
        }
        .configurationDisplayName("Playlists")
        .description("Playlists, mixes, albums or artists you pick. A tap plays them on this iPhone.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

struct PlaylistsView: View {
    var music: [PlaylistsEntry.Tile]
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if music.isEmpty {
            Text(WidgetShare.group == nil ? "Resonance was installed without its shared folder." : "Open Resonance once to fill this.")
                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.72)).multilineTextAlignment(.center)
                .padding(14)
                .containerBackground(for: .widget) { Color(hex: "#121212") }
        } else if family == .systemSmall {
            small(music[0])
        } else {
            medium
        }
    }

    private func small(_ tile: PlaylistsEntry.Tile) -> some View {
        Button(intent: PlayMusicAction(tile.choice)) {
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(tile.choice.name).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                    Text(tile.choice.detail ?? tile.choice.kind.label).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.78)).lineLimit(1)
                }
                Spacer(minLength: 0)
                RoundButton(symbol: "play.fill", main: true)
            }
            .foregroundStyle(.white)
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play \(tile.choice.name)")
        .containerBackground(for: .widget) {
            Cover(file: tile.cover, symbol: tile.choice.kind.symbol, radius: 0, liked: tile.choice.kind == .liked, lift: 24)
                .overlay { LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: UnitPoint(x: 0.5, y: 0.35), endPoint: .bottom) }
        }
    }

    private var medium: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(Array(music.enumerated()), id: \.offset) { _, tile in
                Button(intent: PlayMusicAction(tile.choice)) {
                    VStack(spacing: 6) {
                        Cover(file: tile.cover, symbol: tile.choice.kind.symbol, radius: tile.choice.kind == .artist ? 40 : 7, liked: tile.choice.kind == .liked)
                            .aspectRatio(1, contentMode: .fit)
                        Text(tile.choice.name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                            .lineLimit(2, reservesSpace: true).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Play \(tile.choice.name)")
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .containerBackground(for: .widget) { Color(hex: "#121212") }
    }
}
