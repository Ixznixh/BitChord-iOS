import BitChordCore
import BitChordTestSupport
import XCTest
@testable import Replay

final class Replay2Tests: XCTestCase {
    private func makeStats() throws -> ReplayListeningStats {
        let dir = try makeTemporaryDirectory()
        return ReplayListeningStats(
            store: JSONFileStore(directory: dir),
            facts: nil,
            now: { replayUTCDate(2026, 8, 14, 17) },
            calendar: replayUTCCalendar()
        )
    }

    func testTodayPeriodFiltersTracksStrictlyToCurrentDay() throws {
        let stats = try makeStats()
        let yesterday = replayUTCDate(2026, 8, 13, 19)
        let today = replayUTCDate(2026, 8, 14, 11)

        stats.record(replaySong("yday", title: "Yesterday Track"), playedMs: 240_000, countsAsPlay: true, at: yesterday)
        stats.record(replaySong("today", title: "Today Track"), playedMs: 120_000, countsAsPlay: true, at: today)

        let daily = stats.summary(for: .today, today: today)
        XCTAssertEqual(daily.songs.map(\.song.videoId), ["today"])
        XCTAssertEqual(daily.totalMs, 120_000)
        XCTAssertEqual(daily.totalPlays, 1)
        XCTAssertEqual(daily.activeDaysCount, 1)
    }

    func testStreaksCrossMonthAndYearBoundariesWithoutBreaking() throws {
        var cal = replayUTCCalendar()
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let activeDays: Set<String> = [
            "2025-12-20", "2025-12-21",
            "2025-12-30", "2025-12-31", "2026-01-01", "2026-01-02",
        ]
        let jan2 = replayUTCDate(2026, 1, 2, 18)
        let streaksOnJan2 = ReplayStreakCalculator.streaks(activeDayKeys: activeDays, today: jan2, calendar: cal)
        XCTAssertEqual(streaksOnJan2.current, 4)
        XCTAssertEqual(streaksOnJan2.longest, 4)

        let jan3 = replayUTCDate(2026, 1, 3, 9)
        let streaksMorningJan3 = ReplayStreakCalculator.streaks(activeDayKeys: activeDays, today: jan3, calendar: cal)
        XCTAssertEqual(streaksMorningJan3.current, 4, "Streak stays alive through yesterday until today ends")

        let jan5 = replayUTCDate(2026, 1, 5, 9)
        let broken = ReplayStreakCalculator.streaks(activeDayKeys: activeDays, today: jan5, calendar: cal)
        XCTAssertEqual(broken.current, 0)
        XCTAssertEqual(broken.longest, 4)
    }

    func testMostReplayedTracksHighestPlayCountAndDailySeries() throws {
        let stats = try makeStats()
        let d1 = replayUTCDate(2026, 8, 12, 10)
        let d2 = replayUTCDate(2026, 8, 13, 15)
        let d3 = replayUTCDate(2026, 8, 14, 18)

        // Long ambient track with 1 play vs short loop with 4 plays
        stats.record(replaySong("long", title: "Symphony"), playedMs: 600_000, countsAsPlay: true, at: d1)
        stats.record(replaySong("loop", title: "Hook Loop"), playedMs: 60_000, countsAsPlay: true, at: d2)
        stats.record(replaySong("loop", title: "Hook Loop"), playedMs: 60_000, countsAsPlay: true, at: d2)
        stats.record(replaySong("loop", title: "Hook Loop"), playedMs: 60_000, countsAsPlay: true, at: d3)
        stats.record(replaySong("loop", title: "Hook Loop"), playedMs: 60_000, countsAsPlay: true, at: d3)

        let summary = stats.summary(for: .thisYear, today: d3)
        XCTAssertEqual(summary.mostReplayed?.song.videoId, "loop")
        XCTAssertEqual(summary.mostReplayed?.plays, 4)
        XCTAssertEqual(summary.activeDaysCount, 3)
        XCTAssertEqual(summary.currentStreakDays, 3)
        XCTAssertEqual(summary.dailyTotals.map(\.date), ["2026-08-12", "2026-08-13", "2026-08-14"])
        XCTAssertEqual(summary.dailyAverageMs, 840_000 / 3)
    }

    func testClearAllWipesStoredBucketsAndResetsSummaries() throws {
        let stats = try makeStats()
        let today = replayUTCDate(2026, 8, 14, 12)
        stats.record(replaySong("a"), playedMs: 120_000, countsAsPlay: true, at: today)
        XCTAssertFalse(stats.summary(for: .allTime, today: today).isEmpty)

        stats.clearAll()
        let cleared = stats.summary(for: .allTime, today: today)
        XCTAssertTrue(cleared.isEmpty)
        XCTAssertEqual(stats.months(), [])
        XCTAssertEqual(cleared.currentStreakDays, 0)
    }
}
