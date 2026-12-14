import BitChordCore
import XCTest
@testable import BitChord

#if canImport(ActivityKit)
import ActivityKit
#endif

@MainActor
final class LiveActivityTests: XCTestCase {
    func testNormalPlaybackTicksDoNotTriggerRedundantLiveActivityUpdates() {
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let first = NowPlayingActivityModel.ContentSnapshot(
            videoId: "track-1",
            title: "Night Drive",
            artist: "BitChord Artist",
            isPlaying: true,
            isLiked: false,
            isAutomixing: false,
            statusBadge: nil,
            positionMs: 10_000,
            durationMs: 180_000,
            artworkFileName: "now_playing_artwork.jpg",
            accent: .fallback,
            updatedAt: baseDate
        )
        var steadyTick = first
        steadyTick.positionMs = 15_000
        steadyTick.updatedAt = baseDate.addingTimeInterval(5)

        XCTAssertFalse(
            NowPlayingActivityModel.needsUpdate(previous: first, next: steadyTick),
            "Continuous 5s progress updates within drift threshold should rely on native SpringBoard timers"
        )
    }

    func testSeekPlayPauseLikeAndTrackSwitchTriggerImmediateLiveActivityUpdates() {
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let first = NowPlayingActivityModel.ContentSnapshot(
            videoId: "track-1",
            title: "Night Drive",
            artist: "BitChord Artist",
            isPlaying: true,
            isLiked: false,
            isAutomixing: false,
            statusBadge: nil,
            positionMs: 10_000,
            durationMs: 180_000,
            artworkFileName: "now_playing_artwork.jpg",
            accent: .fallback,
            updatedAt: baseDate
        )

        var seeked = first
        seeked.positionMs = 60_000
        seeked.updatedAt = baseDate.addingTimeInterval(1)
        XCTAssertTrue(NowPlayingActivityModel.needsUpdate(previous: first, next: seeked))

        var paused = first
        paused.isPlaying = false
        paused.updatedAt = baseDate.addingTimeInterval(1)
        XCTAssertTrue(NowPlayingActivityModel.needsUpdate(previous: first, next: paused))

        var liked = first
        liked.isLiked = true
        XCTAssertTrue(NowPlayingActivityModel.needsUpdate(previous: first, next: liked))

        var switched = first
        switched.videoId = "track-2"
        XCTAssertTrue(NowPlayingActivityModel.needsUpdate(previous: first, next: switched))
    }

    func testTimerRangeAndProgressFractionFollowPlaybackAndPauseStates() {
        let anchor = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertNil(
            NowPlayingActivityModel.timerRange(positionMs: 30_000, durationMs: 120_000, isPlaying: false, updatedAt: anchor)
        )
        XCTAssertNil(
            NowPlayingActivityModel.timerRange(positionMs: 0, durationMs: 0, isPlaying: true, updatedAt: anchor)
        )

        let range = NowPlayingActivityModel.timerRange(
            positionMs: 30_000,
            durationMs: 120_000,
            isPlaying: true,
            updatedAt: anchor
        )
        XCTAssertNotNil(range)
        if let range {
            XCTAssertEqual(range.lowerBound.timeIntervalSince1970, anchor.timeIntervalSince1970 - 30, accuracy: 0.01)
            XCTAssertEqual(range.upperBound.timeIntervalSince1970, anchor.timeIntervalSince1970 + 90, accuracy: 0.01)
        }

        XCTAssertEqual(
            NowPlayingActivityModel.progressFraction(
                positionMs: 30_000,
                durationMs: 120_000,
                isPlaying: false,
                updatedAt: anchor,
                at: anchor.addingTimeInterval(20)
            ),
            0.25,
            accuracy: 0.001
        )
        XCTAssertEqual(
            NowPlayingActivityModel.progressFraction(
                positionMs: 30_000,
                durationMs: 120_000,
                isPlaying: true,
                updatedAt: anchor,
                at: anchor.addingTimeInterval(30)
            ),
            0.50,
            accuracy: 0.001
        )
    }

    func testAccentLiftMaintainsVisibilityForDarkPalettes() {
        let darkPalette = WidgetPaletteColors(
            primaryRed: 0.06,
            primaryGreen: 0.07,
            primaryBlue: 0.14,
            secondaryRed: 0.03,
            secondaryGreen: 0.03,
            secondaryBlue: 0.06
        )
        let lifted = NowPlayingActivityModel.accentRGB(from: darkPalette)
        let luminance = 0.2126 * lifted.red + 0.7152 * lifted.green + 0.0722 * lifted.blue
        XCTAssertGreaterThan(luminance, 0.20)
        XCTAssertEqual(NowPlayingActivityModel.accentRGB(from: nil), .fallback)
    }

    func testControllerPublishesThrottlesAndEndsAlongsidePlayerLifecycle() throws {
        let harness = PlayerHarness(test: self)
        let song = Song(videoId: "la-1", title: "Live Track", artist: "Tester", durationText: "3:00")
        let controller = LiveActivityController(player: harness.player)

        var pushes: [(NowPlayingActivityModel.ContentSnapshot, Bool)] = []
        var endCount = 0
        controller.onPublishForTesting = { snapshot, starting in
            pushes.append((snapshot, starting))
        }
        controller.onEndForTesting = {
            endCount += 1
        }

        controller.playback(didStart: song, durationMs: 180_000, isPlaying: true, previous: nil, previousListened: false, previousPositionMs: 0)
        XCTAssertEqual(pushes.count, 1)
        XCTAssertEqual(pushes.first?.1, true)

        controller.playback(progress: song, positionMs: 1_000, durationMs: 180_000, isPlaying: true)
        XCTAssertEqual(pushes.count, 1, "Minor tick immediately after start must be suppressed")

        controller.playback(didChangeLike: .like, song: song)
        XCTAssertEqual(pushes.count, 2)
        XCTAssertEqual(pushes.last?.0.isLiked, true)

        controller.playbackDidStop()
        XCTAssertEqual(endCount, 1)
        XCTAssertNil(controller.lastPushed)
    }

    #if canImport(ActivityKit)
    func testActivityContentStatePreservesSnapshotFields() {
        let snapshot = NowPlayingActivityModel.ContentSnapshot(
            videoId: "v1",
            title: "Song",
            artist: "Artist",
            isPlaying: true,
            isLiked: true,
            isAutomixing: true,
            statusBadge: "AutoMix",
            positionMs: 12_000,
            durationMs: 240_000,
            artworkFileName: "now_playing_artwork.jpg",
            accent: NowPlayingActivityModel.RGB(red: 0.4, green: 0.7, blue: 0.9),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let state = NowPlayingActivityAttributes.ContentState(from: snapshot)
        XCTAssertEqual(state.videoId, "v1")
        XCTAssertTrue(state.isPlaying)
        XCTAssertTrue(state.isLiked)
        XCTAssertTrue(state.isAutomixing)
        XCTAssertEqual(state.statusBadge, "AutoMix")
        XCTAssertEqual(state.artworkFileName, "now_playing_artwork.jpg")
    }
    #endif
}
