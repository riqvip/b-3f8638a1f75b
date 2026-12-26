import SwiftUI
import UIKit

/// Spotify-iOS measurements and small components for the artist page and its Releases page,
/// kept out of the shared Theme so the two screens stay self-contained. Nonisolated because
/// SwiftUI resolves dynamic colours off the main thread while it animates.
nonisolated enum ArtistStyle {
    private static func dynamic(_ dark: String, _ light: String) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .light ? UIColor(Color(hex: light)) : UIColor(Color(hex: dark)) })
    }

    /// Unselected filter chips (#2a2a2a over #121212).
    static let chip = dynamic("#2a2a2a", "#e4e4e4")
    /// The floating sheet card's tint, over a blur.
    static let sheet = dynamic("#242424", "#f0f0f0")
    /// The sheet's drag handle.
    static let handle = dynamic("#5a5a5a", "#8a8a8a")
    /// Header circles (the compact bar's back button, #2a2a2a).
    static let headerCircle = dynamic("#2a2a2a", "#e2e2e2")
    /// Hairlines and dividers (#262626 on #121212).
    static let hairline = dynamic("#262626", "#dedede")
    /// The About card's fill.
    static let card = dynamic("#1f1f1f", "#ececec")
    /// Unselected chips floating over the tinted Releases header.
    static let translucentChip = Color.white.opacity(0.12)

    static let pagePadding: CGFloat = 16
    /// The full-bleed banner from the top of the screen, status bar included.
    static let bannerHeight: CGFloat = 430
    /// Release-list cover (80 pt in Spotify's points; measured 88 pt in the recording).
    static let cover: CGFloat = 88
    static let pillHeight: CGFloat = 32
    static let chipHeight: CGFloat = 32
    static let backSize: CGFloat = 44
    static let sectionGap: CGFloat = 30

    static let pageTitle = Font.system(size: 30, weight: .bold)
    static let bannerTitle = Font.system(size: 46, weight: .black)
    static let sectionTitle = Font.system(size: 20, weight: .bold)
    static let rowTitle = Font.system(size: 16, weight: .regular)
    static let rowSubtitle = Font.system(size: 13, weight: .regular)
    static let pillText = Font.system(size: 15, weight: .semibold)
    static let chipText = Font.system(size: 13, weight: .medium)
    static let showAll = Font.system(size: 14, weight: .semibold)
}

/// Follow / Following, See more / See less and See discography: Spotify's outlined capsule
/// (32 pt tall, 15 pt semibold, 1 pt white outline).
struct ArtistPillButton: View {
    let title: String
    var action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Text(title)
                .font(ArtistStyle.pillText)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(height: ArtistStyle.pillHeight)
                .overlay(Capsule().stroke(Theme.text.opacity(0.45), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// A filter chip: the selected one is the inverted glass capsule, like Spotify's.
struct ArtistChip: View {
    let title: String
    var selected: Bool
    var action: () -> Void

    var body: some View {
        GlassChip(title: title, selected: selected, action: action)
    }
}

/// A chip with an icon for the Releases header ("All" / "Sort").
struct ArtistHeaderChip: View {
    let title: String
    let symbol: String
    var label: String?
    var action: () -> Void

    var body: some View {
        GlassChip(title: title, systemImage: symbol, action: action)
            .accessibilityLabel(label ?? title)
    }
}

/// The 44 pt round native glass back button.
struct ArtistBackButton: View {
    enum Style: Equatable { case overPhoto, solid }
    var style: Style = .solid
    var action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.text)
                .frame(width: ArtistStyle.backSize, height: ArtistStyle.backSize)
                .glassEffect(.regular.interactive(), in: .circle)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back")
    }
}

/// A release in the artist page's Discography section and on the Releases page: 88 pt cover,
/// title, and "Year • Kind" underneath, 104 pt row pitch.
struct ReleaseListRow: View {
    let release: AlbumSummary
    var onOpen: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            onOpen()
        } label: {
            HStack(spacing: 12) {
                ArtworkView(path: release.artworkUrl, size: ArtistStyle.cover, shape: .rounded)
                VStack(alignment: .leading, spacing: 4) {
                    Text(release.title)
                        .font(ArtistStyle.rowTitle)
                        .foregroundStyle(Theme.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text([release.year.map(String.init), release.kindLabel].compactMap { $0 }.joined(separator: " • "))
                        .font(ArtistStyle.rowSubtitle)
                        .foregroundStyle(Theme.text2)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, ArtistStyle.pagePadding)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.holdable)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
