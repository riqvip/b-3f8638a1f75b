import SwiftUI

// Also part of the widgets (`ResonanceWidgets/`).
extension Color {
    nonisolated init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        if s.count == 6 { v = (v << 8) | 0xff }
        self.init(.sRGB, red: Double((v >> 24) & 0xff) / 255, green: Double((v >> 16) & 0xff) / 255,
                  blue: Double((v >> 8) & 0xff) / 255, opacity: Double(v & 0xff) / 255)
    }

    nonisolated init?(hexOrNil: String?) {
        guard let hexOrNil, !hexOrNil.isEmpty else { return nil }
        self.init(hex: hexOrNil)
    }
}
