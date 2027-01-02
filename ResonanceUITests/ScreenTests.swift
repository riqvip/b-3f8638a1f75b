import XCTest

/// Opens every main screen in demo mode and saves a screenshot of each, in dark and light.
@MainActor final class ScreenTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = true }

    private let screens = ["home", "playing", "library", "search", "playlist", "album", "artist", "liked", "mix", "settings", "create", "profile", "menu", "nowplaying",
                           "history", "stats", "deleted", "downloads", "devices", "remote", "remotebar", "offline", "offlineplaylist", "syncnotes",
                           "spotify", "uploads", "matching", "autochanges", "duplicates", "system", "serversettings",
                           "aboutsong", "aboutalbum", "charts", "madeforyou",
                           "discography", "general", "librarysettings", "details", "sound", "asleepbar", "asleepdevices",
                           "notifications", "remindercard", "reminderstack", "remindsheet", "remindertimes", "albumsong"]

    // One test per screen: the CI simulator sometimes won't quit the app ("Failed to terminate"),
    // which XCTest can't recover from, so a flake now costs one screenshot instead of a batch.
    func testScreen01_home() { capture(appearance: "dark", list: ["home"]) }
    func testScreen02_playing() { capture(appearance: "dark", list: ["playing"]) }
    func testScreen03_library() { capture(appearance: "dark", list: ["library"]) }
    func testScreen04_search() { capture(appearance: "dark", list: ["search"]) }
    func testScreen05_playlist() { capture(appearance: "dark", list: ["playlist"]) }
    func testScreen06_album() { capture(appearance: "dark", list: ["album"]) }
    func testScreen07_artist() { capture(appearance: "dark", list: ["artist"]) }
    func testScreen08_liked() { capture(appearance: "dark", list: ["liked"]) }
    func testScreen09_mix() { capture(appearance: "dark", list: ["mix"]) }
    func testScreen10_settings() { capture(appearance: "dark", list: ["settings"]) }
    func testScreen11_create() { capture(appearance: "dark", list: ["create"]) }
    func testScreen12_profile() { capture(appearance: "dark", list: ["profile"]) }
    func testScreen13_menu() { capture(appearance: "dark", list: ["menu"]) }
    func testScreen14_nowplaying() { capture(appearance: "dark", list: ["nowplaying"]) }
    func testScreen15_history() { capture(appearance: "dark", list: ["history"]) }
    func testScreen16_stats() { capture(appearance: "dark", list: ["stats"]) }
    func testScreen17_deleted() { capture(appearance: "dark", list: ["deleted"]) }
    func testScreen18_downloads() { capture(appearance: "dark", list: ["downloads"]) }
    func testScreen19_devices() { capture(appearance: "dark", list: ["devices"]) }
    func testScreen20_remote() { capture(appearance: "dark", list: ["remote"]) }
    func testScreen21_remotebar() { capture(appearance: "dark", list: ["remotebar"]) }
    func testScreen22_offline() { capture(appearance: "dark", list: ["offline"]) }
    func testScreen23_offlineplaylist() { capture(appearance: "dark", list: ["offlineplaylist"]) }
    func testScreen24_syncnotes() { capture(appearance: "dark", list: ["syncnotes"]) }
    func testScreen25_spotify() { capture(appearance: "dark", list: ["spotify"]) }
    func testScreen26_uploads() { capture(appearance: "dark", list: ["uploads"]) }
    func testScreen27_matching() { capture(appearance: "dark", list: ["matching"]) }
    func testScreen28_autochanges() { capture(appearance: "dark", list: ["autochanges"]) }
    func testScreen29_duplicates() { capture(appearance: "dark", list: ["duplicates"]) }
    func testScreen30_system() { capture(appearance: "dark", list: ["system"]) }
    func testScreen31_serversettings() { capture(appearance: "dark", list: ["serversettings"]) }
    func testScreen32_aboutsong() { capture(appearance: "dark", list: ["aboutsong"]) }
    func testScreen33_aboutalbum() { capture(appearance: "dark", list: ["aboutalbum"]) }
    func testScreen34_charts() { capture(appearance: "dark", list: ["charts"]) }
    func testScreen35_madeforyou() { capture(appearance: "dark", list: ["madeforyou"]) }
    func testScreen36_discography() { capture(appearance: "dark", list: ["discography"]) }
    func testScreen37_general() { capture(appearance: "dark", list: ["general"]) }
    func testScreen38_librarysettings() { capture(appearance: "dark", list: ["librarysettings"]) }
    func testScreen39_details() { capture(appearance: "dark", list: ["details"]) }
    func testScreen40_sound() { capture(appearance: "dark", list: ["sound"]) }
    func testScreen41_asleepbar() { capture(appearance: "dark", list: ["asleepbar"]) }
    func testScreen42_asleepdevices() { capture(appearance: "dark", list: ["asleepdevices"]) }
    /// Light mode on a few representative screens; every screen in light costs CI minutes.
    func testScreensLight() { capture(appearance: "light", list: ["home", "playlist", "settings", "nowplaying", "stats", "devices"]) }

    func testSignIn() {
        let app = launch(screen: "signin", appearance: "dark")
        XCTAssertTrue(app.textFields["serverField"].waitForExistence(timeout: 15))
        shot("signin-dark")
    }

    func testSearchTyping() {
        let app = launch(screen: "search", appearance: "dark")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.tap()
        field.typeText("neon")
        sleep(2)
        shot("search-results-dark")
    }

    func testNowPlayingQueueAndLyrics() {
        let app = launch(screen: "nowplaying", appearance: "dark")
        XCTAssertTrue(app.staticTexts["nowPlayingTitle"].waitForExistence(timeout: 15))
        sleep(1)
        shot("nowplaying-dark")
        app.swipeUp()
        sleep(1)
        shot("nowplaying-scrolled-dark")
        let lyrics = app.buttons["lyricsCard"]
        if lyrics.waitForExistence(timeout: 5) {
            lyrics.tap()
            sleep(2)
            shot("lyrics-dark")
            app.buttons["Close"].firstMatch.tap()
            sleep(1)
        }
        app.swipeDown()
        let queue = app.buttons["queueButton"]
        if queue.waitForExistence(timeout: 5) {
            queue.tap()
            sleep(2)
            shot("queue-dark")
        }
    }

    func testNowPlayingMoreSheet() {
        let app = launch(screen: "nowplaying", appearance: "dark")
        XCTAssertTrue(app.staticTexts["nowPlayingTitle"].waitForExistence(timeout: 15))
        let more = app.buttons["playerMore"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        sleep(1)
        shot("nowplaying-more-dark")
    }

    /// The song menu as a long press on a row, its Add to playlist submenu, and the ⋯ button.
    func testSongMenus() {
        let app = launch(screen: "playlist", appearance: "dark")
        let row = app.descendants(matching: .any)["playlistPage"]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        sleep(2)
        let more = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'More options for'")).element(boundBy: 1)
        if more.waitForExistence(timeout: 5) {
            more.tap()
            sleep(1)
            shot("songmenu-more-dark")
            let add = app.buttons["Add to playlist"].firstMatch
            if add.waitForExistence(timeout: 3) { add.tap(); sleep(1); shot("songmenu-addto-dark") }
            app.tap()
        }
        let cell = app.staticTexts.element(boundBy: 12)
        cell.press(forDuration: 1.2)
        sleep(1)
        shot("songmenu-longpress-dark")
    }

    func testStatsScrolled() {
        let app = launch(screen: "stats", appearance: "dark")
        XCTAssertTrue(app.descendants(matching: .any)["statsPage"].waitForExistence(timeout: 15))
        sleep(2)
        app.swipeUp()
        sleep(1)
        shot("stats-scrolled-dark")
        app.swipeUp()
        sleep(1)
        shot("stats-scrolled2-dark")
    }

    func testScreen43_notifications() { capture(appearance: "dark", list: ["notifications"]) }
    func testScreen44_remindercard() { capture(appearance: "dark", list: ["remindercard"]) }
    func testScreen45_reminderstack() { capture(appearance: "dark", list: ["reminderstack"]) }
    func testScreen46_remindsheet() { capture(appearance: "dark", list: ["remindsheet"]) }
    func testScreen47_remindertimes() { capture(appearance: "dark", list: ["remindertimes"]) }
    func testScreen48_albumsong() { capture(appearance: "dark", list: ["albumsong"]) }

    /// Release names stay whole in the menu: they often differ only at the end.
    func testReleaseMenu() {
        let app = launch(screen: "album", appearance: "dark")
        XCTAssertTrue(app.descendants(matching: .any)["albumPage"].waitForExistence(timeout: 15))
        let open = app.buttons["1 more release"].firstMatch
        for _ in 0..<5 where !open.isHittable { app.swipeUp(); sleep(1) }
        open.tap()
        let custom = app.buttons.matching(NSPredicate(format: "label CONTAINS '[Custom]'")).firstMatch
        XCTAssertTrue(custom.waitForExistence(timeout: 5))
        sleep(1)
        shot("album-releases-dark")
        custom.tap()
        sleep(2)
        for _ in 0..<5 where !open.isHittable { app.swipeUp(); sleep(1) }
        open.tap()
        XCTAssertTrue(app.buttons["Make this the default"].waitForExistence(timeout: 5))
        sleep(1)
        shot("album-releases-other-dark")
    }

    func testSettingsScrolled() {
        let app = launch(screen: "settings", appearance: "dark")
        XCTAssertTrue(app.descendants(matching: .any)["settings"].waitForExistence(timeout: 15))
        app.swipeUp()
        sleep(1)
        shot("settings-scrolled-dark")
    }

    func testRemoteQueue() {
        let app = launch(screen: "remote", appearance: "dark")
        let queue = app.buttons["queueButton"]
        XCTAssertTrue(queue.waitForExistence(timeout: 15))
        queue.tap()
        sleep(2)
        shot("remote-queue-dark")
    }

    func testPlayFromPlaylist() {
        let app = launch(screen: "album", appearance: "dark")
        let play = app.buttons["playButton"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        play.tap()
        sleep(2)
        XCTAssertTrue(app.descendants(matching: .any)["miniPlayer"].exists, "The mini player shows after playing")
        shot("album-playing-dark")
    }

    /// The solid tint bar, single compact play button and pinned chips row after scrolling.
    func testPlaylistScrolled() {
        let app = launch(screen: "playlist", appearance: "dark")
        XCTAssertTrue(app.descendants(matching: .any)["playlistPage"].waitForExistence(timeout: 15))
        sleep(2)
        app.swipeUp()
        sleep(1)
        app.swipeUp()
        sleep(1)
        shot("playlist-scrolled-dark")
    }

    /// Pulling down reveals Find on this page; typing filters the list and Cancel hides it.
    func testFindOnPage() {
        let app = launch(screen: "playlist", appearance: "dark")
        XCTAssertTrue(app.descendants(matching: .any)["playlistPage"].waitForExistence(timeout: 15))
        sleep(2)
        app.swipeDown()
        sleep(1)
        let field = app.textFields["Find on this page"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Pulling down reveals Find on this page")
        shot("playlist-find-open-dark")
        field.tap()
        field.typeText("zzzz")
        sleep(1)
        shot("playlist-find-filtered-dark")
        let cancel = app.buttons["Cancel"].firstMatch
        if cancel.waitForExistence(timeout: 3) { cancel.tap() }
        sleep(1)
        shot("playlist-find-closed-dark")
    }

    private func capture(appearance: String, list: [String]) {
        for screen in list {
            let i = screens.firstIndex(of: screen) ?? 0
            let app = launch(screen: screen, appearance: appearance)
            _ = app.wait(for: .runningForeground, timeout: 15)
            sleep(2)
            shot(String(format: "%02d-%@-%@", i + 1, screen, appearance))
            // Quit it here and let the simulator settle: relaunching straight away sometimes
            // fails with "Failed to terminate" and ends the whole run.
            app.terminate()
            _ = app.wait(for: .notRunning, timeout: 10)
            sleep(1)
        }
    }

    private func launch(screen: String, appearance: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--demo-screen", screen, "--appearance", appearance]
        app.launch()
        return app
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
