import Foundation

/// Pure listening streak & 24-hour rhythm calculator for Replay 2.0.
public struct ReplayStreakSummary: Equatable, Sendable {
    public let currentStreakDays: Int
    public let longestStreakDays: Int
    public let activeDaysCount: Int
    /// 24 buckets indexed `0...23` representing play counts by local hour.
    public let hourlyCounts: [Int]

    public var peakHour: Int? {
        guard let maxVal = hourlyCounts.max(), maxVal > 0 else { return nil }
        return hourlyCounts.firstIndex(of: maxVal)
    }

    public init(currentStreakDays: Int, longestStreakDays: Int, activeDaysCount: Int, hourlyCounts: [Int]) {
        self.currentStreakDays = currentStreakDays
        self.longestStreakDays = longestStreakDays
        self.activeDaysCount = activeDaysCount
        self.hourlyCounts = hourlyCounts
    }
}

public enum ReplayStreakCalculator {
    /// Computes active day streaks across month/year boundaries using the supplied calendar.
    public static func calculate(
        listeningDates: [Date],
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> ReplayStreakSummary {
        var hourly = Array(repeating: 0, count: 24)
        var uniqueDays = Set<Date>()

        for date in listeningDates {
            let hour = calendar.component(.hour, from: date)
            if (0..<24).contains(hour) { hourly[hour] += 1 }
            uniqueDays.insert(calendar.startOfDay(for: date))
        }

        guard !uniqueDays.isEmpty else {
            return ReplayStreakSummary(currentStreakDays: 0, longestStreakDays: 0, activeDaysCount: 0, hourlyCounts: hourly)
        }

        let sortedDays = uniqueDays.sorted()
        var longest = 1
        var run = 1
        for i in 1..<sortedDays.count {
            if let next = calendar.date(byAdding: .day, value: 1, to: sortedDays[i - 1]),
               calendar.isDate(next, inSameDayAs: sortedDays[i]) {
                run += 1
                longest = max(longest, run)
            } else {
                run = 1
            }
        }

        let today = calendar.startOfDay(for: referenceDate)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)
        var current = 0
        var cursor: Date?
        if uniqueDays.contains(today) {
            cursor = today
        } else if let yesterday, uniqueDays.contains(yesterday) {
            cursor = yesterday
        }
        while let day = cursor, uniqueDays.contains(day) {
            current += 1
            cursor = calendar.date(byAdding: .day, value: -1, to: day)
        }

        return ReplayStreakSummary(
            currentStreakDays: current,
            longestStreakDays: longest,
            activeDaysCount: uniqueDays.count,
            hourlyCounts: hourly
        )
    }
}
