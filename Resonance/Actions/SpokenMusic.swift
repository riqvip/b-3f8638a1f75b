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
        let artists = Self.words(artist ?? "")
        var score: Int
        if names != words, Self.otherNames(candidate).contains(where: { Self.words($0) == words }) {
            // "heart" for "<3": below a playlist that is really called "Heart", above "Heart Songs".
            score = 92
        } else if let by, names == name, by.allSatisfy(artists.contains) {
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

    /// Added to the score, for things of the same name: yours come first, whatever they are, then the kind meant most often.
    static func rank(_ kind: Kind, mix: Bool = false, mine: Bool) -> Int {
        let often = switch kind {
        case .playlist: mix ? 1 : 6
        case .artist: 5
        case .song: 4
        case .album: 2
        }
        return often + (mine ? 7 : 0)
    }

    /// Signs people read as a word, longest first.
    private static let signs: [(sign: String, words: [String])] = [
        ("</3", ["broken heart"]), ("<3", ["heart", "less than three", "less than 3"]),
        (":-)", ["smile"]), (":)", ["smile"]), (":-(", ["sad"]), (":(", ["sad"]), (";)", ["wink"]), (":D", ["grin"]),
    ]
    /// What an emoji's Unicode name has and nobody says ("HEAVY BLACK HEART").
    private static let unsaid: Set<String> = ["heavy", "black", "white", "sign", "symbol", "medium", "large", "small"]

    /// How a name with signs or emoji in it is said: "<3" is "heart", "Gym 🔥" is "Gym fire". Empty for other names.
    static func otherNames(_ name: String) -> [String] {
        var names = [name]
        for (sign, words) in signs where names[0].contains(sign) {
            names = words.flatMap { word in names.map { $0.replacingOccurrences(of: sign, with: " \(word) ") } }
        }
        let said = names.map { text in
            text.map { letter -> String in
                guard let scalar = letter.unicodeScalars.first, scalar.properties.isEmoji, !scalar.isASCII, let known = scalar.properties.name else { return String(letter) }
                return " " + known.lowercased().split(separator: " ").map(String.init).filter { !unsaid.contains($0) }.joined(separator: " ") + " "
            }.joined().split(separator: " ").joined(separator: " ")
        }
        return said.filter { $0 != name && $0.contains(where: \.isLetter) }
    }

    /// Lowercase words without accents and signs. A name of signs only ("<3") stays.
    static func words(_ text: String) -> [String] {
        let plain = text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).lowercased()
            .replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "'", with: "")
        let words = plain.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return plain.contains(where: \.isLetter) ? words : plain.split(separator: " ").map(String.init)
    }
}
