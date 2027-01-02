import SwiftUI

/// The sheet a menu asked for (`model.sheet`), shown by the root or by Now playing.
struct AppSheetView: View {
    let sheet: AppSheet
    @State private var detent: PresentationDetent = .medium

    var body: some View {
        Group {
            switch sheet {
            case .addTo(let track): AddToPlaylistSheet(track: track).glassSheet(detent: $detent)
            case .editPlaylist(let id): EditPlaylistSheet(id: id).fullSheet()
            case .about(let target): AboutSheet(target: target).fullSheet()
            case .remind(let target, let change): RemindSheet(target: target, change: change).glassSheet(detent: $detent)
            }
        }
        .sheetDialogs()
    }
}

extension View {
    /// Presents `model.sheet` here (the root, or Now playing while it covers the root).
    func appSheets(_ model: AppModel, active: Bool = true) -> some View {
        sheet(item: Binding(get: { active ? model.sheet : nil }, set: { model.sheet = $0 })) { s in
            AppSheetView(sheet: s)
        }
    }
}

private extension View {
    func fullSheet() -> some View { presentationDetents([.large]).presentationDragIndicator(.visible) }
}
