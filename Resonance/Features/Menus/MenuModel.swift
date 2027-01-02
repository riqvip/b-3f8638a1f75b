import SwiftUI

// One menu model for every ⋯ button and long press, ported from the web's `ui.svelte.ts`
// MenuItem and `menu-order.ts`, so the app's menus hold the same items in the same order
// as PC web (owner, 2026-12-14: anything on PC works the same on the phone). All of them
// open in `ActionSheet` (Spotify's bottom sheet), from a ⋯ button or by holding (`HoldMenu`).

enum EditGroup: Int { case details, sources, content, remove }

struct MenuItem: Identifiable {
    let id = UUID()
    var label: String
    var icon: String?
    /// A cover shown in the action sheet instead of an icon (playlists in "Add to playlist").
    var artwork: String?
    var hint: String?
    /// A second line under the label (only in the action sheet). The label then wraps as far as it needs.
    var detail: String?
    var disabled = false
    var danger = false
    var checked: Bool?
    var separatorBefore = false
    var editGroup: EditGroup?
    /// Taste profile items get a group of their own.
    var taste = false
    /// A page's own remove that the heart item already covers.
    var rowRemove = false
    var run: (() -> Void)?
    var submenu: (() -> [MenuItem])?

    init(_ label: String, icon: String? = nil, artwork: String? = nil, hint: String? = nil, detail: String? = nil, disabled: Bool = false, danger: Bool = false,
         checked: Bool? = nil, separatorBefore: Bool = false, editGroup: EditGroup? = nil, taste: Bool = false,
         rowRemove: Bool = false, run: (() -> Void)? = nil, submenu: (() -> [MenuItem])? = nil) {
        self.label = label
        self.icon = icon
        self.artwork = artwork
        self.hint = hint
        self.detail = detail
        self.disabled = disabled
        self.danger = danger
        self.checked = checked
        self.separatorBefore = separatorBefore
        self.editGroup = editGroup
        self.taste = taste
        self.rowRemove = rowRemove
        self.run = run
        self.submenu = submenu
    }
}

/// The slots every menu fills (web `MenuSlots`): one order everywhere.
struct MenuSlots {
    var play: [MenuItem] = []
    var addToPlaylist: MenuItem?
    var remove: [MenuItem] = []
    var save: [MenuItem] = []
    var queue: [MenuItem] = []
    var playOn: MenuItem?
    var download: MenuItem?
    var go: [MenuItem] = []
    var library: [MenuItem] = []
    var organize: [MenuItem] = []
    /// Remind me ▸ (batch 33).
    var remind: MenuItem?
    var share: MenuItem?
    var edit: [MenuItem] = []
    var end: [MenuItem] = []
}

/// Play · Add to playlist ▸ · Remove · Like · queue · Play on ▸ · Download ▸ — Go to … —
/// library and folders — taste — Share ▸ · Edit ▸ — Delete.
func orderMenu(_ s: MenuSlots) -> [MenuItem] {
    func plain(_ items: [MenuItem]) -> [MenuItem] { items.map { var i = $0; i.danger = false; return i } }
    let groups: [[MenuItem]] = [
        s.play + [s.addToPlaylist].compactMap { $0 } + plain(s.remove) + plain(s.save) + s.queue
            + [s.playOn, s.download].compactMap { $0 },
        s.go,
        plain(s.library) + s.organize.filter { !$0.taste },
        s.organize.filter(\.taste),
        [s.remind, s.share].compactMap { $0 } + editSlot(s.edit),
        s.end,
    ]
    var out: [MenuItem] = []
    for group in groups {
        for (i, item) in group.enumerated() {
            var copy = item
            copy.separatorBefore = i == 0 && !out.isEmpty
            out.append(copy)
        }
    }
    return out
}

/// Details, then sources and combining, then content, then removing, each set apart.
func orderEdit(_ items: [MenuItem]) -> [MenuItem] {
    func group(_ i: MenuItem) -> Int { (i.editGroup ?? (i.danger ? .remove : .content)).rawValue }
    let sorted = items.enumerated().sorted { a, b in
        group(a.element) != group(b.element) ? group(a.element) < group(b.element) : a.offset < b.offset
    }.map(\.element)
    return sorted.enumerated().map { k, item in
        var copy = item
        copy.separatorBefore = k > 0 && group(item) != group(sorted[k - 1])
        return copy
    }
}

private func editSlot(_ items: [MenuItem]) -> [MenuItem] {
    if items.count <= 1 { return items }
    let ordered = orderEdit(items)
    return [MenuItem("Edit", icon: "edit", submenu: { ordered })]
}

/// Draws menu items inside a native `Menu` (the player's share button): separators become
/// sections, submenus nested menus.
struct MenuItemsView: View {
    let items: [MenuItem]

    var body: some View {
        ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
            Section {
                ForEach(section) { item in row(item) }
            }
        }
    }

    private var sections: [[MenuItem]] {
        var out: [[MenuItem]] = []
        for item in items {
            if item.separatorBefore || out.isEmpty { out.append([item]) } else { out[out.count - 1].append(item) }
        }
        return out
    }

    @ViewBuilder private func row(_ item: MenuItem) -> some View {
        if let submenu = item.submenu {
            Menu {
                MenuItemsView(items: submenu())
            } label: {
                label(item)
            }
            .disabled(item.disabled)
        } else {
            Button(role: item.danger ? .destructive : nil) {
                Haptics.tap()
                // Lets the menu close before a sheet or alert opens.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { item.run?() }
            } label: {
                label(item)
            }
            .disabled(item.disabled || item.run == nil)
        }
    }

    @ViewBuilder private func label(_ item: MenuItem) -> some View {
        if item.checked == true {
            Label(item.label, systemImage: "checkmark")
        } else if let hint = item.hint {
            Label {
                Text(item.label)
                Text(hint)
            } icon: {
                Image(systemName: MenuIcon.symbol(item.icon))
            }
        } else if item.icon != nil {
            Label(item.label, systemImage: MenuIcon.symbol(item.icon))
        } else {
            Text(item.label)
        }
    }
}

/// The web's icon names as SF Symbols.
enum MenuIcon {
    static func symbol(_ name: String?) -> String {
        switch name {
        case "play": "play.fill"
        case "playlist": "plus.circle"
        case "plus": "plus"
        case "heart": "heart"
        case "heart-filled": "heart.fill"
        case "add-to-queue": "text.append"
        case "play-next": "text.line.first.and.arrowtriangle.forward"
        case "continue-from": "arrow.turn.down.right"
        case "devices": "hifispeaker.2"
        case "phone": "iphone"
        case "monitor": "desktopcomputer"
        case "download": "arrow.down.circle"
        case "downloaded": "arrow.down.circle.fill"
        case "server": "server.rack"
        case "pin": "pin"
        case "pin-filled": "pin.fill"
        case "trash": "trash"
        case "radio": "dot.radiowaves.left.and.right"
        case "artist": "person"
        case "disc": "opticaldisc"
        case "info": "info.circle"
        case "search": "magnifyingglass"
        case "source": "arrow.triangle.swap"
        case "edit": "pencil"
        case "list-edit": "list.bullet.indent"
        case "retry": "arrow.counterclockwise"
        case "merge": "arrow.triangle.merge"
        case "split": "arrow.triangle.branch"
        case "trim": "timeline.selection"
        case "scissors": "scissors"
        case "now-playing": "play.rectangle"
        case "share": "square.and.arrow.up"
        case "copy": "doc.on.doc"
        case "block": "nosign"
        case "add-circle": "plus.circle"
        case "folder": "folder"
        case "folder-move": "folder.badge.plus"
        case "check": "checkmark"
        case "mix": "square.stack.3d.up"
        case "shuffle": "shuffle"
        case "library-add": "plus.circle"
        case "library-added": "checkmark.circle.fill"
        case "follow": "person.badge.plus"
        case "unfollow": "person.badge.minus"
        case "link": "link"
        case "rename": "character.cursor.ibeam"
        case "description": "text.alignleft"
        case "photo": "photo"
        case "sleep": "moon.zzz"
        case "bell": "bell"
        case "clock": "clock"
        case "calendar": "calendar"
        case "open-app": "arrow.up.forward.app"
        case "lyrics": "quote.bubble"
        case "credits": "person.text.rectangle"
        case "queue": "list.bullet"
        case "clip": "scissors"
        case "album-add": "square.stack.badge.plus"
        case "close": "xmark"
        case "undo": "arrow.uturn.backward"
        case "together": "person.2.wave.2"
        case "leave-together": "person.2.slash"
        case "controls": "slider.horizontal.3"
        default: "circle"
        }
    }
}
