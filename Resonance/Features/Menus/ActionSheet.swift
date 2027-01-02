import SwiftUI

/// What sits at the top of the Spotify-style action sheet: the song or collection the
/// actions belong to.
struct ActionSheetHeader {
    var artwork: String?
    var title: String
    var subtitle: String?
}

/// A menu shown as the bottom sheet (the song ⋯, its long press, and collection ⋯ buttons).
/// Items keep the web's order and wording; submenus open inside the sheet with a back button.
struct ActionSheet: View {
    let header: ActionSheetHeader?
    let items: [MenuItem]
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Submenu] = []
    @State private var detent: PresentationDetent = .medium

    struct Submenu: Identifiable {
        let id = UUID()
        let title: String
        let items: [MenuItem]
    }

    private var shownItems: [MenuItem] { path.last?.items ?? items }

    var body: some View {
        VStack(spacing: 0) {
            headerArea
            Rectangle().fill(Theme.text.opacity(0.08)).frame(height: 0.5)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shownItems) { item in
                        row(item)
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .glassSheet(detent: $detent)
    }

    @ViewBuilder private var headerArea: some View {
        if let submenu = path.last {
            HStack(spacing: 12) {
                Button {
                    Haptics.tap()
                    withAnimation(.easeInOut(duration: 0.2)) { _ = path.removeLast() }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Theme.text.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                Text(submenu.title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, PlayerStyle.sheetTitleTop)
            .padding(.bottom, 14)
        } else if let header {
            HStack(spacing: 12) {
                ArtworkView(path: header.artwork, size: 48, shape: .rounded)
                VStack(alignment: .leading, spacing: 2) {
                    Text(header.title)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    if let subtitle = header.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.text2)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, PlayerStyle.sheetTitleTop)
            .padding(.bottom, 14)
        } else {
            Color.clear.frame(height: PlayerStyle.sheetTitleTop)
        }
    }

    private func row(_ item: MenuItem) -> some View {
        Button {
            choose(item)
        } label: {
            HStack(spacing: 12) {
                // Beside rows with a cover and two lines, the plain ones start their text at the same place.
                iconView(item).frame(minWidth: shownItems.contains { $0.detail != nil } ? 40 : nil)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.label)
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(Theme.text)
                        .lineLimit(item.detail == nil ? 2 : nil)
                    if let detail = item.detail {
                        Text(detail).font(.system(size: 13)).foregroundStyle(Theme.text2)
                    }
                }
                .multilineTextAlignment(.leading)
                .padding(.vertical, item.detail == nil ? 0 : 8)
                Spacer(minLength: 8)
                if let hint = item.hint {
                    Text(hint).font(.system(size: 13)).foregroundStyle(Theme.text2)
                } else if item.checked == true {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                } else if item.submenu != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text2)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: item.artwork != nil ? 64 : 56)
            .contentShape(Rectangle())
            .opacity(item.disabled ? 0.4 : 1)
        }
        .buttonStyle(.plain)
        .disabled(item.disabled || (item.run == nil && item.submenu == nil))
        .accessibilityLabel([item.label, item.detail].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(item.checked == true ? .isSelected : [])
    }

    @ViewBuilder private func iconView(_ item: MenuItem) -> some View {
        if let artwork = item.artwork {
            ArtworkView(path: artwork, size: 40, shape: .rounded)
                .frame(width: 40, height: 40)
        } else if item.label == "New playlist" && item.icon == "plus" {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Theme.text)
                .frame(width: 24, height: 24)
                .overlay {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.bg)
                }
        } else if let icon = item.icon, icon == "heart" || icon == "heart-filled", item.label.contains("Liked Songs") {
            LikedCover(size: 24)
        } else if item.icon != nil {
            Image(systemName: MenuIcon.symbol(item.icon))
                .font(.system(size: 21, weight: .regular))
                .foregroundStyle(Theme.text)
                .frame(width: 24, height: 24)
        } else {
            Color.clear.frame(width: 24, height: 24)
        }
    }

    private func choose(_ item: MenuItem) {
        guard !item.disabled else { return }
        if let submenu = item.submenu {
            Haptics.tap()
            let children = submenu()
            withAnimation(.easeInOut(duration: 0.2)) {
                path.append(Submenu(title: item.label, items: children))
            }
            return
        }
        guard let run = item.run else { return }
        Haptics.tap()
        dismiss()
        // Lets the sheet close before a page, dialog or another sheet opens.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { run() }
    }
}

/// A sheet's items captured when the button is tapped, so later state changes don't alter it.
struct PresentedActionSheet: Identifiable {
    let id = UUID()
    var header: ActionSheetHeader?
    var items: [MenuItem]
}

extension View {
    func actionSheet(_ item: Binding<PresentedActionSheet?>) -> some View {
        sheet(item: item) { shown in
            ActionSheet(header: shown.header, items: shown.items)
        }
    }
}

/// The page's ⋯ button: opens the action sheet with the collection or song menu.
struct SheetMenuButton: View {
    let header: ActionSheetHeader
    let items: () -> [MenuItem]
    var label: String
    var color: Color = Theme.text2
    var width: CGFloat = 40
    @State private var shown: PresentedActionSheet?

    var body: some View {
        Button {
            Haptics.tap()
            shown = PresentedActionSheet(header: header, items: items())
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: width, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .actionSheet($shown)
    }
}
