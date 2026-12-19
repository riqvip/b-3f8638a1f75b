import SwiftUI

/// The sheet a menu asked for (`model.sheet`), shown by the root or by Now playing.
struct AppSheetView: View {
    let sheet: AppSheet

    var body: some View {
        Group {
            switch sheet {
            case .addTo(let track): AddToPlaylistSheet(track: track)
            case .editPlaylist(let id): EditPlaylistSheet(id: id)
            case .about(let target): AboutSheet(target: target)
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
                .presentationDetents(s.detents)
                .presentationDragIndicator(.visible)
        }
    }
}

extension AppSheet {
    var detents: Set<PresentationDetent> {
        switch self {
        case .addTo: [.medium, .large]
        default: [.large]
        }
    }
}
