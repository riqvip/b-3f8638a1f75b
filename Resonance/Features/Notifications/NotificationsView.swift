import SwiftUI

/// The bell at the top right of Home (batch 33).
struct BellButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let music = model.reminders.unseen || (model.notices.isOn(.newReleases) && model.newReleases.unseen > 0)
        let news = [model.notices.level(noSpace: model.downloads.noSpaceCount), music ? .info : nil].compactMap(\.self).max()
        Button { model.open(.notifications) } label: {
            Image(systemName: "bell").font(.system(size: 20, weight: .regular)).foregroundStyle(Theme.text)
                .overlay(alignment: .topTrailing) {
                    if let news {
                        Circle().fill(news.color).frame(width: 9, height: 9)
                            .overlay { Circle().stroke(HomeStyle.background, lineWidth: 2) }
                            .offset(x: 1, y: -1)
                    }
                }
                .frame(width: 32, height: 32)
                .contentShape(Rectangle().inset(by: -6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(news == .urgent ? "Notifications, something needs you" : news != nil ? "Notifications, something new" : "Notifications")
        .accessibilityIdentifier("bellButton")
    }
}

/// What the bell holds: this iPhone's reminders and the new releases of followed artists.
struct NotificationsView: View {
    @Environment(AppModel.self) private var model
    /// Reminders, this iPhone's own and red ones that were new when the page opened: opening it takes the
    /// bell's dot away, theirs stay until it closes. The others keep theirs until they are read.
    @State private var fresh: Set<String> = []

    var body: some View {
        let due = model.reminders.due
        let waiting = model.reminders.waiting
        let releases = model.notices.isOn(.newReleases) ? model.newReleases.items : []
        let own = model.notices.own(noSpace: model.downloads.noSpaceCount)
        let system = model.notices.items.filter { $0.level != .info }
        let fun = model.notices.items.filter { $0.level == .info }
        let unread = model.notices.items.filter(\.unread).map(\.id)
        let unreadReleases = releases.filter(\.unread).map(\.id)
        let unseen = model.notices.items.filter(\.new).map(\.id) + own.filter(model.notices.isNew).map(\.id)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !own.isEmpty || !system.isEmpty {
                    title("System")
                    ForEach(NoticeLevel.system, id: \.self) { level in
                        ForEach(own.filter { $0.level == level }) { ownNotice($0) }
                        ForEach(system.filter { $0.level == level }) { notice($0) }
                    }
                }
                if !due.isEmpty || !waiting.isEmpty {
                    title("Reminders")
                    ForEach(due + waiting) { reminder($0) }
                }
                if !releases.isEmpty {
                    title("New releases")
                    ForEach(releases) { release($0) }
                }
                if !fun.isEmpty {
                    title("For fun")
                    ForEach(fun) { notice($0) }
                }
                if due.isEmpty, waiting.isEmpty, releases.isEmpty, own.isEmpty, model.notices.items.isEmpty {
                    ContentUnavailableView("Nothing new", systemImage: "bell",
                                           description: Text(model.newReleases.failed ? "New releases couldn’t be loaded. Reminders you set show here too."
                                               : "New music by artists you follow and the reminders you set show here."))
                        .padding(.top, 80)
                }
            }
            .padding(.bottom, 32)
        }
        .background(Theme.bg)
        .navigationTitle("Notifications")
        .toolbar {
            if !unread.isEmpty || !unreadReleases.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Mark all as read") {
                        guard let api = model.api else { return }
                        Task { await model.notices.read(unread, api) }
                        Task { await model.newReleases.read(unreadReleases, api) }
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .accessibilityIdentifier("markAllRead")
                }
            }
        }
        .refreshable {
            if let api = model.api {
                await model.newReleases.load(api)
                await model.notices.load(api)
            }
        }
        .onChange(of: unseen, initial: true) { _, ids in
            guard !ids.isEmpty else { return }
            fresh.formUnion(ids)
            if let api = model.api { Task { await model.notices.see(api, noSpace: model.downloads.noSpaceCount) } }
        }
        .onChange(of: due.filter { !$0.seen }.map(\.id), initial: true) { _, ids in
            fresh.formUnion(ids)
            if !ids.isEmpty { model.reminders.see() }
        }
        .onChange(of: releases.filter(\.new).map(\.id), initial: true) { _, ids in
            fresh.formUnion(ids)
            if let api = model.api { Task { await model.newReleases.see(api) } }
        }
        .accessibilityIdentifier("notificationsPage")
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.sectionTitle).foregroundStyle(Theme.text)
            .padding(.horizontal, Theme.pagePadding).padding(.top, 20).padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }

    /// The dot sits on the cover's corner, so the buttons on the right stay in one line (owner).
    private func cover(_ path: String?, new: Bool, round: Bool = false) -> some View {
        ArtworkView(path: path, size: 52, shape: round ? .circle : .rounded)
            .overlay(alignment: .topLeading) { dot(new, .info) }
    }

    @ViewBuilder private func dot(_ new: Bool, _ level: NoticeLevel) -> some View {
        if new {
            Circle().fill(level.color).frame(width: 9, height: 9)
                .overlay { Circle().stroke(Theme.bg, lineWidth: 2) }
                .offset(x: -3, y: -3)
                .accessibilityLabel("New")
        }
    }

    private func tile(new: Bool, _ level: NoticeLevel, _ symbol: String) -> some View {
        RoundedRectangle(cornerRadius: 4).fill(Theme.surface).frame(width: 52, height: 52)
            .overlay { RoundedRectangle(cornerRadius: 4).fill(level.color.opacity(0.2)) }
            .overlay { Image(systemName: symbol).font(.system(size: 20, weight: .regular)).foregroundStyle(level.color) }
            .overlay(alignment: .topLeading) { dot(new, level) }
    }

    private func ownNotice(_ n: OwnNotice) -> some View {
        Button { model.open(n.line.route) } label: {
            HStack(spacing: 12) {
                tile(new: fresh.contains(n.id), n.level, n.line.symbol)
                texts(n.line.title, n.line.text)
                chevron
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Theme.pagePadding).padding(.vertical, 7)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text2)
            .frame(width: 32)
    }

    @ViewBuilder private func notice(_ n: Notice) -> some View {
        if let line = NoticeLine(n) {
            let new = n.level == .urgent ? fresh.contains(n.id) : n.unread
            HStack(spacing: 8) {
                Button {
                    if let api = model.api { Task { await model.notices.read([n.id], api) } }
                    model.open(line.route)
                } label: {
                    HStack(spacing: 12) {
                        if let artist = n.artist { cover(artist.artworkUrl, new: new, round: true) } else { tile(new: new, n.level, line.symbol) }
                        texts(line.title, line.text)
                        if n.level != .info, n.what.kind != "service" { chevron }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if n.what.kind == "service" {
                    Button { UIPasteboard.general.string = NoticeLine.report(n.what); model.say("Details copied") } label: {
                        Image(systemName: "doc.on.doc").font(.system(size: 15)).foregroundStyle(Theme.text2)
                            .frame(width: 32, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Copy the details about \(n.what.name ?? "it")")
                }
            }
            .padding(.horizontal, Theme.pagePadding).padding(.vertical, 7)
            .swipeToClear(n.canClear ? { clear { await model.notices.clear(n.id, $0) } } : nil)
        }
    }

    private func clear(_ run: @escaping (API) async -> Bool) {
        guard let api = model.api else { return }
        Task { if await !run(api) { model.say("Couldn’t clear it. Try again.") } }
    }

    private func texts(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
            Text(detail).font(.system(size: 13)).foregroundStyle(Theme.text2).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func reminder(_ r: Reminder) -> some View {
        HStack(spacing: 8) {
            Button { model.open(r) } label: {
                HStack(spacing: 12) {
                    cover(r.target.artwork, new: fresh.contains(r.id), round: r.target.kind == .artist)
                    texts(r.target.title, r.note.isEmpty ? ReminderText.when(r) : "\(ReminderText.when(r)) · \(r.note)")
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if r.due { ReminderPlayButton(r: r) }
            SheetMenuButton(header: ActionSheetHeader(artwork: r.target.artwork, title: r.target.title, subtitle: r.target.subtitle),
                            items: { model.reminderMenu(r) }, label: "More options for \(r.target.title)", width: 32)
        }
        .padding(.horizontal, Theme.pagePadding).padding(.vertical, 7)
    }

    private func release(_ r: NewRelease) -> some View {
        let saved = model.likedAlbums.contains(r.album.id)
        return HStack(spacing: 8) {
            Button {
                if let api = model.api { Task { await model.newReleases.read([r.album.id], api) } }
                model.open(.album(r.album.id))
            } label: {
                HStack(spacing: 12) {
                    cover(r.album.artworkUrl, new: r.unread)
                    texts(r.album.title, "\(r.album.artistLine) · \(r.album.kindLabel) · \(r.dateText())")
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .holdMenu(.album(r.album), title: r.album.title)
            SaveToggle(saved: saved, label: saved ? "Remove from Your Library" : "Save to Your Library", size: 20) {
                model.toggleLike(album: r.album.id, title: r.album.title)
            }
            .frame(width: 32, height: 44)
        }
        .padding(.horizontal, Theme.pagePadding).padding(.vertical, 7)
        .swipeToClear { clear { await model.newReleases.clear(r.album.id, $0) } }
    }
}

private struct ReminderPlayButton: View {
    let r: Reminder
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { Haptics.tap(); model.play(r) } label: {
            Image(systemName: "play.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.bg)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Theme.accent))
                .contentShape(Circle().inset(by: -6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play \(r.target.title)")
    }
}

/// What came up, inside the app: one card for all of it, three at most. It stays until each is
/// played, opened or closed; closing the whole card leaves them under the bell.
struct ReminderCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let list = model.reminders.card
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                if list.count > 1 {
                    HStack {
                        Text("\(list.count) reminders").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                        Spacer()
                        close("Close all; they stay under the bell") { model.reminders.hideCard() }
                    }
                    .padding(.leading, 6).padding(.top, 2)
                }
                ForEach(list.prefix(3)) { r in
                    HStack(spacing: 6) {
                        Button { model.open(r) } label: {
                            HStack(spacing: 12) {
                                ArtworkView(path: r.target.artwork, size: 48, shape: r.target.kind == .artist ? .circle : .rounded)
                                VStack(alignment: .leading, spacing: 1) {
                                    if list.count == 1 { Text("Reminder").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.accent) }
                                    Text(r.target.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                                    Text(r.note.isEmpty ? ReminderText.when(r) : "\(ReminderText.when(r)) · \(r.note)")
                                        .font(.system(size: 13)).foregroundStyle(Theme.text2).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        ReminderPlayButton(r: r)
                        close("Close the reminder for \(r.target.title)") { model.reminders.remove(r) }
                    }
                    .padding(6)
                }
                if list.count > 3 {
                    Button("See all \(list.count)") {
                        model.reminders.hideCard()
                        model.openFromSheet(.notifications)
                    }
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text2)
                    .padding(.horizontal, 6).padding(.vertical, 8)
                }
            }
            .padding(6)
            .glassEffect(.regular, in: .rect(cornerRadius: 20))
            .padding(.horizontal, 12)
            // Below the header: the bell and the back button stay in reach.
            .padding(.top, HomeStyle.topBarHeight + 4)
            .transition(.move(edge: .top).combined(with: .opacity))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("reminderCard")
        }
    }

    private func close(_ label: String, _ run: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); run() } label: {
            Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text2)
                .frame(width: 32, height: 36).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
