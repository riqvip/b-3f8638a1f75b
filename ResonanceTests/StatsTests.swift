import XCTest
@testable import Resonance

/// The parts of Stats that count something themselves.
final class StatsTests: XCTestCase {
    func testTasteAddsUpAndLeavesAGapWithoutMusic() {
        let taste = StatsTaste(buckets: [.init(start: "2026-01-01", plays: 10), .init(start: "2026-02-01", plays: 0), .init(start: "2026-03-01", plays: 4)],
                               series: [.init(name: "rock", plays: [5, 0, 4]), .init(name: "jazz", plays: [3, 0, 0])], coverage: 1)
        let shares = taste.shares
        XCTAssertEqual(shares.count, 6)
        XCTAssertEqual(shares.prefix(3).map(\.name), ["rock", "jazz", "Others"])
        XCTAssertEqual(shares.prefix(3).reduce(0) { $0 + $1.share }, 1, accuracy: 1e-9)
        XCTAssertEqual(shares[2].share, 0.2, accuracy: 1e-9)
        XCTAssertNotEqual(shares[0].run, shares[3].run)
    }

    func testCalendarHasEveryDayAndWeeksFromMonday() {
        let items = (1...20).map { TimelinePoint(start: String(format: "2024-01-%02d", $0), plays: 1, msPlayed: $0 == 20 ? 54_000_000 : 3_600_000) }
        let months = YearGrid.months(2024, items)
        XCTAssertEqual(months.map(\.count).reduce(0, +), 366)
        XCTAssertEqual(months[0][0].level, 1, "one extraordinary day doesn't turn the others pale")
        XCTAssertEqual(months[0][20].level, 0)
        XCTAssertEqual(YearGrid.offset(2024, 1), 0, "a Monday")
        XCTAssertEqual(YearGrid.offset(2024, 9), 6, "a Sunday")
    }

    func testWorldMapIsInTheAppAndKeepsSmallCountsVisible() throws {
        let world = try XCTUnwrap(WorldShapes.shared)
        let france = try XCTUnwrap(world.path("FR", scale: 1)).boundingRect
        XCTAssertTrue(CGRect(x: 0, y: 0, width: world.w, height: world.h).contains(france))
        XCTAssertNotNil(world.dots["SG"])
        XCTAssertEqual(WorldShapes.name("FR"), "France")
        XCTAssertEqual(WorldShapes.level(1, of: 5_000), 0.2)
        XCTAssertEqual(WorldShapes.level(5_000, of: 5_000), 1)
        XCTAssertEqual(WorldShapes.level(0, of: 5_000), 0)
    }
}
