import XCTest
@testable import Resonance

final class SettingsTests: XCTestCase {
    func testPlayLengthsReadLikeTheWeb() {
        XCTAssertEqual(PlayLengthText.label(1000), "1 second")
        XCTAssertEqual(PlayLengthText.label(30_000), "30 seconds")
        XCTAssertEqual(PlayLengthText.label(1500), "1.5 seconds")
        XCTAssertEqual(PlayLengthText.label(60_000), "1 minute")
        XCTAssertEqual(PlayLengthText.label(90_000), "1 min 30 s")
        XCTAssertEqual(PlayLengthText.label(120_000), "2 minutes")
    }

    func testAnUnusualPlayLengthIsOfferedToo() {
        XCTAssertEqual(PlayLengthText.options(current: 30_000).count, PlayLengthText.choices.count)
        XCTAssertTrue(PlayLengthText.options(current: 7000).contains(7000))
    }

    func testRecountPreview() {
        XCTAssertEqual(PlayLengthText.preview(more: 1, fewer: 0), "1 past play would start counting.")
        XCTAssertEqual(PlayLengthText.preview(more: 0, fewer: 3), "3 past plays would stop counting.")
        XCTAssertEqual(PlayLengthText.preview(more: 0, fewer: 0), "No past play would change.")
    }

    func testStorageSizes() {
        XCTAssertEqual(StorageSize.text(3 * StorageSize.gib / 2), "1.5 GB")
        XCTAssertEqual(StorageSize.text(10 << 20), "10 MB")
        XCTAssertEqual(StorageSize.gigabytes(100 << 20), 1)
        XCTAssertEqual(StorageSize.days(1), "1 day")
    }

    func testDiscordApplicationIds() {
        XCTAssertTrue(DiscordSettingsPage.valid(" 123456789012345678 "))
        XCTAssertFalse(DiscordSettingsPage.valid("1234"))
        XCTAssertFalse(DiscordSettingsPage.valid("12345678901234567x"))
    }

    func testDiscordChoicesComeFromTheServer() throws {
        let json = #"{"values":{"discord_status":"server","discord_line":"artist","discord_app_id":"123456789012345678","discord_logo":false,"discord_third_line":"facts","discord_no_fact":"album","discord_only_here":true},"saved":["discord_status"]}"#
        let values = try PreferencesMapper.decodeResponse(Data(json.utf8)).values
        XCTAssertEqual(values.discordStatus, "server")
        XCTAssertEqual(values.discordLine, "artist")
        XCTAssertEqual(values.discordAppId, "123456789012345678")
        XCTAssertEqual(values.discordLogo, false)
        XCTAssertEqual(values.discordThirdLine, "facts")
        XCTAssertEqual(values.discordNoFact, "album")
        XCTAssertEqual(values.discordOnlyHere, true)
    }

    func testServerAnswersDecode() throws {
        let storage = #"{"artwork":null,"cache":{"bytes":5,"cap_bytes":10,"files":1},"database_bytes":7,"disk":{"free_bytes":3,"total_bytes":9},"measured_at":null,"measurement_error":null,"measuring":true,"uploads":null}"#
        XCTAssertNil(try APIJSON.decode(SystemStorage.self, Data(storage.utf8)).artwork)
        let resources = #"{"cores":6,"cpu":{"used":0.25,"resonance":null},"measured_at":"2026-12-25T10:00:00Z","memory":{"total_bytes":10,"used_bytes":5},"parts":[{"id":"db","cpu":0.1,"memory_bytes":9,"memory_limit_bytes":10}],"resonance_measured":true,"swap":{"total_bytes":0,"used_bytes":0}}"#
        let r = try APIJSON.decode(SystemResources.self, Data(resources.utf8))
        XCTAssertTrue(SystemResources.nearLimit(r.parts[0]))
        XCTAssertEqual(SystemResources.percent(0.004), "0.4%")
        let canvas = #"{"cap_bytes":10,"count":2,"enabled":true,"max_age_days":30,"used_bytes":4}"#
        XCTAssertEqual(try APIJSON.decode(CanvasSettings.self, Data(canvas.utf8)).maxAgeDays, 30)
        let provider = #"{"providers":[{"capabilities":[],"details":{},"enabled":true,"id":"deezer","name":"Deezer","priority":4,"status":"ok","uses":[{"chain":["A","B"],"label":"Covers","position":2,"what":"covers"}]}]}"#
        XCTAssertEqual(try APIJSON.decode(Providers.self, Data(provider.utf8)).providers.first?.uses?.first?.position, 2)
    }
}
