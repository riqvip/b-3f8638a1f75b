import SwiftUI

/// Settings → Notifications → Reminders: the quick times under "Remind me" (web `ReminderSettings.svelte`).
struct ReminderSettingsPage: View {
    @Environment(AppModel.self) private var model
    @State private var adding = false
    @State private var kind = 0
    @State private var amount = 45
    @State private var unit = 1
    @State private var time = Calendar.current.date(bySettingHour: 21, minute: 0, second: 0, of: Date()) ?? Date()

    private var next: ReminderTime? {
        if kind == 0 { return amount >= 1 && amount * unit <= 43_200 ? .after(minutes: amount * unit) : nil }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        return .at(days: kind - 1, hour: parts.hour ?? 0, minute: parts.minute ?? 0)
    }

    var body: some View {
        let times = model.reminders.times
        Form {
            Section {
                ForEach(times, id: \.self) { t in
                    LabeledContent(t.label, value: t.hint ?? "")
                }
                .onMove { from, to in
                    var list = times
                    list.move(fromOffsets: from, toOffset: to)
                    model.preferences.setReminderTimes(list)
                }
                .onDelete { at in
                    var list = times
                    list.remove(atOffsets: at)
                    model.preferences.setReminderTimes(list)
                }
                if times.count < ReminderTime.most, !adding {
                    Button("Add a time", systemImage: "plus") { withAnimation { adding = true } }
                }
            } header: {
                Text("Quick times")
            } footer: {
                Text("Shown under “Remind me” in a song’s menu, up to \(ReminderTime.most), on all your devices. “Pick a time” and “Next time I open Resonance” are always there. Reminders themselves stay on the device you set them on.")
            }
            if adding {
                Section("New quick time") {
                    Picker("When", selection: $kind) {
                        Text("In").tag(0)
                        Text("Today").tag(1)
                        Text("Tomorrow").tag(2)
                    }
                    .pickerStyle(.segmented)
                    if kind == 0 {
                        TextField("How many", value: $amount, format: .number).keyboardType(.numberPad)
                        Picker("Unit", selection: $unit) {
                            Text("minutes").tag(1)
                            Text("hours").tag(60)
                            Text("days").tag(1440)
                        }
                    } else {
                        DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                    }
                    Button("Add") {
                        guard let next else { return }
                        model.preferences.setReminderTimes(times + [next])
                        withAnimation { adding = false }
                    }
                    .disabled(next.map(times.contains) ?? true)
                }
            }
        }
        .toolbar { EditButton() }
        .navigationTitle("Reminders")
    }
}
