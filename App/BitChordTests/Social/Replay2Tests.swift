import BitChordCore
import Replay
import SwiftUI
import XCTest
@testable import BitChord

@MainActor
final class Replay2Tests: XCTestCase {
    func testReplayObserverSkipsRecordingWhenPrivacyTogglePaused() async throws {
        var nowMs: Int64 = 1_700_000_000_000
        let dir = FileManager.default.temporaryDirectory.appending(path: "replay2-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        let facts = ReplayArtistFacts(store: JSONFileStore(directory: dir))
        let stats = ReplayListeningStats(store: JSONFileStore(directory: dir), facts: facts, now: {
            Date(timeIntervalSince1970: Double(nowMs) / 1000.0)
        })
        let recorder = ReplayListeningRecorder(sink: stats, nowMillis: { nowMs })
        var recordingEnabled = false
        let enrichment = ReplayEnrichment(
            stats: stats,
            facts: facts,
            spacing: .zero,
            trackLinks: { _ in throw URLError(.notConnectedToInternet) },
            searchArtist: { _ in nil },
            topTags: { _ in [] }
        )
        let observer = ReplayObserver(
            recorder: recorder,
            enrichment: enrichment,
            isEnabled: { recordingEnabled }
        )
        let song = Song(videoId: "privacy-1", title: "Private Song", artist: "Artist", durationText: "3:00")

        observer.playback(didStart: song, durationMs: 180_000, isPlaying: true, previous: nil, previousListened: false, previousPositionMs: 0)
        nowMs += 5_000
        observer.playback(progress: song, positionMs: 5_000, durationMs: 180_000, isPlaying: true)
        nowMs += 5_000
        observer.playback(progress: song, positionMs: 10_000, durationMs: 180_000, isPlaying: true)
        XCTAssertTrue(stats.summary(for: .allTime).isEmpty, "Paused history must record nothing")

        recordingEnabled = true
        observer.playback(didStart: song, durationMs: 180_000, isPlaying: true, previous: nil, previousListened: false, previousPositionMs: 0)
        nowMs += 5_000
        observer.playback(progress: song, positionMs: 5_000, durationMs: 180_000, isPlaying: true)
        XCTAssertEqual(stats.summary(for: .allTime).totalMs, 5_000)
    }

    func testReplay2PageRendersTodayPeriodStreaksChartsAndPausedBanner() {
        let app = makeSocialApp()
        app.settings.replayRecordingEnabled = false
        var summary = SocialSamples.summary(period: .today)
        summary.currentStreakDays = 5
        summary.longestStreakDays = 9
        summary.activeDaysCount = 12
        summary.dailyAverageMs = 1_800_000
        summary.dailyTotals = [
            ReplayDayTotal(date: "2026-08-12", ms: 1_200_000),
            ReplayDayTotal(date: "2026-08-13", ms: 2_400_000),
            ReplayDayTotal(date: "2026-08-14", ms: 1_900_000),
        ]
        summary.mostReplayed = summary.songs.first

        let source = FixedReplaySource(summaries: [.today: summary, .thisYear: summary])
        let lightHost = hostSocial(
            NavigationStack { ReplayPage(source: source, period: .today) }.socialEnvironment(app)
                .environment(\.colorScheme, .light)
        )
        assertSocialRendered(lightHost)

        let rtlHost = hostSocial(
            NavigationStack { ReplayPage(source: source, period: .today) }.socialEnvironment(app)
                .environment(\.colorScheme, .dark)
                .environment(\.layoutDirection, .rightToLeft)
        )
        assertSocialRendered(rtlHost)
    }
}
