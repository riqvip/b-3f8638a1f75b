import SwiftUI

/// Spotify's small filter chip in native Liquid Glass: 32 pt tall, 14 pt semibold text and a
/// small icon in a capsule. Shared by collection pages and other screens.
struct GlassChip: View {
    let title: String
    var systemImage: String?
    var selected = false
    /// For a chip with a `holdMenu`.
    var holdable = false
    let action: () -> Void

    var body: some View {
        Group {
            if holdable { button.buttonStyle(.holdable) } else { button.buttonStyle(.plain) }
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var button: some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            GlassChipLabel(title: title, systemImage: systemImage, selected: selected)
        }
    }
}

/// The chip's visual, also used as the label of a `Menu` that acts as a chip.
struct GlassChipLabel: View {
    let title: String
    var systemImage: String?
    var selected = false

    var body: some View {
        let glass: Glass = selected
            ? .regular.tint(Theme.text.opacity(0.88)).interactive()
            : .regular.interactive()
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .semibold))
            }
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(selected ? Theme.bg : Theme.text)
        .padding(.horizontal, 12)
        .frame(height: 32)
        .glassEffect(glass, in: .capsule)
        .contentShape(Capsule())
    }
}

/// Behind a search field pinned at the top: solid under the status bar, gone just below the
/// field, so results fade out behind its glass instead of being cut off at its edge.
struct FieldFade: View {
    var body: some View {
        LinearGradient(stops: [
            .init(color: Theme.surface, location: 0),
            .init(color: Theme.surface.opacity(0.72), location: 0.3),
            .init(color: Theme.surface.opacity(0.34), location: 0.72),
            .init(color: Theme.surface.opacity(0), location: 1),
        ], startPoint: .top, endPoint: .bottom)
        .padding(.bottom, -14)
        // Up behind the status bar, also where the safe area isn't the page's to ignore.
        .background(alignment: .top) { Theme.surface.frame(height: 140).offset(y: -140) }
        .allowsHitTesting(false)
    }
}
