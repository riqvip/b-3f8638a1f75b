import Foundation

/// Reading what this phone keeps for itself (waiting changes, listens). "Can't read it" is never
/// taken for "there is nothing": the next save would write over it.
nonisolated enum SavedFile<Value: Sendable>: Sendable {
    case missing
    /// iOS doesn't hand it out yet (started in the background before the first unlock).
    case locked
    case value(Value)
    /// Unreadable: a copy is kept beside it.
    case damaged

    static func read(_ url: URL, _ decode: (Data) -> Value?) -> SavedFile {
        let files = FileManager.default
        guard files.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url) else { return .locked }
        if let value = decode(data) { return .value(value) }
        downloadLog.error("\(url.lastPathComponent, privacy: .public) can't be read; a copy is kept")
        let kept = url.deletingPathExtension().appendingPathExtension("damaged.json")
        try? files.removeItem(at: kept)
        try? files.copyItem(at: url, to: kept)
        return .damaged
    }
}

nonisolated extension SavedFile {
    /// A list where one entry this build can't read doesn't lose the others.
    static func list<Element: Decodable & Sendable>(_ url: URL, of _: Element.Type) -> SavedFile<[Element]> {
        SavedFile<[Element]>.read(url) { data in
            (try? JSONDecoder().decode([Loose<Element>].self, from: data))?.compactMap(\.value)
        }
    }
}
