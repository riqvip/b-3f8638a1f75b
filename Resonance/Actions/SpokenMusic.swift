import Foundation

/// What somebody asked Siri for ("my gym playlist", "Reunion by M83"), and which music fits it.
nonisolated struct SpokenMusic: Equatable {
    enum Kind: Equatable { case song, album, artist, playlist }

    /// The whole request without words like "play" or "my".
    var words: [String]
    /// Before and after "by": "Stand by Me" is also a title, so `words` counts too.
    var name: [String]
    var by: [String]?
    var kind: Kind?

    init(_ said: String) {
        var words = Self.words(said)
        while let first = words.first, words.count > 1, ["play", "my", "the", "some", "a", "please"].contains(first) { words.removeFirst() }
        let kinds: [String: Kind] = ["song": .song, "track": .song, "album": .album, "record": .album, "artist": .artist, "band": .artist,
                                     "playlist": .playlist, "mix": .playlist]
        // "the album X", "X playlist"; a name that is only the word stays as it is.
        if words.count > 1, let first = words.first, let kind = kinds[first] {
            self.kind = kind
            words.removeFirst()
            if words.count > 1, ["called", "named"].contains(words[0]) { words.removeFirst() }
        } else if words.count > 1, let last = words.last, last != "mix", let kind = kinds[last] {
            self.kind = kind
            words.removeLast()
        }
        self.words = words
        name = words
        if let at = words.lastIndex(of: "by"), at > 0, at + 1 < words.count {
            name = Array(words[..<at])
            by = Array(words[(at + 1)...])
            // "songs by M83", "something by M83"
            if ["songs", "music", "something", "anything"].contains(name.joined(separator: " ")) {
                kind = .artist
                self.words = by ?? words
                name = self.words
                by = nil
            }
        }
    }

    /// For a search: "Reunion M83".
    var terms: String { (name + (by ?? [])).joined(separator: " ") }

    /// How well a name fits, nil when it doesn't. 100 and more is the very name that was said.
    func score(_ candidate: String, artist: String? = nil, kind: Kind) -> Int? {
        let names = Self.words(candidate)
        if Self.sayings[candidate]?.contains(words.joined(separator: " ")) == true { return 100 + (self.kind == nil || self.kind == kind ? 0 : -45) }
        let artists = Self.words(artist ?? "")
        var score: Int
        if let by, names == name, by.allSatisfy(artists.contains) {
            score = 120
        } else if names == words || names.joined() == words.joined() {
            score = 100
        } else if let by, by.allSatisfy(artists.contains), name.allSatisfy(names.contains) {
            // "Alive by Pearl Jam" for "Alive (Remastered)"
            score = 90
        } else if words.allSatisfy(names.contains) {
            score = 60
        } else if words.allSatisfy((names + artists).contains) {
            score = 50
        } else {
            return nil
        }
        if let asked = self.kind { score += asked == kind ? 40 : -45 }
        return score
    }

    /// Names nobody can say as they are written.
    private static let sayings: [String: Set<String>] = [
        "<3": ["heart", "hearts", "less than three", "less than 3", "smaller than three", "love heart"],
    ]

    /// Lowercase words without accents and signs. A name of signs only ("<3") stays.
    static func words(_ text: String) -> [String] {
        let plain = text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).lowercased()
            .replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "'", with: "")
        let words = plain.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return plain.contains(where: \.isLetter) ? words : plain.split(separator: " ").map(String.init)
    }
}
