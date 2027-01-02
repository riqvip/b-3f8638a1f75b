import AppIntents
import Foundation
import GeoToolbox

// "Use Resonance to remind me to play …" (iOS 27, Apple Intelligence). Apple fixes the shape of all types
// here (`.reminders` schemas), also of those Resonance has no use for: lists, sections and places.
// Which app Siri asks is iOS's own choice. Only for Siri: Shortcuts has Remind Me About Music.

@AppIntent(schema: .reminders.createReminder)
struct SiriRemindAction {
    static let isAssistantOnly = true

    var title: String
    var list: SiriReminderList?
    var note: AttributedString?
    var isFlagged: Bool?
    var images: [IntentFile]
    var tags: Set<String>
    var urls: [URL]
    var dueDate: DateComponents?
    var recurrence: Calendar.RecurrenceRule?
    var locationTrigger: SiriReminderPlace?
    var section: SiriReminderSection?

    @MainActor
    func perform() async throws -> some ReturnsValue<SiriReminder> & ProvidesDialog {
        guard recurrence == nil else { throw ActionError("Reminders in Resonance come once. Say one time.") }
        guard locationTrigger == nil else { throw ActionError("Resonance can’t remind you at a place. Say a time.") }
        let model = AppModel.shared
        let target = try await model.reminderTarget(said: SpokenReminder(title))
        // Without a time it comes up the next time Resonance is opened, and Siri says so.
        let at = SpokenReminder.moment(dueDate)
        let said = try await model.remindByAction(target, at: at, note: note.map { String($0.characters.prefix(120)) } ?? "")
        guard let made = model.reminders.list.last(where: { $0.target == target }) else { throw ActionError("The reminder couldn’t be kept.") }
        return .result(value: SiriReminder(made), dialog: "\(said)")
    }
}

@AppEntity(schema: .reminders.reminder)
struct SiriReminder {
    static let isAssistantOnly = true
    static let defaultQuery = SiriReminderQuery()

    let id: String
    var title: String
    var note: AttributedString?
    var tags: Set<String>
    var urls: [URL]
    var dueDate: DateComponents?
    var recurrence: Calendar.RecurrenceRule?
    var isCompleted: Bool
    var isFlagged: Bool?
    var creationDate: Date?
    var completionDate: Date?
    var list: SiriReminderList
    var locationTrigger: SiriReminderPlace?

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }

    init(_ r: Reminder) {
        id = r.id
        title = r.target.title
        note = r.note.isEmpty ? nil : AttributedString(r.note)
        tags = []
        urls = []
        dueDate = r.at.map { Calendar.current.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute], from: $0) }
        recurrence = nil
        isCompleted = false
        isFlagged = nil
        creationDate = r.created
        completionDate = nil
        list = SiriReminderList()
        locationTrigger = nil
    }

    struct SiriReminderQuery: EntityStringQuery {
        @MainActor
        func entities(for identifiers: [String]) async throws -> [SiriReminder] {
            AppModel.shared.reminders.list.filter { identifiers.contains($0.id) }.map(SiriReminder.init)
        }

        @MainActor
        func entities(matching string: String) async throws -> [SiriReminder] {
            AppModel.shared.reminders.list.filter { $0.target.title.localizedCaseInsensitiveContains(string) }.map(SiriReminder.init)
        }
    }
}

/// All of Resonance's reminders are in one.
@AppEntity(schema: .reminders.list)
struct SiriReminderList {
    static let isAssistantOnly = true
    static let defaultQuery = SiriReminderListQuery()

    let id: String
    var name: String
    var type: SiriReminderListType

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init() {
        id = "resonance"
        name = "Resonance"
        type = .standard
    }

    struct SiriReminderListQuery: EntityStringQuery {
        func entities(for identifiers: [String]) async throws -> [SiriReminderList] { identifiers.contains("resonance") ? [await SiriReminderList()] : [] }
        func entities(matching string: String) async throws -> [SiriReminderList] {
            string.localizedCaseInsensitiveContains("resonance") ? [await SiriReminderList()] : []
        }

        func suggestedEntities() async throws -> [SiriReminderList] { [await SiriReminderList()] }
    }
}

@AppEnum(schema: .reminders.listType)
enum SiriReminderListType: String {
    case standard

    static let isAssistantOnly = true
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.standard: "List"]
}

/// Never one to find.
@AppEntity(schema: .reminders.section)
struct SiriReminderSection {
    static let isAssistantOnly = true
    static let defaultQuery = SiriReminderSectionQuery()

    let id: String
    var name: String
    var list: SiriReminderList

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    struct SiriReminderSectionQuery: EntityStringQuery {
        func entities(for identifiers: [String]) async throws -> [SiriReminderSection] { [] }
        func entities(matching string: String) async throws -> [SiriReminderSection] { [] }
    }
}

/// "When I get home": heard, then refused.
@AppEntity(schema: .reminders.locationTrigger)
struct SiriReminderPlace: TransientAppEntity {
    static let isAssistantOnly = true

    var place: PlaceDescriptor
    var event: SiriReminderPlaceEvent

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(place.commonName ?? "A place")") }

    init() {
        place = PlaceDescriptor(representations: [], commonName: nil)
        event = .arrive
    }
}

@AppEnum(schema: .reminders.locationTriggerEvent)
enum SiriReminderPlaceEvent: String {
    case arrive
    case depart

    static let isAssistantOnly = true
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.arrive: "Arrive", .depart: "Leave"]
}
