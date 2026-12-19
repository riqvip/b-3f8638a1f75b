import SwiftUI

/// Spotify's small filter chip in native Liquid Glass: 32 pt tall, 14 pt semibold text and a
/// small icon in a capsule. Shared by collection pages and other screens.
struct GlassChip: View {
    let title: String
    var systemImage: String?
    var selected = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            GlassChipLabel(title: title, systemImage: systemImage, selected: selected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
