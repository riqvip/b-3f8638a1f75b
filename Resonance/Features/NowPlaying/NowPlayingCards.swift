import SwiftUI

nonisolated struct CreditPerson: Codable, Hashable, Sendable {
    var name: String
    var artistId: String?
    var roles: [String]
}

nonisolated struct TrackCredits: Codable, Sendable {
    var people: [CreditPerson]
    var pending: Bool?
}

/// Credits, as in Spotify's Now playing (web `CreditsCard`): who made the song and how, each
/// with Follow, then where it plays from.
struct CreditsCard: View {
    @Environment(AppModel.self) private var model
    let track: Track
    @State private var people: [CreditPerson]?

    private var rows: [CreditPerson] {
        let base = track.artists.enumerated().map { i, a in CreditPerson(name: a.name, artistId: a.id, roles: [i == 0 ? "Main artist" : "Artist"]) }
        guard let people, !people.isEmpty else { return base }
        return people.map { p in
            let known = track.artists.first { ($0.id != nil && $0.id == p.artistId) || $0.name.lowercased() == p.name.lowercased() }
            return CreditPerson(name: p.name, artistId: p.artistId ?? known?.id, roles: p.roles)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Credits")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Theme.text)
                .padding(.bottom, 14)
            VStack(alignment: .leading, spacing: 16) {
                ForEach(Array(rows.prefix(8).enumerated()), id: \.offset) { _, a in
                    HStack(alignment: .center, spacing: 12) {
                        Button {
                            if let id = a.artistId { model.openFromSheet(.artist(id)) }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.name)
                                    .font(.system(size: 17))
                                    .foregroundStyle(Theme.text)
                                    .lineLimit(1)
                                Text(a.roles.joined(separator: ", "))
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.text2)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(a.artistId == nil)
                        if let id = a.artistId {
                            let following = model.likedArtists.contains(id)
                            OutlinePillButton(title: following ? "Following" : "Follow") {
                                model.toggleLike(artist: id, name: a.name)
                            }
                        }
                    }
                }
            }
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)
                .padding(.vertical, 16)
            VStack(alignment: .leading, spacing: 3) {
                Text("Source")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.text2)
                Text(track.local == true ? "Your file" : track.clip == true ? "Your clip" : "YouTube Music")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.text)
                Text(model.downloads.isStored(track.id) ? "Downloaded to this iPhone" : (track.cached == true ? "Stored on your server" : "Not on your server yet"))
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.text2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(PlayerStyle.cardPadding)
        .background(RoundedRectangle(cornerRadius: PlayerStyle.cardRadius, style: .continuous).fill(PlayerStyle.card))
        .task(id: track.id) { await load() }
    }

    private func load() async {
        people = nil
        guard track.local != true, let api = model.api, api.demo == nil else { return }
        for _ in 0..<15 {
            guard let r = try? await api.send("GET", "/api/tracks/\(track.id)/credits", as: TrackCredits.self) else { return }
            people = r.people
            if r.pending != true || Task.isCancelled { return }
            try? await Task.sleep(for: .seconds(4))
        }
    }
}

/// About the artist in Now playing (web `ArtistCard` plus the artist's listening stats): the
/// photo, your plays, listening time, first/last played, the bio and Follow.
struct NowArtistCard: View {
    @Environment(AppModel.self) private var model
    let artistId: String
    @State private var artist: Artist?

    private let photoHeight: CGFloat = 270

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                if let photo = artist?.aboutBig ?? artist?.bannerUrl ?? artist?.artworkUrl {
                    ArtworkView(path: photo, size: max(UIScreen.main.bounds.width - PlayerStyle.sidePadding * 2, 1), shape: .square, symbol: "person.fill")
                } else {
                    Rectangle().fill(Theme.surface3)
                        .frame(height: photoHeight)
                }
                Text("About the artist")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.55), radius: 5, y: 1)
                    .padding(.horizontal, PlayerStyle.cardPadding)
                    .padding(.top, 18)
            }
            .frame(maxWidth: .infinity)
            .frame(height: photoHeight, alignment: .top)
            .clipped()
            VStack(alignment: .leading, spacing: 12) {
                if let a = artist {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(a.name)
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                            if let plays = a.playCount, plays > 0 {
                                Text("\(plays.formatted()) \(plays == 1 ? "play" : "plays") by you")
                                    .font(.system(size: 15))
                                    .foregroundStyle(Theme.text2)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        let following = model.likedArtists.contains(a.id)
                        OutlinePillButton(title: following ? "Following" : "Follow") {
                            model.toggleLike(artist: a.id, name: a.name)
                        }
                    }
                    ArtistFullStats(artist: a)
                    if let d = a.description, !d.isEmpty {
                        Text(d)
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.text2)
                            .lineSpacing(2)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                    }
                } else {
                    ProgressView().tint(Theme.text2)
                        .frame(height: 34)
                }
            }
            .padding(.horizontal, PlayerStyle.cardPadding)
            .padding(.top, 18)
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(PlayerStyle.card)
        .clipShape(RoundedRectangle(cornerRadius: PlayerStyle.cardRadius, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: PlayerStyle.cardRadius, style: .continuous))
        .onTapGesture {
            if let a = artist { model.sheet = .about(AboutTarget(kind: "artist", id: a.id, title: a.name, subtitle: nil, artwork: a.artworkUrl)) }
        }
        .task(id: artistId) { artist = try? await model.api?.artist(artistId) }
        .accessibilityIdentifier("aboutArtistCard")
        .accessibilityAddTraits(.isButton)
    }
}

/// The full listening stats from `GET /api/artists/{id}`, worded and formatted like the web:
/// `shortTime` for "Listening time" and month-year / relative dates for first and last played.
struct ArtistFullStats: View {
    let artist: Artist
    @AppStorage("aboutLastPlayed") private var preferLast = false

    var body: some View {
        let hasListening = (artist.msPlayed ?? 0) > 0
        let hasPlayed = artist.firstPlayedAt != nil || artist.lastPlayedAt != nil
        if hasListening || hasPlayed {
            HStack(alignment: .top, spacing: 24) {
                if let ms = artist.msPlayed, ms > 0 {
                    stat(Format.shortTime(ms: ms), label: "Listening time")
                }
                if hasPlayed { played }
            }
        }
    }

    private func stat(_ value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 16, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.text)
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(Theme.text2)
        }
    }

    private var played: some View {
        let first = artist.firstPlayedAt
        let last = artist.lastPlayedAt
        let showLast = last != nil && (preferLast || first == nil)
        let value = showLast ? Format.relative(last) : (first.map(Format.monthYear) ?? "")
        let label = showLast ? "Last played" : "First played"
        return Button {
            if first != nil, last != nil { preferLast.toggle() }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)
                HStack(spacing: 4) {
                    Text(label)
                    if first != nil, last != nil {
                        Image(systemName: "arrow.left.arrow.right").font(.system(size: 10))
                    }
                }
                .font(.system(size: 13))
                .foregroundStyle(Theme.text2)
            }
        }
        .buttonStyle(.plain)
        .disabled(first == nil || last == nil)
        .accessibilityLabel("\(label): \(value)")
    }
}

/// Up next, with Open queue (web Now playing's last card).
struct UpNextCard: View {
    @Environment(AppModel.self) private var model
    let openQueue: () -> Void

    var body: some View {
        let next = model.player.upcoming.first
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Up next")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Theme.text)
                Spacer()
                Button(action: openQueue) {
                    Text("Open queue")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }
            if let next {
                Button {
                    Haptics.tap()
                    model.player.jump(to: next.uid)
                } label: {
                    HStack(spacing: 12) {
                        ArtworkView(path: next.track.artworkUrl, size: 52, shape: .rounded)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(next.track.title)
                                .font(.system(size: 16))
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                            Text(next.track.artistLine)
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.text2)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Text("Nothing queued. Songs you add with Add to queue show here.")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.text2)
            }
        }
        .padding(PlayerStyle.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: PlayerStyle.cardRadius, style: .continuous).fill(PlayerStyle.card))
    }
}

extension AppModel {
    /// The sleep timer submenu (web `sleepItem`), for this phone or the device being controlled.
    func sleepItem() -> MenuItem {
        let now = Playback(model: self)
        let label = now.sleepLabel
        return MenuItem(label.map { "Sleep timer (\($0.lowercased()))" } ?? "Sleep timer", icon: "sleep", submenu: { [weak self] in
            guard let self else { return [] }
            var items = [5, 10, 15, 30, 45, 60].map { m in
                MenuItem("\(m) minutes") { [weak self] in
                    Playback(model: self!).setSleep(minutes: m)
                    self?.say("Sleep timer set: playback stops in \(m) minutes")
                }
            }
            items.append(MenuItem("End of song", checked: now.sleepAtEndOn) { [weak self] in
                Playback(model: self!).sleepAtEnd()
                self?.say("Sleep timer set: playback stops at the end of this song")
            })
            if now.hasSleep {
                items.append(MenuItem("Turn off sleep timer", separatorBefore: true) { [weak self] in
                    Playback(model: self!).setSleep(minutes: nil)
                    self?.say("Sleep timer turned off")
                })
            }
            return items
        })
    }
}
