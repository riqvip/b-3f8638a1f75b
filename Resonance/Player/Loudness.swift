import Foundation

/// How loud a song is, and how much quieter it plays for that (ADR 0159). Each song is brought to
/// the same loudness, except where songs follow each other on their album: those keep the levels
/// they were made with, so nothing jumps where one runs into the next. The web's `levels.ts`.
nonisolated struct Loudness: Hashable, Sendable {
    /// In LUFS; nil when not measured.
    var song: Double?
    var album: Double?

    static let target: Double = -14

    /// Never above 1: a player's volume can't boost.
    func gain(onAlbum: Bool) -> Float {
        guard let lufs = (onAlbum ? album : nil) ?? song, lufs.isFinite else { return 1 }
        return Float(min(1, pow(10, (Self.target - lufs) / 20)))
    }

    /// The loudness of a downloaded song's album, over the songs of it that are on this phone: the
    /// mean of their power by length, as the server does it. Nil with fewer than two.
    static func album(of song: StoredSong, among stored: some Sequence<StoredSong>) -> Double? {
        guard let album = song.track?.album?.id else { return nil }
        var power = 0.0, length = 0.0, songs = 0
        for s in stored where s.track?.album?.id == album {
            guard let lufs = s.lufs, lufs.isFinite, let ms = s.track?.durationMs, ms > 0 else { continue }
            power += Double(ms) * pow(10, lufs / 10)
            length += Double(ms)
            songs += 1
        }
        return songs > 1 ? 10 * log10(power / length) : nil
    }
}

nonisolated extension Track {
    /// This song comes right after `before` on the same album, also from one disc to the next.
    func follows(_ before: Track) -> Bool {
        guard let album = album?.id, album == before.album?.id, let no = trackNo, let last = before.trackNo else { return false }
        let disc = discNo ?? 1, lastDisc = before.discNo ?? 1
        return disc == lastDisc ? no == last + 1 : disc == lastDisc + 1 && no == 1
    }
}
