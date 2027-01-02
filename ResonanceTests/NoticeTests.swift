import XCTest
@testable import Resonance

final class NoticeTests: XCTestCase {
    private let decoder: JSONDecoder = { let d = JSONDecoder(); d.keyDecodingStrategy = .convertFromSnakeCase; return d }()

    private func answer(_ items: String) throws -> [Notice] {
        try decoder.decode(Notices.Answer.self, from: Data("{\"items\":[\(items)],\"until\":\"2027-01-01T00:00:00Z\"}".utf8)).items
    }

    func testNoticesReadAndSayWhatIsWrong() throws {
        let list = try answer("""
        {"id":"a","level":"urgent","at":"2027-01-01T00:00:00Z","new":true,"artist":null,
         "what":{"kind":"backup","last_success_at":null,"error":"disk full"}},
        {"id":"b","level":"notice","at":"2027-01-01T00:00:00Z","new":false,"artist":null,
         "what":{"kind":"storage","free_bytes":10737418240}},
        {"id":"c","level":"purple","at":"2027-01-01T00:00:00Z","new":false,"what":{"kind":"storage"}},
        {"id":"d","level":"info","at":"2027-01-01T00:00:00Z","new":true,
         "artist":{"id":"ar","name":"Mira Solen","artwork_url":null},
         "what":{"kind":"month","month":"2026-12-01","hours":187,"plays":3251,"artist_id":"ar"}}
        """)
        XCTAssertEqual(list.map(\.id), ["a", "b", "d"], "one of a shape this build doesn't know hides no other")
        let lines = list.compactMap(NoticeLine.init)
        XCTAssertEqual(lines.map(\.title), ["The backup failed", "10 GB left on server", "December in music"])
        XCTAssertEqual(lines[0].text, "There is no good one yet")
        XCTAssertEqual(lines[2].text, "187 hours, most of all Mira Solen")
        XCTAssertEqual(lines[2].route, .statsMonth("2026-12-01"))
        XCTAssertNil(NoticeLine(Notice(id: "x", level: .notice, at: "", new: true, artist: nil, what: NoticeWhat(kind: "newer"))))
    }

    func testAnArtistToCheckIsNamedAndCanBeCleared() throws {
        let list = try answer("""
        {"id":"a","level":"notice","at":"2027-01-01T00:00:00Z","new":true,
         "artist":{"id":"ar","name":"Mira Solen","artwork_url":null},
         "what":{"kind":"artists_to_check","count":1,"artist_id":"ar","questions":["q"]}},
        {"id":"b","level":"notice","at":"2027-01-01T00:00:00Z","new":true,"artist":null,
         "what":{"kind":"artists_to_check","count":2,"artist_id":null,"questions":["q","r"]}},
        {"id":"c","level":"urgent","at":"2027-01-01T00:00:00Z","new":true,"artist":null,
         "what":{"kind":"youtube","cookies":true}}
        """)
        XCTAssertEqual(list.compactMap(NoticeLine.init).map(\.title),
                       ["Is Mira Solen one artist or two?", "2 artists to check", "YouTube wants a sign-in"])
        XCTAssertEqual(list.map(\.canClear), [true, true, false])
    }

    @MainActor func testAClearedOneStaysAwayUnlessTheServerRefuses() async {
        let api = API(server: URL(string: "https://stub.invalid")!, token: "t", configuration: StubServer.configuration)
        let list = """
        {"items":[{"id":"m","level":"info","at":"2027-01-01T00:00:00Z","new":false,
          "artist":{"id":"ar","name":"Mira Solen","artwork_url":null},
          "what":{"kind":"milestone","plays":500,"on":"2026-12-30","artist_id":"ar"}}],"until":"2027-01-01T00:00:00Z"}
        """
        let bell = Notices()
        StubServer.start { method, path in
            if method == "DELETE" { return (500, "{}") }
            return path == "/api/notices" ? (200, list) : (404, "{}")
        }
        await bell.load(api)
        XCTAssertEqual(bell.items.map(\.id), ["m"])
        let refused = await bell.clear("m", api)
        XCTAssertFalse(refused)
        XCTAssertEqual(bell.items.map(\.id), ["m"], "it is back")

        StubServer.start { method, path in
            if method == "DELETE" { return (204, "") }
            return path == "/api/notices" ? (200, list) : (404, "{}")
        }
        let done = await bell.clear("m", api)
        XCTAssertTrue(done)
        XCTAssertTrue(StubServer.requests.contains("DELETE /api/notices/m"))
        await bell.load(api)
        XCTAssertTrue(bell.items.isEmpty, "a list from before doesn't bring it back")
    }

    @MainActor func testReadOnesStayWithoutTheirDot() async {
        let api = API(server: URL(string: "https://stub.invalid")!, token: "t", configuration: StubServer.configuration)
        let list = """
        {"items":[{"id":"m","level":"info","at":"2027-01-01T00:00:00Z","new":true,"read":false,
          "artist":{"id":"ar","name":"Mira Solen","artwork_url":null},
          "what":{"kind":"milestone","plays":500,"on":"2026-12-30","artist_id":"ar"}},
          {"id":"b","level":"urgent","at":"2027-01-01T00:00:00Z","new":true,"read":false,"artist":null,
          "what":{"kind":"youtube","cookies":true}}],"until":"2027-01-01T00:00:00Z"}
        """
        let bell = Notices()
        StubServer.start { method, path in
            if method == "POST" { return (204, "") }
            return path == "/api/notices" ? (200, list) : (404, "{}")
        }
        await bell.load(api)
        XCTAssertEqual(bell.items.map(\.unread), [true, false], "a red one can't be read away")
        await bell.read(["m", "b"], api)
        XCTAssertTrue(StubServer.requests.contains("POST /api/notices/read"))
        XCTAssertEqual(bell.items.map(\.id), ["m", "b"])
        XCTAssertEqual(bell.items.map(\.unread), [false, false])
        await bell.load(api)
        XCTAssertEqual(bell.items.map(\.unread), [false, false], "a list from before doesn't bring the dot back")
    }

    func testTheMostSeriousWins() {
        XCTAssertEqual([NoticeLevel.info, .urgent, .notice].max(), .urgent)
        XCTAssertEqual([NoticeLevel.info, .notice].max(), .notice)
    }

    func testAnOlderBuildHearsOfTheNewestAndOfSecurityFixes() {
        XCTAssertNil(OwnNotice.update(installed: "172", newest: "172", security: nil))
        XCTAssertNil(OwnNotice.update(installed: "173", newest: "172", security: "172"))
        XCTAssertEqual(OwnNotice.update(installed: "99", newest: "172", security: nil)?.level, .notice)
        XCTAssertEqual(OwnNotice.update(installed: "171", newest: "173", security: "172")?.level, .urgent, "172 was the fix")
        XCTAssertEqual(OwnNotice.update(installed: "172", newest: "173", security: "172")?.level, .notice)
    }

    func testTheSignatureIsToldTwoDaysAhead() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(OwnNotice.renewal(expires: nil, now: now))
        XCTAssertNil(OwnNotice.renewal(expires: now.addingTimeInterval(3 * 86_400), now: now))
        XCTAssertNotNil(OwnNotice.renewal(expires: now.addingTimeInterval(86_400), now: now))
        XCTAssertEqual(OwnNotice.renewalMoment(expires: now.addingTimeInterval(7 * 86_400), now: now), now.addingTimeInterval(6 * 86_400))
        XCTAssertNil(OwnNotice.renewalMoment(expires: now.addingTimeInterval(3600), now: now), "too late for a day ahead")
        var profile = Data([0x30, 0x82, 0xff])
        profile.append(try PropertyListSerialization.data(fromPropertyList: ["ExpirationDate": now], format: .xml, options: 0))
        profile.append(Data([0x00, 0xff]))
        XCTAssertEqual(OwnNotice.expiry(profile: profile), now)
        XCTAssertNil(OwnNotice.expiry(profile: Data([1, 2, 3])))
    }

    func testAFullIPhoneIsRecognised() {
        let full = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        XCTAssertTrue(DownloadProblem.failed(full).noSpace)
        XCTAssertTrue(DownloadProblem.failed(NSError(domain: NSCocoaErrorDomain, code: 512, userInfo: [NSUnderlyingErrorKey: full])).noSpace)
        XCTAssertFalse(DownloadProblem.failed(URLError(.timedOut)).noSpace)
        XCTAssertNil(OwnNotice.storage(songs: 0))
    }

    func testAMonthOfTheStats() {
        XCTAssertEqual(StatsView.monthQuery("2026-12-01"), "from=2026-12-01&to=2026-12-31")
        XCTAssertEqual(StatsView.monthQuery("2027-02-01"), "from=2027-02-01&to=2027-02-28")
        XCTAssertEqual(StatsView.monthQuery("nonsense"), "")
    }

    func testSwitchesFollowTheOtherDevices() throws {
        let json = #"{"notifications_off":["services","something_newer"]}"#
        let values = PreferencesMapper.decodeValues(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))
        XCTAssertEqual(values.notificationsOff, ["services", "something_newer"])
    }
}
