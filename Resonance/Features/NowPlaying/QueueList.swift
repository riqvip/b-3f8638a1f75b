import SwiftUI
import UIKit

/// The queue, one line each: headings, notes and songs.
enum QueueLine: Identifiable, Equatable {
    enum Part: String { case queued, rest, autoplay }

    /// The song playing, with its heading; both stay on top.
    case nowHeading
    case current(Track, playing: Bool)
    case heading(Part, String, clear: Bool)
    case note(String)
    case song(Playback.Slot)

    var id: String {
        switch self {
        case .nowHeading: "heading-now"
        case .current: "current"
        case .heading(let part, _, _): "heading-\(part.rawValue)"
        case .note(let text): "note-\(text)"
        case .song(let slot): slot.uid
        }
    }

    var slot: Playback.Slot? { if case .song(let slot) = self { slot } else { nil } }

    /// At most this many songs of the list are drawn.
    static let shown = 300

    static func lines(current: Track?, playing: Bool, upNext: [Playback.Slot], rest: [Playback.Slot],
                      autoplay: [Playback.Slot], list: String?, more: Int) -> [QueueLine] {
        var lines: [QueueLine] = current.map { [.nowHeading, .current($0, playing: playing)] } ?? []
        lines.append(.heading(.queued, "Next in queue", clear: !upNext.isEmpty))
        if upNext.isEmpty {
            lines.append(.note(rest.isEmpty && autoplay.isEmpty ? "Nothing queued." : "Drag songs here to play them next."))
        }
        lines += upNext.map(QueueLine.song)
        if !rest.isEmpty {
            lines.append(.heading(.rest, list.map { "Next from: \($0)" } ?? "Next up", clear: false))
            lines += rest.prefix(shown).map(QueueLine.song)
        }
        let hidden = max(0, rest.count - shown)
        if !autoplay.isEmpty && hidden == 0 {
            lines.append(.heading(.autoplay, "Autoplay", clear: false))
            lines += autoplay.map(QueueLine.song)
        }
        if hidden + more > 0 { lines.append(.note("and \(hidden + more) more")) }
        return lines
    }

    /// The highest place a song can be dropped: right under "Next in queue".
    static func firstDrop(_ lines: [QueueLine]) -> Int {
        (lines.firstIndex { if case .heading(.queued, _, _) = $0 { true } else { false } } ?? -1) + 1
    }

    /// Where the song `uid` is once dropped: the song it plays before, and whether that is in
    /// "Next in queue".
    static func place(_ lines: [QueueLine], _ uid: String) -> (before: String?, queued: Bool) {
        guard let at = lines.firstIndex(where: { $0.id == uid }) else { return (nil, false) }
        var queued = true
        for line in lines.prefix(at) {
            if case .heading(let part, _, _) = line { queued = part == .queued }
        }
        return (lines.dropFirst(at + 1).first { $0.slot != nil }?.slot?.uid, queued)
    }
}

/// Draws the queue. UIKit's list, because SwiftUI's doesn't let a dragged row pass a heading,
/// so nothing could be dragged into "Next in queue" (seen on the phone, 2026-12-21). Rows swipe
/// as everywhere else: right adds the song to the queue, left removes it.
struct QueueList<Row: View>: UIViewRepresentable {
    let lines: [QueueLine]
    let jump: (String) -> Void
    let add: (String) -> Void
    let remove: (String) -> Void
    let move: (_ uid: String, _ before: String?, _ queued: Bool) -> Void
    @ViewBuilder let row: (QueueLine) -> Row

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UICollectionView {
        let coordinator = context.coordinator
        var config = UICollectionLayoutListConfiguration(appearance: .plain)
        config.showsSeparators = false
        config.backgroundColor = .clear
        let view = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: config))
        view.backgroundColor = .clear
        view.delegate = coordinator
        coordinator.connect(view)
        return view
    }

    func updateUIView(_ view: UICollectionView, context: Context) {
        context.coordinator.update(self)
    }

    final class Coordinator: NSObject, UICollectionViewDelegate {
        private var list: QueueList
        private var lines: [String: QueueLine] = [:]
        private var order: [String] = []
        private var source: UICollectionViewDiffableDataSource<Int, String>!
        /// A drop the player (maybe on another device) hasn't answered yet: the old order it
        /// still reports isn't drawn over the new one.
        private var dropped: (old: [String], until: Date)?

        init(_ list: QueueList) { self.list = list }

        func connect(_ view: UICollectionView) {
            let cell = UICollectionView.CellRegistration<SwipeCell, String> { [weak self] cell, _, id in
                guard let self, let line = self.lines[id] else { return }
                cell.contentConfiguration = UIHostingConfiguration { PulledRow(pull: cell.pull) { self.list.row(line) } }.margins(.all, 0)
                cell.backgroundConfiguration = .clear()
                let song = line.slot != nil
                cell.accessories = song ? [.reorder(displayed: .always)] : []
                cell.onAdd = song ? { [weak self] in self?.list.add(id) } : nil
                cell.onRemove = song ? { [weak self] in self?.list.remove(id) } : nil
            }
            source = UICollectionViewDiffableDataSource(collectionView: view) { view, path, id in
                view.dequeueConfiguredReusableCell(using: cell, for: path, item: id)
            }
            source.reorderingHandlers.canReorderItem = { [weak self] id in self?.lines[id]?.slot != nil }
            source.reorderingHandlers.didReorder = { [weak self] change in
                self?.didReorder(change.initialSnapshot.itemIdentifiers, change.finalSnapshot.itemIdentifiers)
            }
        }

        func update(_ list: QueueList) {
            self.list = list
            let ids = list.lines.map(\.id)
            let old = lines
            if let dropped {
                if ids == dropped.old && Date() < dropped.until { return }
                self.dropped = nil
            }
            lines = Dictionary(list.lines.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let changed = ids.filter { old[$0] != nil && old[$0] != lines[$0] }
            guard ids != order || !changed.isEmpty else { return }
            let animated = !order.isEmpty
            order = ids
            var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
            snapshot.appendSections([0])
            snapshot.appendItems(ids.reduce(into: (seen: Set<String>(), ids: [String]())) { r, id in
                if r.seen.insert(id).inserted { r.ids.append(id) }
            }.ids)
            snapshot.reconfigureItems(changed)
            source.apply(snapshot, animatingDifferences: animated)
        }

        private func didReorder(_ before: [String], _ after: [String]) {
            order = after
            // The one song that, taken out of both, leaves the same order.
            let moved = before.first { id in
                lines[id]?.slot != nil && before.firstIndex(of: id) != after.firstIndex(of: id)
                    && before.filter { $0 != id } == after.filter { $0 != id }
            }
            guard let moved else { return }
            let place = QueueLine.place(after.compactMap { lines[$0] }, moved)
            dropped = (before, Date().addingTimeInterval(3))
            list.move(moved, place.before, place.queued)
            // Refused or lost: back to what the player has.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(3.1))
                guard let self, self.dropped != nil else { return }
                self.update(self.list)
            }
        }

        func collectionView(_ view: UICollectionView, targetIndexPathForMoveOfItemFromOriginalIndexPath original: IndexPath,
                            atCurrentIndexPath current: IndexPath, toProposedIndexPath proposed: IndexPath) -> IndexPath {
            let first = QueueLine.firstDrop(order.compactMap { lines[$0] })
            let target = IndexPath(item: max(proposed.item, first), section: 0)
            // A tick for every place it passes, as on the web.
            if target != current { Haptics.selection() }
            return target
        }

        func collectionView(_ view: UICollectionView, shouldHighlightItemAt path: IndexPath) -> Bool { false }

        func collectionView(_ view: UICollectionView, didSelectItemAt path: IndexPath) {
            view.deselectItem(at: path, animated: false)
            guard let id = source.itemIdentifier(for: path), lines[id]?.slot != nil else { return }
            list.jump(id)
        }
    }
}
