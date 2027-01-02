import SwiftUI
import UIKit

/// The web app's colour tokens (web/src/app.css), with light-mode partners. Nonisolated: SwiftUI
/// resolves dynamic colours off the main thread while it animates, and a main-actor provider
/// closure crashes there (seen on the phone when the library filter animated).
nonisolated enum Theme {
    private static func dynamic(_ dark: String, _ light: String) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .light ? UIColor(Color(hex: light)) : UIColor(Color(hex: dark)) })
    }

    static let bg = dynamic("#000000", "#ffffff")
    static let surface = dynamic("#121212", "#f6f6f6")
    static let surface2 = dynamic("#1f1f1f", "#ededed")
    static let surface3 = dynamic("#2a2a2a", "#e2e2e2")
    static let text = dynamic("#ffffff", "#0a0a0a")
    static let text2 = dynamic("#b3b3b3", "#5e5e5e")
    static let text3 = dynamic("#a7a7a7", "#6a6a6a")
    /// The accent the owner picked in Settings → General (or the song's colour), resolved when drawn.
    static let accent = Color(UIColor { _ in UIColor(Color(hex: AccentStore.hex)) })
    static let accentInk = Color(hex: "#000000")
    static let danger = Color(hex: "#ff5c5c")

    static let pagePadding: CGFloat = 16
}

/// Artwork-derived tints sit behind white text (the player gradient, lyrics card and page
/// headers). Keep the hue and saturation but reduce HSB brightness until white text has at
/// least 4.5:1 contrast; near-greys become a dark neutral so black-and-white covers don't
/// produce a light grey card.
nonisolated enum ArtworkTint {
    /// WCAG relative luminance limit for 4.5:1 white text is 0.183; keep headroom for rounding.
    static let maxLuminance = 0.17
    /// HSB saturation below which a colour reads as grey.
    static let greySaturation = 0.08
    /// Neutral dark grey for black-and-white artwork (about 10.9:1 with white).
    static let neutralHex = "#3a3a3a"

    /// The tint lowered to stay readable behind white text, as `#rrggbb`; nil for non-hex input.
    static func adjustedHex(_ hex: String?) -> String? {
        guard let rgb = parse(hex) else { return nil }
        let r = Double(rgb.r) / 255, g = Double(rgb.g) / 255, b = Double(rgb.b) / 255
        let maxC = max(r, g, b), minC = min(r, g, b)
        let saturation = maxC == 0 ? 0 : (maxC - minC) / maxC
        if saturation < greySaturation { return neutralHex }
        if relativeLuminance(r, g, b) <= maxLuminance {
            return String(format: "#%02x%02x%02x", rgb.r, rgb.g, rgb.b)
        }
        // Scaling all channels by the same factor keeps HSB hue and saturation; find the
        // brightest factor whose relative luminance stays under the cap.
        var lo = 0.0, hi = 1.0
        for _ in 0..<24 {
            let mid = (lo + hi) / 2
            if relativeLuminance(r * mid, g * mid, b * mid) <= maxLuminance { lo = mid } else { hi = mid }
        }
        let out = [rgb.r, rgb.g, rgb.b].map { UInt8(Double($0) * lo) }
        return String(format: "#%02x%02x%02x", out[0], out[1], out[2])
    }

    /// A contrast-safe tint for `hex`, or nil when it can't be parsed.
    static func color(_ hex: String?) -> Color? {
        adjustedHex(hex).map { Color(hex: $0) }
    }

    private static func parse(_ hex: String?) -> (r: UInt8, g: UInt8, b: UInt8)? {
        guard var s = hex?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        return (UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff))
    }

    private static func relativeLuminance(_ r: Double, _ g: Double, _ b: Double) -> Double {
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }
}

nonisolated extension Font {
    static let pageTitle = Font.system(size: 28, weight: .bold)
    static let sectionTitle = Font.system(size: 22, weight: .bold)
    static let rowTitle = Font.system(size: 16, weight: .regular)
    static let rowSubtitle = Font.system(size: 13, weight: .regular)
}

/// The big round play button of list headers.
struct PlayButton: View {
    var playing: Bool
    var size: CGFloat = 56
    var action: () -> Void
    var body: some View {
        Button(action: { Haptics.tap(); action() }) {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(Theme.accentInk)
                .offset(x: playing ? 0 : size * 0.03)
                .frame(width: size, height: size)
                .background(Circle().fill(Theme.accent))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playing ? "Pause" : "Play")
        .accessibilityIdentifier("playButton")
    }
}

struct IconButton: View {
    let symbol: String
    var size: CGFloat = 22
    var tint: Color = Theme.text2
    var label: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .regular)).foregroundStyle(tint)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct ExplicitBadge: View {
    var body: some View {
        Text("E").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.bg)
            .frame(width: 15, height: 15).background(RoundedRectangle(cornerRadius: 2).fill(Theme.text2))
            .accessibilityLabel("Explicit")
    }
}

/// Spotify-style filter chip.
struct Chip: View {
    let title: String
    var selected: Bool
    var action: () -> Void
    var body: some View {
        Button(action: { Haptics.selection(); action() }) {
            Text(title).font(.system(size: 14, weight: .medium))
                .foregroundStyle(selected ? Theme.bg : Theme.text)
                .padding(.horizontal, 14).frame(height: 32)
                .background(Capsule().fill(selected ? Theme.text : Theme.surface2))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct LoadingView: View {
    var body: some View {
        ProgressView().tint(Theme.text2).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ErrorView: View {
    let error: Error
    var retry: () async -> Void
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: (error as? APIError)?.code == "offline" ? "wifi.slash" : "exclamationmark.triangle")
                .font(.system(size: 34)).foregroundStyle(Theme.text3)
            Text(error.localizedDescription).font(.callout).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
            Button("Try again") { Task { await retry() } }.buttonStyle(.glass)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A top gradient from a cover's colour, as list pages and Now playing use.
struct TintBackground: View {
    var color: Color?
    var height: CGFloat = 420
    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [(color ?? Theme.surface3).opacity(0.85), Theme.bg], startPoint: .top, endPoint: .bottom)
                .frame(height: height)
            Theme.bg
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// A cover-coloured glow at the top of a page that scrolls away with the content, so the
    /// system's blurred top bar never holds a tint over unrelated rows.
    func scrollingTint(_ color: Color?, height: CGFloat = 420) -> some View {
        background(alignment: .top) {
            LinearGradient(colors: [(color ?? Theme.surface3).opacity(0.85), Theme.bg.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: height + 300)
                .offset(y: -300)
                .allowsHitTesting(false)
        }
    }
}
