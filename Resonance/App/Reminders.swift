import Foundation
import OSLog
import UIKit
import UserNotifications

nonisolated private let reminderLog = Logger(subsystem: "com.riqvip.resonance", category: "reminders")

/// The reminders of this iPhone (batch 33). They never go to the server (owner, 2026-12-30: each
/// device has its own). iOS shows those with a time by itself, also with the app closed and offline.
@Observable
final class Reminders: NSObject {
    private(set) var list: [Reminder] = []
    /// The quick times in the menu, the same on every device.
    private(set) var times = ReminderTime.standard

    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private let file: URL?
    /// The file couldn't be read yet (started before the first unlock): nothing may be written over it.
    @ObservationIgnored private var locked = false
    /// Whether this start of the app has been on screen. iOS also starts it in the background.
    @ObservationIgnored private var opened = false
    @ObservationIgnored private var timer: Task<Void, Never>?

    /// iOS keeps 64 at most for an app; the rest follow as these go off and the app is opened.
    private nonisolated static let mostScheduled = 60
    private nonisolated static let category = "reminder"

    /// Without a file nothing is kept and iOS hears nothing (the demo and tests).
    init(file: URL? = URL.applicationSupportDirectory.appending(path: "reminders.json")) {
        self.file = file
        super.init()
        if let saved = UserDefaults.standard.data(forKey: "reminderTimes"), file != nil,
           let json = try? JSONDecoder().decode([JSONValue].self, from: saved) { times = json.compactMap(ReminderTime.init) }
        read()
    }

    var due: [Reminder] { ReminderRules.due(list) }
    var waiting: [Reminder] { ReminderRules.waiting(list) }
    /// What the card shows.
    var card: [Reminder] { due.filter { !$0.hidden } }
    var unseen: Bool { list.contains { $0.due && !$0.seen } }

    // MARK: Coming up

    /// The app is on screen. The first time since it started is "opening Resonance".
    func cameForward() {
        if locked { read() }
        let first = !opened
        opened = true
        check(opened: first)
        schedule()
    }

    private func check(opened: Bool = false) {
        let next = ReminderRules.bringUp(list, now: Date(), opened: opened)
        if next != list { save(next) } else { wait() }
    }

    /// While the app runs the card comes up on time.
    private func wait() {
        timer?.cancel()
        guard let next = waiting.first?.at else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self?.check()
        }
    }

    // MARK: Changing

    func add(_ target: ReminderTarget, at: Date?, note: String = "") {
        let r = Reminder(target: target, note: note, at: at)
        save(list + [r])
        let when = ReminderText.when(r)
        model?.offer = AppModel.Offer(title: at == nil ? "Reminder set for the next time you open Resonance" : "Reminder set: \(when)", label: "Undo") { [weak self] in
            self?.remove(r)
        }
        if at != nil { Task { await allowed() } }
    }

    /// From a shortcut or Siri, with the app maybe asleep: waits until iOS has the notification.
    func addByAction(_ target: ReminderTarget, at: Date?, note: String) async throws {
        if locked { read() }
        if locked { throw ActionError("Unlock the iPhone once first.") }
        save(list + [Reminder(target: target, note: note, at: at)])
        await scheduling?.value
        guard at != nil, file != nil else { return }
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .denied: throw ActionError("The reminder is set, but notifications are off for Resonance, so it only shows inside the app. Turn them on in Settings → Notifications.")
        case .notDetermined:
            if (try? await center.requestAuthorization(options: [.alert, .sound])) == true { schedule() }
            await scheduling?.value
        default: break
        }
    }

    func change(_ r: Reminder, at: Date?, note: String? = nil) {
        clearDelivered([r.id])
        save(list.map { old in
            old.id == r.id ? Reminder(id: r.id, target: r.target, note: note ?? r.note, at: at) : old
        })
        if at != nil { Task { await allowed() } }
    }

    func later(_ r: Reminder) { change(r, at: Date().addingTimeInterval(3600)) }

    func remove(_ r: Reminder) {
        clearDelivered([r.id])
        save(list.filter { $0.id != r.id })
    }

    /// Closes the card with all it shows; the bell still has them.
    func hideCard() { save(list.map { var r = $0; if r.due { r.hidden = true }; return r }) }

    /// They are on screen under the bell: the card, which would cover them, goes.
    func see() {
        guard unseen else { return }
        clearDelivered(list.filter(\.due).map(\.id))
        save(list.map { var r = $0; if r.due { (r.seen, r.hidden) = (true, true) }; return r })
    }

    func apply(times: [ReminderTime]) {
        self.times = times
        guard file != nil else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(times.map(\.json)), forKey: "reminderTimes")
    }

    func loadDemo(_ demo: [Reminder]) { list = demo }

    func wipe() {
        clearDelivered(list.map(\.id))
        save([])
    }

    // MARK: Keeping

    private func read() {
        guard let file else { return }
        locked = false
        switch SavedFile<[Reminder]>.list(file, of: Reminder.self) {
        case .value(let saved):
            // Set in the background while the file couldn't be read.
            let known = Set(list.map(\.id))
            list = saved.filter { !known.contains($0.id) } + list
        case .locked: locked = true
        case .missing, .damaged: break
        }
    }

    private func save(_ next: [Reminder]) {
        list = next
        wait()
        guard let file else { return }
        if locked { read() }
        if !locked {
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(list).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } catch {
                reminderLog.error("reminders not saved: \(error.localizedDescription, privacy: .public)")
                model?.say("Couldn’t save the reminder: \(error.localizedDescription)")
            }
        }
        schedule()
    }

    // MARK: iOS's notifications

    /// Called while the app starts, before iOS hands over what was tapped.
    func listen() {
        guard file != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.category, actions: [
                UNNotificationAction(identifier: "play", title: "Play", options: .foreground, icon: .init(systemImageName: "play.fill")),
                UNNotificationAction(identifier: "later", title: "Remind me in 1 hour", options: [], icon: .init(systemImageName: "clock")),
            ], intentIdentifiers: []),
        ])
    }

    /// Asks once. Without permission the card in the app still comes up.
    private func allowed() async {
        guard file != nil else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            schedule()
        } else if settings.authorizationStatus == .denied {
            model?.offer = AppModel.Offer(title: "Notifications are off for Resonance", label: "Settings") {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
            }
        }
    }

    @ObservationIgnored private var scheduling: Task<Void, Never>?

    /// Makes what iOS has the same as the list.
    private func schedule() {
        guard file != nil, !locked else { return }
        let wanted = Array(waiting.filter { $0.at != nil }.prefix(Self.mostScheduled))
        let before = scheduling
        scheduling = Task {
            await before?.value
            let center = UNUserNotificationCenter.current()
            let known = Dictionary(await center.pendingNotificationRequests().filter { $0.content.categoryIdentifier == Self.category }
                .map { ($0.identifier, $0.content.userInfo["at"] as? Double) }, uniquingKeysWith: { a, _ in a })
            center.removePendingNotificationRequests(withIdentifiers: Array(Set(known.keys).subtracting(wanted.map(\.id))))
            for r in wanted {
                guard let at = r.at, known[r.id] != at.timeIntervalSince1970 else { continue }
                let content = UNMutableNotificationContent()
                content.title = r.target.title
                content.body = r.note.isEmpty ? r.target.subtitle : "\(r.target.subtitle) · \(r.note)"
                content.sound = .default
                content.categoryIdentifier = Self.category
                content.userInfo = ["at": at.timeIntervalSince1970]
                if let cover = await cover(r) { content.attachments = [cover] }
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: max(at, Date().addingTimeInterval(1)))
                do {
                    try await center.add(UNNotificationRequest(identifier: r.id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
                } catch {
                    reminderLog.error("notification not scheduled: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    /// iOS moves the file into its own store.
    private func cover(_ r: Reminder) async -> UNNotificationAttachment? {
        guard let path = r.target.artwork, let image = await ImageLoader.shared.load(path, pixels: 512),
              let data = image.jpegData(compressionQuality: 0.85) else { return nil }
        let file = URL.temporaryDirectory.appending(path: "reminder-\(r.id).jpg")
        do {
            try data.write(to: file)
            return try UNNotificationAttachment(identifier: "cover", url: file)
        } catch {
            reminderLog.info("no cover for a reminder: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func clearDelivered(_ ids: [String]) {
        guard file != nil else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
    }

    private func answered(_ id: String, _ action: String) {
        if id == Notices.renewalID {
            model?.open(.settingsPage("apps"))
            return
        }
        if locked { read() }
        guard let r = list.first(where: { $0.id == id }) else { return }
        switch action {
        case "later": later(r)
        case "play": model?.play(r)
        default: model?.open(r)
        }
    }
}

extension Reminders: UNUserNotificationCenterDelegate {
    // Not the async versions: those call iOS back off the main thread, and iOS closes the app for it.

    /// With Resonance on screen the card is enough.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        nonisolated(unsafe) let done = done
        DispatchQueue.main.async { done([.sound]) }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler done: @escaping () -> Void) {
        let (id, action) = (response.notification.request.identifier, response.actionIdentifier)
        nonisolated(unsafe) let done = done
        DispatchQueue.main.async {
            self.answered(id, action)
            done()
        }
    }
}

extension AppModel {
    func open(_ r: Reminder) {
        if r.due || r.at.map({ $0 <= Date() }) == true { reminders.remove(r) }
        let t = r.target
        switch t.kind {
        case .track:
            guard let song = t.track else { return }
            guard let album = song.album?.id else {
                if let artist = song.artists.first(where: { $0.id != nil })?.id { openFromSheet(.artist(artist)) }
                return
            }
            openFromSheet(.song(album: album, release: song.album?.releaseId, track: song.id))
        case .album: openFromSheet(.album(t.id))
        case .artist: openFromSheet(.artist(t.id))
        case .playlist: openFromSheet(.playlist(t.id))
        case .youtube: openFromSheet(.ytPlaylist(t.id))
        case .mix: openFromSheet(.mix(t.id))
        case .liked: openFromSheet(.liked)
        }
    }

    func play(_ r: Reminder) {
        if r.due || r.at.map({ $0 <= Date() }) == true { reminders.remove(r) }
        let t = r.target
        attempt("play “\(t.title)”") { [weak self] in
            guard let self, let api else { return }
            if let song = t.track {
                // From its album, so that the music goes on after it.
                if let id = song.album?.id, let album = try? await api.album(id, release: song.album?.releaseId),
                   let at = album.songs.firstIndex(where: { $0.id == song.id }) {
                    player.play(album.songs, at: at, context: PlayContext(type: "album", id: id, releaseId: album.release), title: album.title)
                } else {
                    player.play([song], at: 0, context: PlayContext(type: "search", id: song.title), title: nil)
                }
                return
            }
            if t.kind == .youtube {
                let list = try await api.ytPlaylist(t.id)
                player.play(list.items.map(\.track), at: nil, context: PlayContext(type: "yt_playlist", id: t.id), title: t.title)
                return
            }
            guard let kind = MusicChoice.Kind(rawValue: t.kind.rawValue) else { return }
            let choice = MusicChoice(kind: kind, itemId: t.id, name: t.title)
            player.play(try await actionSongs(choice), at: nil, context: choice.context, title: t.title)
        }
    }
}
