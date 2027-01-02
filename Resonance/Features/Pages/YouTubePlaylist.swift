import SwiftUI
import UIKit

/// A YouTube Music playlist that isn't in the library. `PlaylistPage` shows it like one that is.
nonisolated struct YtPlaylist: Codable, Hashable, Sendable {
    nonisolated struct Item: Codable, Hashable, Sendable { var position: Int?; var track: Track }
    var playlistId: String
    var title: String
    var author: String?
    var authorId: String?
    var description: String?
    var artworkUrl: String?
    var artworkColor: String?
    var trackCount: Int?
    var durationMs: Int?
    var followedId: String?
    var items: [Item]

    var asPlaylist: Playlist {
        Playlist(id: "yt:\(playlistId)", name: title, origin: PlaylistOrigin(kind: "youtube", playlistId: playlistId, author: author),
                 description: description, coverUrl: artworkUrl, coverColor: artworkColor, trackCount: trackCount, durationMs: durationMs,
                 readOnly: true, items: items.enumerated().map { i, item in PlaylistItem(id: "\(playlistId)-\(i)", track: item.track) })
    }

    @MainActor static func address(_ id: String) -> URL? { URL(string: "https://music.youtube.com/playlist?list=\(id.queryEscaped)") }
}

extension AppModel {
    /// Web `ytPlaylistMenu` before it is followed: the shared list items, Add to Your Library, Share.
    func unsavedPlaylistMenu(_ id: String, title: String, artwork: String?, songs: [Track], follow: @escaping () -> Void) -> [MenuItem] {
        var items = collectionMenu(.chart(songs), title: title, songs: songs)
        items.removeAll { $0.label == "Download" }
        var slots = MenuSlots()
        slots.library = [MenuItem("Add to Your Library", icon: "add-circle", run: follow)]
        slots.remind = remindItem(ReminderTarget(kind: .youtube, id: id, title: title, subtitle: "Playlist", artwork: artwork))
        slots.share = MenuItem("Share", icon: "share", submenu: {
            [MenuItem("Copy link to playlist", icon: "copy") { [weak self] in
                UIPasteboard.general.url = YtPlaylist.address(id)
                self?.say("Link copied to clipboard")
            }]
        })
        return items + orderMenu(slots).enumerated().map { i, item in var c = item; if i == 0 { c.separatorBefore = true }; return c }
    }
}
