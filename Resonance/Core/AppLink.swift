import Foundation

/// `resonance://open?link=…`: a music link handed over by the share menu (`ResonanceShare/`), which
/// has this file too. Search finds what it is. `resonance://playing`: a tap on a widget.
nonisolated enum AppLink {
    /// Opens Now playing.
    static let player = URL(string: "resonance://playing")!

    static func isPlayer(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "resonance" && url.host()?.lowercased() == "playing"
    }

    /// The address that opens the app with this link.
    static func opening(_ link: URL) -> URL? {
        var parts = URLComponents()
        parts.scheme = "resonance"
        parts.host = "open"
        parts.queryItems = [URLQueryItem(name: "link", value: link.absoluteString)]
        return isWeb(link) ? parts.url : nil
    }

    static func music(in url: URL) -> String? {
        guard url.scheme?.lowercased() == "resonance", url.host()?.lowercased() == "open",
              let link = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "link" })?.value,
              let parsed = URL(string: link), isWeb(parsed)
        else { return nil }
        return link
    }

    /// The first web address in a shared text ("Listen to … https://…").
    static func first(in text: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).lazy.compactMap(\.url).first(where: isWeb)
    }

    private static func isWeb(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased()) && url.host() != nil
    }
}
