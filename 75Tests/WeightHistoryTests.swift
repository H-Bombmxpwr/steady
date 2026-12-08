import XCTest
@testable import _5

final class WeightHistoryTests: XCTestCase {
    private let cal = Calendar.current
    private var today: Date { cal.startOfDay(for: Date()) }
    private func d(_ offset: Int) -> Date { cal.date(byAdding: .day, value: offset, to: today)! }

    private func history() -> WeightHistory {
        WeightHistory(weighIns: [(d(-40), 190, 190), (d(-10), 186, 188), (d(-3), 187, 187.5), (d(0), 185, 186.8)],
                      photos: [(d(-10), ["a.jpg"]), (d(-5), ["b.jpg", "c.jpg"]), (d(-200), [])])
    }

    func testWeighInsAndPhotoDaysMergeOldestFirst() {
        let e = history().entries
        XCTAssertEqual(e.map(\.date), [d(-40), d(-10), d(-5), d(-3), d(0)], "empty photo days are skipped")
        XCTAssertEqual(e[1].photos, ["a.jpg"])
        XCTAssertNil(e[2].weight, "photo-only day")
    }

    func testChangeIsAgainstThePreviousWeighIn() {
        let e = history().entries
        XCTAssertNil(e[0].change)
        XCTAssertEqual(e[1].change, -4)
        XCTAssertNil(e[2].change, "photo-only days have no change")
        XCTAssertEqual(e[3].change, 1, "skips the photo-only day in between")
        XCTAssertEqual(e[4].change, -2)
    }

    func testRangesFilter() {
        let h = history()
        XCTAssertEqual(h.entries(in: .month).count, 4)
        XCTAssertEqual(h.entries(in: .quarter).count, 5)
        XCTAssertEqual(h.entries(in: .all).count, 5)
    }

    func testSummary() {
        let s = WeightHistory.summary(history().entries(in: .month))
        XCTAssertEqual(s.change, -1)
        XCTAssertEqual(s.lowest?.weight, 185)
        XCTAssertEqual(s.highest?.weight, 187)
        XCTAssertNil(WeightHistory.summary([]).change)
    }

    func testNearestPhotoWithinAWeek() {
        let h = history()
        XCTAssertEqual(h.nearestPhoto(to: d(-3))?.date, d(-5))
        XCTAssertEqual(h.nearestPhoto(to: d(0))?.date, d(-5))
        XCTAssertNil(h.nearestPhoto(to: d(-40)), "nothing within 7 days")
        XCTAssertEqual(h.nearestPhoto(to: d(-10))?.date, d(-5), "a day's own photos don't count")
    }

    func testNearestEntryToAChartTap() {
        let e = history().entries
        let tap = d(-4).addingTimeInterval(3 * 3600)
        XCTAssertEqual(WeightHistory.nearest(to: tap, in: e)?.date, d(-3))
    }

    func testPhotoCaptionCarriesWeight() {
        XCTAssertTrue(PhotoItem(dayNumber: 12, date: Date(), filename: "x", weight: 185.04).label == "Day 12 · 185.0 lb")
        XCTAssertEqual(PhotoItem(dayNumber: 12, date: Date(), filename: "x").label, "Day 12")
    }
}
