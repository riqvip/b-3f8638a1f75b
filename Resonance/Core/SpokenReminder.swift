import Foundation

/// What a reminder told to Siri is about: "Play Lights Out by Lunar Isles on Resonance" is
/// "Lights Out by Lunar Isles". Siri hands over the text after "remind me to".
nonisolated struct SpokenReminder: Equatable {
    /// The music as it was named.
    var music: String
    /// Said to play it, or named Resonance: it is music for sure. Else it may be about anything ("Buy milk").
    var sure = false
    /// "This song": what is playing.
    var playing: Bool { ["this", "this song", "this track", "the song", "the playing song", "it"].contains(music.lowercased()) }

    init(_ title: String) {
        var words = title.split(whereSeparator: \.isWhitespace).map(String.init)
        func plain(_ word: String) -> String { word.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        func starts(_ with: [String]) -> Bool { words.count > with.count && zip(words, with).allSatisfy { plain($0) == $1 } }
        func ends(_ with: [String]) -> Bool { words.count > with.count && zip(words.suffix(with.count), with).allSatisfy { plain($0) == $1 } }

        let app = ["on", "in", "with", "using", "from"].flatMap { [[$0, "resonance"], [$0, "the", "resonance", "app"], [$0, "resonance", "app"]] }
        for end in app where ends(end) {
            words.removeLast(end.count)
            sure = true
            break
        }
        for word in ["remind", "me"] where starts([word]) { words.removeFirst() }
        for word in ["to", "about", "of"] where starts([word]) { words.removeFirst() }
        let asks = [["listen", "to"], ["check", "out"], ["put", "on"], ["play"], ["hear"], ["queue"]]
        for ask in asks where starts(ask) {
            words.removeFirst(ask.count)
            sure = true
            break
        }
        music = words.joined(separator: " ")
    }

    /// The moment Siri heard: "at 8" is the next 8 o'clock, "tomorrow" is 9 in the morning there. Nil without one.
    static func moment(_ due: DateComponents?, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard var due else { return nil }
        let calendar = due.calendar ?? calendar
        if due.year == nil, due.month == nil, due.day == nil {
            guard due.hour != nil || due.weekday != nil else { return nil }
            if due.hour == nil { due.hour = 9 }
            var wanted = DateComponents(hour: due.hour, minute: due.minute ?? 0)
            wanted.weekday = due.weekday
            return calendar.nextDate(after: now, matching: wanted, matchingPolicy: .nextTime)
        }
        if due.year == nil { due.year = calendar.component(.year, from: now) }
        if due.hour == nil { due.hour = 9 }
        return calendar.date(from: due)
    }
}
