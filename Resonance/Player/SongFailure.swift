import Foundation

/// Why a song couldn't play, in the web app's words (`messages.ts`), and what happens next.
/// The rules are the web player's too: an error about this one song says nothing about the
/// next, so playback moves on; one that would hit every song (YouTube limiting downloads, the
/// server failing) stops, and so do several failures in a row.
nonisolated struct SongFailure: Equatable, Sendable {
    var code: String
    var message: String
    /// Whether pressing play again could work.
    var retryable: Bool

    /// Songs skipped in a row before playback stops.
    static let maxSkips = 3

    enum Next: Equatable, Sendable {
        /// Say it was skipped and play the next song.
        case skip
        /// Offline: go to the next song that is on this iPhone.
        case nextDownloaded
        /// Too many failures in a row.
        case giveUp
        /// Stay on this song and show the error.
        case stay
    }

    init(code: String) {
        self.code = code
        (message, retryable) = Self.messages[code] ?? ("Something went wrong playing this song.", true)
    }

    func next(skipped: Int, hasNext: Bool) -> Next {
        switch code {
        case "offline": .nextDownloaded
        case "source_not_found", "source_unavailable", "not_found", "playback_failed":
            skipped >= Self.maxSkips ? .giveUp : hasNext ? .skip : .stay
        default: .stay
        }
    }

    private static let messages: [String: (String, Bool)] = [
        "source_not_found": ("YouTube no longer has this song.", false),
        "source_unavailable": ("YouTube won’t give your server this song right now. Resonance will try it again later.", false),
        "source_rate_limited": ("YouTube is limiting downloads to your server right now. Try again in a few minutes.", true),
        "source_blocked": ("YouTube is refusing downloads to your server right now. Try again in a few minutes.", true),
        "source_bot_check": ("YouTube asked your server to sign in before downloading this song. Try again in a while, or add YouTube cookies in Settings → System.", true),
        "source_transient": ("Your server couldn’t reach YouTube. Try again.", true),
        "fetch_timeout": ("Getting this song from YouTube took too long. Try again.", true),
        "not_found": ("This song is no longer in your catalog.", false),
        "catalog_busy": ("Resonance is busy saving songs. Try again in a moment.", true),
        "playback_failed": ("This song couldn’t be played.", true),
        "timeout": ("Your server took too long to answer. Try again.", true),
        "unauthenticated": ("This iPhone isn’t signed in to your server any more.", true),
        "offline": ("You’re offline and this song isn’t downloaded to this iPhone.", true),
    ]
}
