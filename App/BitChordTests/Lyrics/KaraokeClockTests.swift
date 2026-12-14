import XCTest
@testable import BitChord

@MainActor
final class KaraokeClockTests: XCTestCase {
    func testSeekJumpsAndIgnoresTransientPreSeekEchoTicks() {
        var nowTime: CFTimeInterval = 10.0
        let clock = LyricFrameClock(positionMs: 30_000, isPlaying: true)
        clock.now = { nowTime }

        clock.seek(to: 29_200, isPlaying: true)
        XCTAssertEqual(clock.positionMs, 29_200)

        // Pre-seek buffered report arriving 50 ms later at old timestamp must not snap forward.
        nowTime = 10.05
        clock.report(positionMs: 30_050, isPlaying: true)
        XCTAssertEqual(clock.positionMs, 29_200)

        // Settled report near sought target takes cleanly after engine completes seek.
        nowTime = 10.20
        clock.report(positionMs: 29_360, isPlaying: true)
        XCTAssertEqual(clock.positionMs, 29_360)
    }

    func testPlaybackRateScalesFrameAdvance() {
        var nowTime: CFTimeInterval = 0
        let clock = LyricFrameClock(positionMs: 10_000, isPlaying: true)
        clock.now = { nowTime }
        clock.playbackRate = 1.5
        clock.reset(positionMs: 10_000, isPlaying: true)

        nowTime = 0.2
        clock.advance()
        XCTAssertEqual(clock.positionMs, 10_300)
    }
}
