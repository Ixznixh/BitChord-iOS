import Foundation
import XCTest
@testable import Replay

final class ReplayStreaksTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    func testEmptyHistoryReturnsZeroes() {
        let summary = ReplayStreakCalculator.calculate(listeningDates: [], referenceDate: date(2026, 12, 21), calendar: calendar)
        XCTAssertEqual(summary.currentStreakDays, 0)
        XCTAssertEqual(summary.longestStreakDays, 0)
        XCTAssertEqual(summary.activeDaysCount, 0)
        XCTAssertNil(summary.peakHour)
    }

    func testCrossMonthStreakAndPeakHour() {
        let dates = [
            date(2026, 11, 29, 21),
            date(2026, 11, 30, 21),
            date(2026, 12, 1, 21),
            date(2026, 12, 2, 9),
            date(2026, 12, 10, 14),
            date(2026, 12, 11, 14),
        ]
        let summary = ReplayStreakCalculator.calculate(listeningDates: dates, referenceDate: date(2026, 12, 12), calendar: calendar)
        XCTAssertEqual(summary.longestStreakDays, 4)
        XCTAssertEqual(summary.currentStreakDays, 2)
        XCTAssertEqual(summary.activeDaysCount, 6)
        XCTAssertEqual(summary.peakHour, 21)
        XCTAssertEqual(summary.hourlyCounts[21], 3)
        XCTAssertEqual(summary.hourlyCounts[14], 2)
    }
}
