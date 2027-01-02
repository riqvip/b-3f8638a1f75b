import XCTest
@testable import Resonance

final class ReminderTests: XCTestCase {
    private var calendar: Calendar { Calendar.current }
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    private let target = ReminderTarget(kind: .album, id: "a", title: "Waves", subtitle: "Division Street")

    func testQuickTimesCountFromNowOrNameATime() {
        let now = at(30, 18)
        XCTAssertEqual(ReminderTime.after(minutes: 45).moment(now), at(30, 18, 45))
        XCTAssertEqual(ReminderTime.at(days: 0, hour: 20, minute: 0).moment(now), at(30, 20))
        XCTAssertEqual(ReminderTime.at(days: 1, hour: 9, minute: 0).moment(now), at(31, 9))
        XCTAssertNil(ReminderTime.at(days: 0, hour: 17, minute: 59).moment(now), "past ones aren't offered")
        XCTAssertEqual(ReminderTime.at(days: 0, hour: 20, minute: 0).label, "Tonight")
        XCTAssertEqual([90, 2880, 1, 60].map(ReminderTime.length), ["1 hr 30 min", "2 days", "1 minute", "1 hour"])
    }

    func testQuickTimesReadAndWriteWhatTheServerKeeps() throws {
        for time in ReminderTime.standard { XCTAssertEqual(ReminderTime(time.json), time) }
        let json = #"{"reminder_times":[{"kind":"in","minutes":45},{"kind":"at","days":0,"time":"21:30"},{"kind":"weekly"},{"kind":"at","days":0,"time":"25:00"}]}"#
        let values = PreferencesMapper.decodeValues(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))
        XCTAssertEqual(values.reminderTimes, [.after(minutes: 45), .at(days: 0, hour: 21, minute: 30)], "one from a newer server is left out")
    }

    func testRemindersComeUpOnTimeAndTheNextOpenOnlyByOpening() {
        let now = at(30, 18)
        let list = [Reminder(id: "past", target: target, at: now), Reminder(id: "later", target: target, at: now.addingTimeInterval(1)),
                    Reminder(id: "open", target: target, at: nil)]
        let running = ReminderRules.bringUp(list, now: now, opened: false)
        XCTAssertEqual(running.filter(\.due).map(\.id), ["past"])
        XCTAssertEqual(ReminderRules.bringUp(running, now: now, opened: true).filter(\.due).map(\.id), ["past", "open"])
        XCTAssertEqual(ReminderRules.waiting(list.reversed()).map(\.id), ["past", "later", "open"], "the next open comes last")
    }

    func testOnlyLateOnesSayWhatTheyWereFor() {
        let now = at(30, 18)
        let late = Reminder(target: target, at: at(30, 15), due: true)
        XCTAssertEqual(ReminderText.when(late, now: now), "Was for \(ReminderText.clock(at(30, 15)))")
        XCTAssertEqual(ReminderText.when(late, now: at(30, 15).addingTimeInterval(5)), "Division Street")
        XCTAssertTrue(ReminderText.when(Reminder(target: target, at: at(31, 9)), now: now).hasPrefix("Tomorrow, "))
        XCTAssertEqual(ReminderText.when(Reminder(target: target, at: nil), now: now), "Next time you open Resonance")
    }

    func testARemindersMusicIsTakenOutOfWhatWasSaid() {
        func heard(_ title: String) -> [String] { let r = SpokenReminder(title); return [r.music, r.sure ? "sure" : "maybe"] }
        XCTAssertEqual(heard("Play Lights out by Lunar Isles on Resonance"), ["Lights out by Lunar Isles", "sure"])
        XCTAssertEqual(heard("play Lights Out by Lunar Isles"), ["Lights Out by Lunar Isles", "sure"])
        XCTAssertEqual(heard("Listen to my gym playlist in the Resonance app"), ["my gym playlist", "sure"])
        XCTAssertEqual(heard("about Waves on Resonance."), ["Waves", "sure"])
        XCTAssertEqual(heard("Buy milk"), ["Buy milk", "maybe"])
        XCTAssertEqual(heard("Play"), ["Play", "maybe"], "a name of one word stays")
        XCTAssertEqual(heard("Resonance"), ["Resonance", "maybe"])
        XCTAssertTrue(SpokenReminder("play this song on Resonance").playing)
        XCTAssertFalse(SpokenReminder("play This Song Is You").playing)
    }

    func testAMomentHeardBySiri() {
        let now = at(30, 18)
        func moment(_ due: DateComponents?) -> Date? { SpokenReminder.moment(due, now: now, calendar: calendar) }
        XCTAssertNil(moment(nil))
        XCTAssertEqual(moment(DateComponents(year: 2026, month: 12, day: 31, hour: 20, minute: 15)), at(31, 20, 15))
        XCTAssertEqual(moment(DateComponents(year: 2026, month: 12, day: 31)), at(31, 9), "a day without a time")
        XCTAssertEqual(moment(DateComponents(hour: 20)), at(30, 20))
        XCTAssertEqual(moment(DateComponents(hour: 8)), at(31, 8), "8 has passed today")
    }

    @MainActor func testOpeningCountsOncePerStart() {
        let reminders = Reminders(file: nil)
        reminders.add(target, at: nil)
        XCTAssertTrue(reminders.card.isEmpty)
        reminders.cameForward()
        XCTAssertEqual(reminders.card.count, 1, "the first time on screen since the start")
        reminders.remove(reminders.card[0])
        reminders.add(target, at: nil)
        reminders.cameForward()
        XCTAssertTrue(reminders.card.isEmpty, "back from the Home Screen isn't opening it")
        XCTAssertEqual(reminders.waiting.count, 1)
    }

    @MainActor func testClosingTheCardLeavesThemUnderTheBell() {
        let reminders = Reminders(file: nil)
        for _ in 0..<4 { reminders.add(target, at: Date().addingTimeInterval(-1)) }
        reminders.cameForward()
        XCTAssertEqual(reminders.card.count, 4)
        reminders.hideCard()
        XCTAssertTrue(reminders.card.isEmpty)
        XCTAssertEqual(reminders.due.count, 4)
        XCTAssertTrue(reminders.unseen)
        reminders.see()
        XCTAssertFalse(reminders.unseen)
        reminders.later(reminders.due[0])
        XCTAssertEqual([reminders.due.count, reminders.waiting.count], [3, 1])
    }

    @MainActor func testOpeningTheBellTakesTheCardAway() {
        let reminders = Reminders(file: nil)
        reminders.add(target, at: Date().addingTimeInterval(-1))
        reminders.cameForward()
        reminders.see()
        XCTAssertTrue(reminders.card.isEmpty)
        XCTAssertEqual(reminders.due.count, 1)
    }

    func testNewReleasesSayHowLongAgo() {
        let album = AlbumSummary(id: "a", title: "Night Drives", artists: [])
        let text = { (day: String) in NewRelease(album: album, date: day, new: true).dateText(self.at(30, 1)) }
        XCTAssertEqual(["2026-12-30", "2026-12-29", "2026-12-28", "2027-01-02"].map(text), ["Today", "Yesterday", "2 days ago", "Out soon"])
        XCTAssertFalse(text("2026-12-19").contains("ago"))
    }

    func testAnUnsavedYouTubePlaylistReadsLikeAnyOther() {
        let song = Track(id: "t", title: "Cat", artists: [])
        let list = YtPlaylist(playlistId: "PL1", title: "Synthwave", author: "someone", items: [.init(position: 1, track: song), .init(position: 2, track: song)])
        let playlist = list.asPlaylist
        XCTAssertEqual(playlist.origin?.playlistId, "PL1")
        XCTAssertEqual(playlist.readOnly, true)
        XCTAssertEqual(Set(playlist.items.map(\.id)).count, 2, "a song that is in it twice has two rows")
    }
}
