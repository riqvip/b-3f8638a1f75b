import AVFoundation
import SwiftUI
import XCTest
@testable import Resonance

final class UIRoundTests: XCTestCase {
    private let locale = Locale(identifier: "en_US")
    private let timeZone = TimeZone(identifier: "UTC")!

    private func row(_ track: Track, added: String? = nil) -> SongRowItem { SongRowItem(key: track.id, track: track, addedAt: added) }

    private func label(_ sort: String?, _ row: SongRowItem) -> String? {
        ListScrubLabel.label(sort: sort, row: row, locale: locale, timeZone: timeZone)
    }

    // MARK: Scroll bar

    func testScrollBarLabelFollowsTheSort() {
        var track = Track(id: "1", title: "glass harbor", artists: [ArtistRef(id: nil, name: "Velvet Static")])
        track.durationMs = 200_000
        track.playCount = 1
        let item = row(track, added: "2026-11-03T10:00:00Z")
        XCTAssertEqual(label(nil, item), "Nov 2026")
        XCTAssertEqual(label("added", item), "Nov 2026")
        XCTAssertEqual(label("title", item), "G")
        XCTAssertEqual(label("artist", item), "Velvet Static")
        XCTAssertEqual(label("album", item), "#")
        XCTAssertEqual(label("duration", item), "3:20")
        XCTAssertEqual(label("plays", item), "1 play")
        XCTAssertNil(label("released", item))
        XCTAssertNil(label(nil, row(track)))
    }

    func testScrollBarStaysBetweenTheButtonsAndTheBottom() {
        let long = ScrollBarTrack(height: 700, top: 96, bottom: 10, visible: 0.004)
        XCTAssertEqual(long.thumb, 44)
        XCTAssertEqual(long.y(0), 96)
        XCTAssertEqual(long.y(1) + long.thumb, 690)
        XCTAssertEqual(long.y(2), long.y(1))
        XCTAssertEqual(long.y(-1), 96)
        XCTAssertEqual(ScrollBarTrack(height: 700, top: 96, bottom: 10, visible: 0.5).thumb, 297)
    }

    // MARK: Swiping

    func testSwipeOnlyMovesTowardsASideWithAnAction() {
        XCTAssertEqual(RowSwipe.travel(50, add: true, remove: false), 50)
        XCTAssertEqual(RowSwipe.travel(-50, add: true, remove: false), 0)
        XCTAssertEqual(RowSwipe.travel(50, add: false, remove: true), 0)
        XCTAssertFalse(RowSwipe.armed(79))
        XCTAssertTrue(RowSwipe.armed(80))
        XCTAssertTrue(RowSwipe.armed(-80))
    }

    // MARK: Lyrics

    /// The browser's answers for the web's own CSS, read from Chrome.
    func testLyricBackgroundIsTheWebs() throws {
        for (cover, r, g, b) in [("#f2915a", 152, 63, 0), ("#762b21", 132, 55, 45), ("#535353", 82, 82, 82),
                                 ("#4b3bdb", 67, 69, 157), ("#0a0a0a", 82, 82, 82), ("#3ddc97", 0, 116, 64)] {
            let c = try XCTUnwrap(LyricTint.rgb(cover))
            XCTAssertEqual(c.0 * 255, Double(r), accuracy: 1, cover)
            XCTAssertEqual(c.1 * 255, Double(g), accuracy: 1, cover)
            XCTAssertEqual(c.2 * 255, Double(b), accuracy: 1, cover)
        }
        XCTAssertNil(LyricTint.rgb("not a colour"))
    }

    func testLyricLineFillsUntilTheNextOne() {
        let lines = [LyricLine(ms: 1000, text: "a"), LyricLine(ms: 3000, text: "b")]
        XCTAssertEqual(LyricAppearance.progress(lines, index: 0, ms: 2000), 0.5)
        XCTAssertEqual(LyricAppearance.progress(lines, index: 0, ms: 9000), 1)
        // The last line has four seconds.
        XCTAssertEqual(LyricAppearance.progress(lines, index: 1, ms: 5000), 0.5)
        XCTAssertEqual(LyricAppearance.progress(lines, index: -1, ms: 5000), 0)
        XCTAssertEqual(LyricAppearance.progress(lines, index: 2, ms: 5000), 0)
    }

    func testEqualizerBarsGoFromAQuarterToFull() {
        XCTAssertEqual(EqualizerBars.scale(0, at: 0), 0.25, accuracy: 0.001)
        XCTAssertEqual(EqualizerBars.scale(0, at: 0.45), 1, accuracy: 0.001)
        XCTAssertEqual(EqualizerBars.scale(1, at: 0.15), 1, accuracy: 0.001)
        XCTAssertEqual(EqualizerBars.scale(2, at: 0.3), EqualizerBars.scale(0, at: 0), accuracy: 0.001)
    }

    // MARK: Sheets

    func testSheetIsGlassHalfOpenAndSolidBeforeTheTop() {
        XCTAssertEqual(GlassSheetChrome.solid(height: 403, screen: 874), 0)
        XCTAssertEqual(GlassSheetChrome.solid(height: 778, screen: 874), 1)
        let half = GlassSheetChrome.solid(height: 560, screen: 874)
        XCTAssertTrue(half > 0 && half < 1)
    }

    // MARK: The page's top bar

    @MainActor func testTopBarFollowsTheScrollOffset() {
        let scroll = PageScroll(topOffset: 102, findOffset: 102)
        func go(_ offset: CGFloat) {
            var m = LibraryScrollMetrics()
            m.offsetY = offset - 62
            m.topInset = 62
            m.contentHeight = 200_000
            m.containerHeight = 760
            scroll.setMetrics(m)
        }
        scroll.setHeader(height: 420, fadeStart: 140)
        go(102)
        XCTAssertEqual(scroll.solid, 0)
        XCTAssertFalse(scroll.compact)
        XCTAssertFalse(scroll.chipsPinned)
        // A jump straight to the end, with the header long gone from the list.
        go(190_000)
        XCTAssertEqual(scroll.solid, 1)
        XCTAssertTrue(scroll.compact)
        XCTAssertTrue(scroll.chipsPinned)
        XCTAssertEqual(scroll.tail, 1)
        go(102)
        XCTAssertEqual(scroll.solid, 0)
        XCTAssertFalse(scroll.compact)
        XCTAssertFalse(scroll.chipsPinned)
    }

    @MainActor func testTitleWaitsUntilTheFadeCoversThePlayButton() {
        let scroll = PageScroll()
        scroll.setHeader(height: 420, fadeStart: 140)
        var m = LibraryScrollMetrics()
        m.offsetY = 420 - CollectionStyle.coveredLine - 1
        scroll.setMetrics(m)
        XCTAssertFalse(scroll.compact)
        XCTAssertLessThan(scroll.solid, 1)
        m.offsetY += 1
        scroll.setMetrics(m)
        XCTAssertTrue(scroll.compact)
        XCTAssertEqual(scroll.solid, 1)
    }

    // MARK: Preferences

    func testTimeRemainingIsRead() {
        XCTAssertEqual(PreferencesMapper.decodeValues(.object(["time_remaining": .bool(true)])).timeRemaining, true)
        XCTAssertNil(PreferencesMapper.decodeValues(.object([:])).timeRemaining)
    }

    // MARK: Another device's position

    func testARemotePositionRunsOnAndOnlyMovesForRealChanges() {
        let start = Date(timeIntervalSince1970: 1_000)
        func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
        let shown = PositionAnchor(ms: 60_000, at: start, playing: true, song: "a")
        XCTAssertEqual(shown.ms(at: at(5)), 65_000)
        // Paused: it stops where it is; played again, it goes on from there.
        let paused = shown.turned(playing: false, now: at(5))
        XCTAssertEqual(paused.ms(at: at(60)), 65_000)
        XCTAssertEqual(paused.turned(playing: true, now: at(60)).ms(at: at(61)), 66_000)
        // A report that is a little behind doesn't move it back; a seek or another song does.
        func next(_ ms: Double, _ song: String = "a") -> Double {
            PositionAnchor.next(shown, PositionAnchor(ms: ms, at: at(5), playing: true, song: song), now: at(5)).ms
        }
        XCTAssertEqual(next(64_800), 65_000)
        XCTAssertEqual(next(65_300), 65_300)
        XCTAssertEqual(next(64_000), 64_000)
        XCTAssertEqual(next(64_800, "b"), 64_800)
        // A report from 2 s ago is 2 s further by now.
        XCTAssertEqual(PositionAnchor.next(nil, PositionAnchor(ms: 1_000, at: at(3), playing: true, song: "a"), now: at(5)).ms, 3_000)
    }

    // MARK: Batch 27

    func testSuggestionsJoinPastSearches() {
        let past = ["Lantern walks", "lantern", "other", "lantern light", "lantern three"]
        let asked = ["lantern", "lantern season", "Lantern Walks", "lantérn live", "lantern four", "lantern five"]
        XCTAssertEqual(SearchCompletion.rows(for: "lantern", past: past, completed: asked, isFor: "lantern"),
                       ["Lantern walks", "lantern light", "lantern season", "lantérn live", "lantern four"])
        // Typed on: what no longer fits goes, until the new answer is there.
        XCTAssertEqual(SearchCompletion.rows(for: "lantern s", past: past, completed: asked, isFor: "lantern"), ["lantern season"])
        XCTAssertEqual(SearchCompletion.rows(for: "", past: past, completed: asked, isFor: ""), [])
        let parts = SearchCompletion.split("Lantern season", typed: "lantern")
        XCTAssertEqual(parts.typed, "Lantern")
        XCTAssertEqual(parts.added, " season")
        XCTAssertEqual(SearchCompletion.split("paper lanterns", typed: "lantern").added, "paper lanterns")
    }

    func testWatchVideoOpensAtTheSongsPart() {
        XCTAssertEqual(WatchTarget(videoId: "abc_-123", startMs: 330_400).url?.absoluteString,
                       "https://www.youtube.com/watch?v=abc_-123&t=330s")
        XCTAssertEqual(WatchTarget(videoId: "abc", startMs: 0).url?.absoluteString, "https://www.youtube.com/watch?v=abc")
        XCTAssertEqual(PreferencesMapper.decodeValues(.object(["display_watch_video": .bool(false)])).displayWatchVideo, false)
    }

    func testSongsWithABackupAreMarkedLinked() {
        let sources = [OwnSource(trackId: "a", main: true), OwnSource(trackId: "b", main: false),
                       OwnSource(trackId: "c", main: false), OwnSource(trackId: "c", main: true)]
        XCTAssertEqual(OwnSource.linked(sources), ["b", "c"])
    }

    func testTheBeatIsReadFromTheMiddleOfAFile() async throws {
        // Silence with one second of 90 Hz at 0:12.
        let url = FileManager.default.temporaryDirectory.appending(path: "beat-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100 * 20))
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<2 {
            let data = try XCTUnwrap(buffer.floatChannelData)[channel]
            for i in 0..<Int(buffer.frameLength) {
                let t = Double(i) / 44_100
                data[i] = (12..<13).contains(t) ? Float(0.5 * sin(2 * .pi * 90 * t)) : 0
            }
        }
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
        }
        let levels = try await BassLevels.read(url, from: 10, seconds: 5)
        XCTAssertEqual(levels.start, 10, accuracy: 0.1)
        XCTAssertEqual(levels.end, 15, accuracy: 0.1)
        XCTAssertLessThan(try XCTUnwrap(levels.level(at: 11.5)), 0.001)
        XCTAssertGreaterThan(try XCTUnwrap(levels.level(at: 12.5)), 0.05)
        XCTAssertLessThan(try XCTUnwrap(levels.level(at: 13.5)), 0.001)
        XCTAssertTrue(levels.covers(url, from: 10.5, ahead: 4))
        XCTAssertFalse(levels.covers(url, from: 12, ahead: 4))
        let end = try await BassLevels.read(url, from: 16, seconds: 20)
        XCTAssertTrue(end.last)
    }

    func testTheBeatIsFoundOverALoudConstantBass() {
        var finder = BeatFinder()
        let hits = (0..<600).filter { i in
            let t = Double(i) / 60
            return finder.hear(3 + 1.5 * exp(-t.truncatingRemainder(dividingBy: 0.5) * 12), 1.0 / 60) > 0
        }
        XCTAssertTrue((18...20).contains(hits.count), "\(hits.count) beats")
        var still = BeatFinder()
        XCTAssertLessThanOrEqual((0..<600).filter { _ in still.hear(2, 1.0 / 60) > 0 }.count, 1)
    }

    func testTheLogoBeatsToTheBassAndCoastsToAStop() {
        // A 90 Hz kick every half second.
        let rate = BassLevels.sampleRate
        let samples = (0..<Int(rate * 4)).map { i -> Float in
            let t = Double(i) / rate
            let since = t.truncatingRemainder(dividingBy: 0.5)
            return Float(0.5 * exp(-since * 30) * sin(2 * .pi * 90 * t))
        }
        let levels = BassLevels(url: URL(filePath: "/x"), start: 0, last: true, values: BassLevels.measure(samples))
        XCTAssertGreaterThan(levels.level(at: 1.02) ?? 0, 0.05)
        XCTAssertLessThan(levels.level(at: 1.45) ?? 1, 0.001)
        XCTAssertNil(levels.level(at: 60))

        let motion = LogoMotion()
        let start = Date(timeIntervalSince1970: 0)
        var beats = 0, before = 0.0, now = 0.0
        while now < 4 {
            let pose = motion.step(to: start.addingTimeInterval(now), playing: true, bass: levels.level(at: now))
            if pose.pulse > before + 0.2 { beats += 1 }
            before = pose.pulse
            now += 1 / 60
        }
        XCTAssertTrue((6...8).contains(beats), "\(beats) beats")
        XCTAssertNotEqual(motion.pose.inner, 0)
        while now < 4 + LogoMotion.coastSeconds {
            _ = motion.step(to: start.addingTimeInterval(now), playing: false, bass: nil)
            now += 1 / 60
        }
        let rest = motion.pose
        _ = motion.step(to: start.addingTimeInterval(now), playing: false, bass: nil)
        XCTAssertEqual(motion.pose.inner, rest.inner, accuracy: 0.01)
    }

    // MARK: Search

    /// Scrolling the results closed the keyboard and the next update opened it again.
    @MainActor func testSearchKeyboardStaysClosedOnceClosed() {
        var focused = true
        let view = SearchFieldView(text: .constant("reunion"), focused: Binding(get: { focused }, set: { focused = $0 }),
                                   keyboard: KeyboardRequest(), onSubmit: {})
        let coordinator = view.makeCoordinator()
        let field = ResonanceSearchField()
        field.wantsFirstResponder = true

        coordinator.textFieldDidEndEditing(field)
        XCTAssertTrue(coordinator.suppressAutoFocus)
        XCTAssertFalse(field.wantsFirstResponder)
        XCTAssertTrue(focused, "The results stay open")

        coordinator.textFieldDidBeginEditing(field)
        XCTAssertFalse(coordinator.suppressAutoFocus, "A tap opens it again")

        // Rebuilding the page takes the field out of its window while it is in use.
        field.willMove(toWindow: nil)
        coordinator.textFieldDidEndEditing(field)
        XCTAssertFalse(coordinator.suppressAutoFocus)
    }
}
