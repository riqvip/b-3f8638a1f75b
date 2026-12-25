import SwiftUI

/// An artist's releases (web `/artist/[id]/discography`), laid out like Spotify's Releases
/// page: the tinted header with "Releases" and its filter / sort chips, collapsible sections of
/// release rows grouped by kind (or a grid), and a floating sheet for the filter and the sort.
struct DiscographyPage: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var artist: Artist?
    @State private var failed = false
    @State private var kind = "all"
    @State private var order = "newest"
    @State private var grid = false
    @State private var collapsed: Set<String> = []
    @State private var sheet: ReleasesSheetMode?

    private static let kinds = [("all", "All"), ("albums", "Albums"), ("singles", "Singles and EPs"), ("compilations", "Compilations")]

    private struct ReleaseGroup: Identifiable {
        let id: String
        let title: String
        let items: [AlbumSummary]
    }

    private var kindTitle: String { Self.kinds.first { $0.0 == kind }?.1 ?? "All" }

    var body: some View {
        Group {
            if let artist { content(artist) }
            else if failed { unavailable }
            else { ProgressView().tint(Theme.text2).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .background(Theme.surface.ignoresSafeArea())
        .overlay(alignment: .topLeading) {
            if artist == nil {
                ArtistBackButton { dismiss() }
                    .padding(.leading, ArtistStyle.pagePadding)
                    .padding(.top, 4)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationTitle(artist?.name ?? "Releases")
        .task(id: id) { await load() }
        .accessibilityIdentifier("discography")
    }

    private func load() async {
        guard let api = model.api else { return }
        if artist == nil, let cached: Artist = await api.cachedAsync("/api/artists/\(id)") {
            guard !Task.isCancelled else { return }
            artist = cached
        }
        do {
            let fresh = try await api.artist(id)
            guard !Task.isCancelled else { return }
            artist = fresh
            failed = false
        } catch {
            guard !Task.isCancelled else { return }
            if artist == nil { failed = true }
        }
    }

    private var unavailable: some View {
        VStack(spacing: 14) {
            Image(systemName: "opticaldisc").font(.system(size: 44)).foregroundStyle(Theme.text3)
            Text("This artist couldn’t be loaded.").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.text)
            ArtistPillButton(title: "Try again") {
                failed = false
                Task { await load() }
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Data

    private func allReleases(_ a: Artist) -> [AlbumSummary] {
        let all = a.albums + a.singles
        return all.enumerated().filter { i, r in all.firstIndex { $0.id == r.id } == i }.map(\.element)
    }

    private func inKind(_ r: AlbumSummary, kind: String, artist a: Artist) -> Bool {
        switch kind {
        case "compilations": r.kind == "compilation"
        case "albums": a.albums.contains(r) && r.kind != "compilation"
        case "singles": a.singles.contains(r) && r.kind != "compilation"
        default: true
        }
    }

    private func sorted(_ list: [AlbumSummary], order: String) -> [AlbumSummary] {
        if order == "name" { return list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } }
        // Dates compare as text, however much of one is known; the same day keeps the list's order.
        let day = { (r: AlbumSummary) in r.releaseDate ?? r.year.map(String.init) ?? "" }
        let newest = list.enumerated().sorted { a, b in
            let (x, y) = (day(a.element), day(b.element))
            return x == y ? a.offset < b.offset : x > y
        }.map(\.element)
        return order == "oldest" ? newest.reversed() : newest
    }

    /// The releases for the grid view (and whether anything is shown at all).
    private func releases(_ a: Artist) -> [AlbumSummary] {
        sorted(allReleases(a).filter { inKind($0, kind: kind, artist: a) }, order: order)
    }

    /// The list view's sections: Albums, Singles and EPs and Compilations, in the chosen order.
    private func groups(_ a: Artist) -> [ReleaseGroup] {
        let base = allReleases(a).filter { inKind($0, kind: kind, artist: a) }
        let defs = [("albums", "Albums"), ("singles", "Singles and EPs"), ("compilations", "Compilations")]
        return defs.compactMap { value, title in
            let items = base.filter { r in
                switch value {
                case "albums": a.albums.contains(r) && r.kind != "compilation"
                case "singles": a.singles.contains(r) && r.kind != "compilation"
                default: r.kind == "compilation"
                }
            }
            return items.isEmpty ? nil : ReleaseGroup(id: value, title: title, items: sorted(items, order: order))
        }
    }

    private func kindOptions(_ a: Artist) -> [ReleaseKindOption] {
        let unique = allReleases(a)
        var options = [ReleaseKindOption(id: "all", label: "All", count: unique.count)]
        for (value, label) in Self.kinds.dropFirst() {
            let count = unique.filter { inKind($0, kind: value, artist: a) }.count
            if count > 0 { options.append(ReleaseKindOption(id: value, label: label, count: count)) }
        }
        return options
    }

    // MARK: Content

    private func content(_ a: Artist) -> some View {
        let unique = allReleases(a)
        let tint = ArtworkTint.color(a.artworkColor ?? a.artworkColorMuted)
        let items = releases(a)
        return VStack(spacing: 0) {
            header(a, total: unique.count, tint: tint)
            ScrollView {
                if items.isEmpty {
                    Text("No releases of this kind.")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.text2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, ArtistStyle.pagePadding)
                        .padding(.top, 26)
                } else if grid {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 14)], alignment: .leading, spacing: 18) {
                        ForEach(items) { r in
                            Card(title: r.title, subtitle: [r.year.map(String.init), r.kindLabel].compactMap { $0 }.joined(separator: " • "),
                                 artwork: r.artworkUrl, size: 170) { model.open(.album(r.id)) }
                                .contextMenu { MenuItemsView(items: model.collectionMenu(.album(r), title: r.title)) }
                        }
                    }
                    .padding(ArtistStyle.pagePadding)
                    .padding(.top, 8)
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groups(a)) { group in
                            groupHeader(group)
                            if !collapsed.contains(group.id) {
                                ForEach(group.items) { r in
                                    ReleaseListRow(release: r) { model.open(.album(r.id)) }
                                        .contextMenu { MenuItemsView(items: model.collectionMenu(.album(r), title: r.title)) }
                                }
                            }
                        }
                    }
                    .padding(.bottom, 24)
                }
            }
        }
        .sheet(item: $sheet) { mode in
            let options = kindOptions(a)
            ReleasesSheet(
                mode: mode,
                kind: kind,
                order: order,
                grid: grid,
                kindOptions: options,
                onKind: { kind = $0; sheet = nil },
                onOrder: { order = $0; sheet = nil },
                onGrid: { grid = $0; sheet = nil }
            )
            .presentationDetents([.height(ReleasesSheet.height(for: mode, optionCount: options.count))])
            .presentationDragIndicator(.hidden)
            .presentationBackground(.clear)
        }
        .animation(.easeInOut(duration: 0.2), value: grid)
    }

    private func header(_ a: Artist, total: Int, tint: Color?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ArtistBackButton { dismiss() }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, ArtistStyle.pagePadding)
            .padding(.top, 4)
            Button {
                Haptics.selection()
                sheet = .filter
            } label: {
                HStack(alignment: .center, spacing: 10) {
                    Text("Releases").font(ArtistStyle.pageTitle).foregroundStyle(Theme.text)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text.opacity(0.85))
                        .padding(.top, 4)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Releases, \(kindTitle). Change filter")
            .padding(.horizontal, ArtistStyle.pagePadding)
            .padding(.top, 16)
            HStack(spacing: 12) {
                ArtworkView(path: a.artworkUrl, size: 24, shape: .circle, symbol: "person.fill")
                (Text(a.name).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.text) +
                 Text(" · \(total) \(total == 1 ? "release" : "releases")").font(.system(size: 15)).foregroundColor(Theme.text2))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, ArtistStyle.pagePadding)
            .padding(.top, 12)
            HStack(spacing: 8) {
                ArtistHeaderChip(title: kindTitle, symbol: "slider.horizontal.3", label: "Filter by \(kindTitle)") { sheet = .filter }
                ArtistHeaderChip(title: "Sort", symbol: "line.3.horizontal.decrease", label: "Sort by") { sheet = .sort }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, ArtistStyle.pagePadding)
            .padding(.top, 14)
            Rectangle()
                .fill(ArtistStyle.hairline)
                .frame(height: 1)
                .padding(.horizontal, ArtistStyle.pagePadding)
                .padding(.top, 10)
        }
        .background(alignment: .top) {
            LinearGradient(colors: [(tint ?? Theme.surface3).opacity(0.9), Theme.surface], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .top)
        }
    }

    private func groupHeader(_ group: ReleaseGroup) -> some View {
        let isCollapsed = collapsed.contains(group.id)
        return Button {
            Haptics.selection()
            withAnimation(.easeInOut(duration: 0.2)) {
                if isCollapsed { collapsed.remove(group.id) } else { collapsed.insert(group.id) }
            }
        } label: {
            HStack(spacing: 8) {
                Text(group.title).font(ArtistStyle.sectionTitle).foregroundStyle(Theme.text)
                Spacer(minLength: 0)
                Image(systemName: isCollapsed ? "chevron.down" : "chevron.up")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text2)
            }
            .padding(.horizontal, ArtistStyle.pagePadding)
            .padding(.top, 22)
            .padding(.bottom, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(group.title), \(group.items.count) \(group.items.count == 1 ? "release" : "releases")")
        .accessibilityHint(isCollapsed ? "Expand" : "Collapse")
    }
}

/// A kind in the Releases filter sheet with how many releases it holds.
struct ReleaseKindOption: Identifiable, Hashable {
    let id: String
    let label: String
    let count: Int
}

enum ReleasesSheetMode: String, Identifiable {
    case filter, sort
    var id: String { rawValue }
}

/// Spotify's floating bottom sheet (8 pt from the screen edges, 24 pt corners, drag handle,
/// dimmed page behind): the Releases kind filter or the sort and view options.
struct ReleasesSheet: View {
    let mode: ReleasesSheetMode
    let kind: String
    let order: String
    let grid: Bool
    let kindOptions: [ReleaseKindOption]
    let onKind: (String) -> Void
    let onOrder: (String) -> Void
    let onGrid: (Bool) -> Void

    @Environment(\.dismiss) private var dismiss

    private static let orders = [("newest", "Release date"), ("oldest", "Oldest first"), ("name", "Name")]

    /// The detent height for a mode: the card plus its 8 pt bottom margin.
    static func height(for mode: ReleasesSheetMode, optionCount: Int) -> CGFloat {
        switch mode {
        case .filter:
            return 14 + 46 + CGFloat(optionCount) * 36 + 9 + 54 + 8
        case .sort:
            return 14 + 46 + CGFloat(orders.count) * 36 + 44 + 2 * 36 + 9 + 54 + 8
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(ArtistStyle.handle)
                .frame(width: 36, height: 4)
                .frame(maxWidth: .infinity)
                .padding(.top, 10)
            if mode == .filter {
                label("Filter by")
                ForEach(kindOptions) { option in
                    optionRow("\(option.label) (\(option.count))", selected: kind == option.id) { onKind(option.id) }
                }
            } else {
                label("Sort by")
                ForEach(Array(Self.orders.enumerated()), id: \.offset) { _, option in
                    optionRow(option.1, selected: order == option.0) { onOrder(option.0) }
                }
                label("View as", top: 14)
                optionRow("List", selected: !grid) { onGrid(false) }
                optionRow("Grid", selected: grid) { onGrid(true) }
            }
            Rectangle()
                .fill(ArtistStyle.hairline)
                .frame(height: 1)
                .padding(.horizontal, 16)
                .padding(.top, 8)
            Button {
                Haptics.tap()
                dismiss()
            } label: {
                Text("Cancel")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 24, style: .continuous).fill(ArtistStyle.sheet.opacity(0.86))
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .ignoresSafeArea(edges: .bottom)
        .accessibilityIdentifier(mode == .filter ? "releasesFilterSheet" : "releasesSortSheet")
    }

    private func label(_ text: String, top: CGFloat = 16) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Theme.text2)
            .frame(height: 18)
            .padding(.horizontal, 16)
            .padding(.top, top)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func optionRow(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            HStack(spacing: 12) {
                Text(title)
                    .font(.system(size: 16))
                    .foregroundStyle(selected ? Theme.accent : Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
