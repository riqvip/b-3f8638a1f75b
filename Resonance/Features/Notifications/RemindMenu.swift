import SwiftUI

// "Remind me ▸" in the menus (web `remind-menu.svelte.ts`): the owner's quick times, a time of your
// own, or the next open.
extension AppModel {
    func remindItem(_ target: ReminderTarget) -> MenuItem {
        MenuItem("Remind me", icon: "bell", submenu: { [weak self] in
            self?.whenItems(pick: { self?.reminders.add(target, at: $0) }, ask: { self?.sheet = .remind(target, change: nil) }) ?? []
        })
    }

    /// The ⋯ menu of a reminder under the bell.
    func reminderMenu(_ r: Reminder) -> [MenuItem] {
        [
            MenuItem(r.due ? "Remind me again" : "Change the time", icon: "clock", submenu: { [weak self] in
                self?.whenItems(pick: { self?.reminders.change(r, at: $0) }, ask: { self?.sheet = .remind(r.target, change: r) }) ?? []
            }),
            MenuItem(r.due ? "Done" : "Delete reminder", icon: r.due ? "check" : "trash") { [weak self] in self?.reminders.remove(r) },
        ]
    }

    private func whenItems(pick: @escaping (Date?) -> Void, ask: @escaping () -> Void) -> [MenuItem] {
        reminders.times.filter { $0.moment() != nil }.map { time in
            // Counted from the tap, not from when the menu opened.
            MenuItem(time.label, icon: "clock", hint: time.hint) { pick(time.moment() ?? Date()) }
        } + [
            MenuItem("Pick a time…", icon: "calendar", separatorBefore: true, run: ask),
            MenuItem("Next time I open Resonance", icon: "open-app") { pick(nil) },
        ]
    }
}

/// "Pick a time…": in so many minutes, hours or days, or on a date.
struct RemindSheet: View {
    let target: ReminderTarget
    let change: Reminder?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var onDate = false
    @State private var amount = 45
    @State private var unit = 1
    @State private var date = Date()
    @State private var note = ""
    @FocusState private var typing: Bool

    private var at: Date { onDate ? date : Date().addingTimeInterval(Double(amount * unit) * 60) }
    private var problem: String? {
        if onDate { return date <= Date() ? "That time has already passed." : nil }
        if amount < 1 { return "Enter how long from now." }
        return amount > 366 * 1440 / unit ? "That’s more than a year away." : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ArtworkView(path: target.artwork, size: 48, shape: target.kind == .artist ? .circle : .rounded)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Remind me").font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.text)
                    Text(target.title).font(.system(size: 13)).foregroundStyle(Theme.text2).lineLimit(1)
                }
            }
            Picker("When", selection: $onDate) {
                Text("In…").tag(false)
                Text("On a date").tag(true)
            }
            .pickerStyle(.segmented)
            if onDate {
                DatePicker("When", selection: $date, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    .datePickerStyle(.compact)
                    .frame(minHeight: 44)
            } else {
                HStack(spacing: 10) {
                    TextField("How many", value: $amount, format: .number)
                        .keyboardType(.numberPad)
                        .focused($typing)
                        .padding(.horizontal, 14).frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.text.opacity(0.1)))
                        .accessibilityIdentifier("remindAmount")
                    Picker("Unit", selection: $unit) {
                        Text("minutes").tag(1)
                        Text("hours").tag(60)
                        Text("days").tag(1440)
                    }
                    .tint(Theme.text)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.text.opacity(0.1)))
                }
            }
            TextField("Note (optional)", text: $note)
                .submitLabel(.done)
                .padding(.horizontal, 14).frame(height: 44)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.text.opacity(0.1)))
            if let problem { Text(problem).font(.system(size: 13)).foregroundStyle(Theme.danger) }
            Button {
                Haptics.tap()
                let said = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
                if let change { model.reminders.change(change, at: at, note: said) } else { model.reminders.add(target, at: at, note: said) }
                dismiss()
            } label: {
                Text(change == nil ? "Set reminder" : "Save").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.bg)
                    .frame(maxWidth: .infinity).frame(height: 48)
                    .background(Capsule().fill(Theme.text))
            }
            .buttonStyle(.plain)
            .disabled(problem != nil)
            .opacity(problem == nil ? 1 : 0.4)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, PlayerStyle.sheetTitleTop)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { typing = false } } }
        .onAppear {
            note = change?.note ?? ""
            // The next full hour, or when it is set for now.
            let hour = Calendar.current.dateInterval(of: .hour, for: Date())?.end ?? Date()
            date = change?.at.flatMap { $0 > Date() ? $0 : nil } ?? hour
            onDate = change?.at != nil
        }
        .accessibilityIdentifier("remindSheet")
    }
}
