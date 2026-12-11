import XCTest
@testable import Replay

final class ReplayThisWeekAndBestPartTests: XCTestCase {

    func testThisWeekCoversCrossMonthWeekAndFiltersDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        // Wednesday 2026-04-01 -> Monday is 2026-03-30 (crosses March -> April).
        let wednesday = calendar.date(from: DateComponents(year: 2026, month: 4, day: 1, hour: 12))!
        XCTAssertTrue(ReplayPeriod.thisWeek.covers(monthKey: "2026-03", today: wednesday, calendar: calendar))
        XCTAssertTrue(ReplayPeriod.thisWeek.covers(monthKey: "2026-04", today: wednesday, calendar: calendar))
        XCTAssertFalse(ReplayPeriod.thisWeek.covers(monthKey: "2026-02", today: wednesday, calendar: calendar))

        let marchDays = ReplayPeriod.thisWeek.allowedDays(in: "2026-03", today: wednesday, calendar: calendar)
        let aprilDays = ReplayPeriod.thisWeek.allowedDays(in: "2026-04", today: wednesday, calendar: calendar)
        XCTAssertEqual(marchDays, Set([30, 31]))
        XCTAssertEqual(aprilDays, Set([1]))
    }

    func testBestPartPrefersHeatmapPeakThenRepeatedChorusThenFallback() {
        let heatmap = ReplayHeatmap(segmentMs: 2_000, intensity: [0.9, 0.1, 0.2, 0.85, 0.3, 0.1])
        let fromMap = ReplayBestPart.start(durationMs: 120_000, heatmap: heatmap)
        XCTAssertEqual(fromMap.source, .heatmap)
        XCTAssertEqual(fromMap.startMs, 6_000)

        let cues = [
            ReplayLyricCue(timeMs: 2_000, text: "Verse line"),
            ReplayLyricCue(timeMs: 12_000, text: "Hold on tight"),
            ReplayLyricCue(timeMs: 25_000, text: "Bridge line"),
            ReplayLyricCue(timeMs: 40_000, text: "Hold on tight"),
        ]
        let fromLyrics = ReplayBestPart.start(durationMs: 120_000, heatmap: nil, lyrics: cues)
        XCTAssertEqual(fromLyrics.source, .lyrics)
        XCTAssertEqual(fromLyrics.startMs, 12_000)

        let fallback = ReplayBestPart.start(durationMs: 100_000)
        XCTAssertEqual(fallback.source, .fallback)
        XCTAssertEqual(fallback.startMs, 28_000)
    }
}
