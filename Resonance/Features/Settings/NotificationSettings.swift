import SwiftUI
import UserNotifications

/// Settings → Notifications: what the bell tells, one switch per kind, on every device (web
/// `NotificationSettings.svelte`).
struct NotificationSettingsPage: View {
    @Environment(AppModel.self) private var model

    private struct Kind: Identifiable {
        var topic: NoticeTopic
        var level: NoticeLevel
        var label: String
        var detail: String
        var id: NoticeTopic { topic }
    }

    private static let music = [
        Kind(topic: .newReleases, level: .info, label: "New releases", detail: "By artists you follow."),
        Kind(topic: .month, level: .info, label: "Month in music", detail: "Your last month, on the 1st."),
        Kind(topic: .milestones, level: .info, label: "Milestones", detail: "Like 500 plays of an artist.")
    ]
    private static let system = [
        Kind(topic: .serverStorage, level: .urgent, label: "Server storage and backups", detail: "At 10 GB left, again at 3 GB, and when a backup fails."),
        Kind(topic: .youtube, level: .urgent, label: "YouTube sign-in", detail: "When new songs can’t download until the server signs in."),
        Kind(topic: .signIns, level: .urgent, label: "New sign-ins", detail: "When a new device signs in to your account."),
        Kind(topic: .appUpdates, level: .notice, label: "App updates and renewal", detail: "Windows, iPhone, and a notification the day before the iPhone app runs out. A security fix is red."),
        Kind(topic: .iphoneStorage, level: .notice, label: "iPhone storage", detail: "When your downloads don’t fit anymore."),
        Kind(topic: .library, level: .notice, label: "Your library", detail: "Songs that stopped playing and new artists to check, at most once a week."),
        Kind(topic: .services, level: .notice, label: "Outside services", detail: "When one like Deezer has only failed for 2 days.")
    ]

    var body: some View {
        Form {
            Section {
                NavigationLink("Reminders") { ReminderSettingsPage() }
            } footer: { Text("The quick times under “Remind me” in a song’s menu.") }
            Section { rows(Self.music) } header: { Text("Music") } footer: { Text("What the bell shows, on all your devices.") }
            Section { rows(Self.system) } header: { Text("System") } footer: {
                Text("A red dot needs you now, a blue one can wait until you have time.")
            }
        }
        .navigationTitle("Notifications")
        .accessibilityIdentifier("notificationSettings")
    }

    private func rows(_ kinds: [Kind]) -> some View {
        ForEach(kinds) { kind in
            Toggle(isOn: Binding { model.notices.isOn(kind.topic) } set: { on in
                model.preferences.setNotification(kind.topic, on)
                Task {
                    // The one that comes up with the app closed needs iOS's permission.
                    if on, kind.topic == .appUpdates { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
                    if let api = model.api { await model.notices.load(api) }
                }
            }) {
                HStack(spacing: 12) {
                    Circle().fill(kind.level.color).frame(width: 8, height: 8).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.label)
                        Text(kind.detail).font(.footnote).foregroundStyle(Theme.text2)
                    }
                }
            }
        }
    }
}
