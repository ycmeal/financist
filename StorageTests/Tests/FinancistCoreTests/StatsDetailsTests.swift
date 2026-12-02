import Foundation
import XCTest
@testable import FinancistCore

/// The «Итоги» sections: days, forecast, time of day, comparison and the category screen.
final class StatsDetailsTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }()

    private let food = UUID()
    private let cafe = UUID()

    private func date(_ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func month(_ m: Int) -> DateInterval {
        calendar.dateInterval(of: .month, for: date(m, 1))!
    }

    private func spend(_ amount: Decimal, _ day: Date, _ category: UUID? = nil, _ note: String = "") -> Expense {
        Expense(date: day, amount: amount, currency: .usd, categoryID: category ?? food, note: note, rates: [.usd: 1])
    }

    func testElapsedAndQuietDays() {
        let november = month(11)
        XCTAssertEqual(StatsDetails.elapsedDays(november, now: date(11, 26, 18), calendar: calendar), 26)
        XCTAssertEqual(StatsDetails.elapsedDays(november, now: date(12, 2), calendar: calendar), 30, "A past month counts whole")
        let items = [spend(10, date(11, 1)), spend(5, date(11, 1, 20)), spend(7, date(11, 3))]
        XCTAssertEqual(StatsDetails.quietDays(items, in: november, now: date(11, 4, 9), calendar: calendar), 2,
                       "4 days passed, spent on 2 of them")
    }

    func testPreviousSpanIsTheSameDays() throws {
        let span = try XCTUnwrap(StatsDetails.previousSpan(of: month(11), component: .month, now: date(11, 26, 12),
                                                            calendar: calendar))
        XCTAssertEqual(span.start, date(10, 1, 0))
        XCTAssertEqual(span.end, date(10, 26, 12), "1–26 October for 1–26 November")
        let whole = try XCTUnwrap(StatsDetails.previousSpan(of: month(11), component: .month, now: date(12, 2),
                                                             calendar: calendar))
        XCTAssertEqual(whole.start, date(10, 1, 0))
        XCTAssertEqual(whole.end, date(11, 1, 0), "A finished November compares with all of October, the 31st too")
        let march = try XCTUnwrap(StatsDetails.previousSpan(of: month(3), component: .month, now: date(3, 31, 12),
                                                             calendar: calendar))
        XCTAssertEqual(march.end, date(3, 1, 0), "1–31 March against February: never reaches into March")
    }

    func testMidnightBelongsToTheNewMonth() {
        let firstOfDecember = date(12, 1, 0)
        XCTAssertFalse(month(11).holds(firstOfDecember))
        XCTAssertTrue(month(12).holds(firstOfDecember))
        XCTAssertEqual(StatsDetails.quietDays([spend(10, firstOfDecember)], in: month(11), now: date(12, 2),
                                              calendar: calendar), 30)
    }

    func testCumulativeAndForecast() throws {
        let november = month(11)
        let items = [spend(100, date(11, 1)), spend(50, date(11, 3)), spend(30, date(11, 3, 20))]
        let line = StatsDetails.cumulative(items, in: november, currency: .usd, now: date(11, 4, 9), calendar: calendar)
        XCTAssertEqual(line.map(\.total), [100, 100, 180, 180])
        XCTAssertEqual(line.first?.day, date(11, 1, 0))

        XCTAssertEqual(StatsDetails.forecast(total: 180, interval: november, now: date(11, 4, 9), calendar: calendar), 1350,
                       "180 in 4 days → 45 a day → 1 350 in 30 days")
        XCTAssertNil(StatsDetails.forecast(total: 100, interval: november, now: date(11, 2), calendar: calendar),
                     "Too early to tell")
        XCTAssertNil(StatsDetails.forecast(total: 100, interval: month(10), now: date(11, 2), calendar: calendar),
                     "October is over")
    }

    func testTimeOfDay() {
        let items = [spend(10, date(11, 1, 7)), spend(30, date(11, 1, 13)), spend(60, date(11, 1, 19)), spend(0, date(11, 1, 2))]
        let shares = StatsDetails.byDayTime(items, currency: .usd, calendar: calendar)
        XCTAssertEqual(shares.map(\.time), [.morning, .day, .evening, .night])
        for (share, expected) in zip(shares.map(\.share), [0.1, 0.3, 0.6, 0]) {
            XCTAssertEqual(share, expected, accuracy: 1e-9)
        }
    }

    func testCategoryChangesBiggestFirst() throws {
        let now = [spend(140, date(11, 2), food), spend(10, date(11, 2), cafe)]
        let before = [spend(100, date(10, 2), food), spend(60, date(10, 2), cafe)]
        let changes = StatsDetails.categoryChanges(current: now, previous: before, currency: .usd)
        XCTAssertEqual(changes.map(\.categoryID), [cafe, food], "−50 before +40")
        XCTAssertEqual(try XCTUnwrap(changes[1].change), 0.4, accuracy: 1e-9)
        XCTAssertEqual(changes[0].delta, -50)
    }

    func testMonthFlows() {
        let incomes = [Income(date: date(11, 3), amount: 1000, currency: .usd, sourceID: UUID(), rates: [.usd: 1])]
        let flows = StatsDetails.monthFlows(expenses: [spend(300, date(11, 5)), spend(200, date(10, 5))], incomes: incomes,
                                            endingAt: date(11, 26), count: 3, currency: .usd, calendar: calendar)
        XCTAssertEqual(flows.map(\.month), [date(9, 1, 0), date(10, 1, 0), date(11, 1, 0)])
        XCTAssertEqual(flows.map(\.left), [0, -200, 700])
    }

    func testCategoryDetail() throws {
        let all = [
            spend(300, date(11, 21), cafe, "Nar Cafe"), spend(200, date(11, 7), cafe, "nar cafe"),
            spend(100, date(11, 9), cafe, "Starbucks"), spend(400, date(10, 5), cafe), spend(999, date(11, 9), food),
        ]
        let detail = StatsDetails.categoryDetail(cafe, all: all, interval: month(11),
                                                 previous: DateInterval(start: date(10, 1, 0), end: date(11, 1, 0)),
                                                 currency: .usd, now: date(11, 26), calendar: calendar)
        XCTAssertEqual(detail.total, 600)
        XCTAssertEqual(detail.count, 3)
        XCTAssertEqual(detail.averageCheck, 200)
        XCTAssertEqual(try XCTUnwrap(detail.change), 0.5, accuracy: 1e-9)
        XCTAssertEqual(detail.places.map(\.note), ["Nar Cafe", "Starbucks"], "«nar cafe» is the same place")
        XCTAssertEqual(detail.places.first?.count, 2)
        XCTAssertEqual(detail.months.map(\.total), [0, 0, 0, 0, 400, 600])
        XCTAssertEqual(detail.usualMonth, 500)
        XCTAssertEqual(detail.recent.first?.note, "Nar Cafe", "Newest first")
    }

    func testCompactNumbers() {
        XCTAssertEqual(StatsDetails.compact(980), "980")
        XCTAssertEqual(StatsDetails.compact(1380), "1,4к")
        XCTAssertEqual(StatsDetails.compact(3000), "3к")
        XCTAssertEqual(StatsDetails.compact(9500), "9,5к")
        XCTAssertEqual(StatsDetails.compact(12_400), "12к")
        XCTAssertEqual(StatsDetails.compact(Decimal(string: "999.6")!), "1к", "Not «1 000»")
        XCTAssertEqual(StatsDetails.compact(999_960), "1м", "Not «1000к»")
        XCTAssertEqual(StatsDetails.compact(1_250_000), "1,3м", "Sums of sum")
        XCTAssertEqual(StatsDetails.compact(48_000_000), "48м")
    }
}
