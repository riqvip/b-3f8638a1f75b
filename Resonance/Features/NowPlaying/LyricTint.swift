import SwiftUI

/// The lyrics' background: the web's `oklch(from <cover colour> clamp(.44, l * .8, .48) min(c, .14) h)`
/// (`LyricsView.svelte`). Dark enough for white lines and light enough for the dark ones that
/// are still to come, whatever the cover.
nonisolated enum LyricTint {
    /// The web's colour for songs without one.
    static let fallback = "#535353"

    static func color(_ hex: String?) -> Color {
        let (r, g, b) = rgb(hex ?? fallback) ?? rgb(fallback)!
        return Color(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }

    /// sRGB 0...1 for a `#rrggbb` cover colour; nil when it can't be read.
    static func rgb(_ hex: String) -> (Double, Double, Double)? {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        let (l, c, h) = oklch(Double((v >> 16) & 0xff) / 255, Double((v >> 8) & 0xff) / 255, Double(v & 0xff) / 255)
        return srgb(min(0.48, max(0.44, l * 0.8)), min(c, 0.14), h)
    }

    static func oklch(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let (r, g, b) = (linear(r), linear(g), linear(b))
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let light = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        return (light, (a * a + bb * bb).squareRoot(), atan2(bb, a))
    }

    static func srgb(_ light: Double, _ chroma: Double, _ hue: Double) -> (Double, Double, Double) {
        let a = chroma * cos(hue), bb = chroma * sin(hue)
        let l = pow(light + 0.3963377774 * a + 0.2158037573 * bb, 3)
        let m = pow(light - 0.1055613458 * a - 0.0638541728 * bb, 3)
        let s = pow(light - 0.0894841775 * a - 1.2914855480 * bb, 3)
        func gamma(_ c: Double) -> Double {
            let v = c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
            return min(1, max(0, v))
        }
        return (gamma(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
                gamma(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
                gamma(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s))
    }
}
