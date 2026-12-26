import SwiftUI
import UIKit

/// Colours sampled from Spotify's iOS dark mode for Your Library, the profile drawer and the
/// create sheet, with light-mode partners like Theme. Nonisolated because SwiftUI resolves
/// dynamic colours off the main thread while it animates.
nonisolated enum LibraryPalette {
    private static func dynamic(_ dark: String, _ light: String) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .light ? UIColor(Color(hex: light)) : UIColor(Color(hex: dark)) })
    }

    /// The profile drawer's background (#1d1d1d over the dimmed page).
    static let panel = dynamic("#1d1d1d", "#f4f4f4")
    /// Cards inside the profile drawer (#252525).
    static let card = dynamic("#252525", "#e8e8e8")
    /// Unselected filter chips (#2c2c2c).
    static let chip = dynamic("#2c2c2c", "#e6e6e6")
    /// Circles behind the create-sheet icons and the Settings back button (#3e3e3e / #2a2a2a).
    static let iconCircle = dynamic("#3e3e3e", "#dcdcdc")
    /// Header circles on Settings (#2a2a2a).
    static let headerCircle = dynamic("#2a2a2a", "#e2e2e2")
    /// The create sheet's drag handle (#5a5a5a).
    static let handle = dynamic("#5a5a5a", "#9a9a9a")
    /// Hairlines inside cards (#303030).
    static let divider = dynamic("#303030", "#d4d4d4")
    /// Dim behind a floating sheet, as in the reference (about 80% black).
    static let sheetScrim = Color.black.opacity(0.78)
    /// Dim behind the profile drawer.
    static let drawerScrim = Color.black.opacity(0.7)
}

/// A row in Your Library: 64 pt artwork, 16 pt semibold title and 13 pt subtitle, with the
/// pin and download markers in the accent, 80 pt row height.
struct LibraryRow: View {
    let title: String
    let subtitle: String
    let artwork: String?
    var round = false
    var pinned = false
    var downloaded = false
    /// Offline and nothing of it on the phone.
    var dimmed = false
    var symbol = "music.note"
    let action: () -> Void

    var body: some View {
        Button(action: { Haptics.tap(); action() }) {
            HStack(spacing: 12) {
                ArtworkView(path: artwork, size: 64, shape: round ? .circle : .rounded, symbol: symbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        if pinned {
                            Image(systemName: "pin.fill").font(.system(size: 11)).foregroundStyle(Theme.accent)
                                .rotationEffect(.degrees(45))
                                .accessibilityLabel("Pinned")
                        }
                        if downloaded {
                            Image(systemName: "arrow.down.circle.fill").font(.system(size: 13)).foregroundStyle(Theme.accent)
                                .accessibilityLabel("Downloaded")
                        }
                        Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.text2).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(height: 80)
            .contentShape(Rectangle())
        }
        .buttonStyle(.holdable)
        .opacity(dimmed ? 0.45 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// A tile in Your Library's grid: a square (or round, for artists) cover with the title and
/// kind underneath, two columns across.
struct LibraryGridCell: View {
    let title: String
    let subtitle: String
    let artwork: String?
    var round = false
    var symbol = "music.note"
    let action: () -> Void

    var body: some View {
        Button(action: { Haptics.tap(); action() }) {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        GeometryReader { geo in
                            ArtworkView(path: artwork, size: geo.size.width, shape: round ? .circle : .rounded, symbol: symbol)
                        }
                    }
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text2)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.holdable)
    }
}
