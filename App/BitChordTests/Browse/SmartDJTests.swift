import BitChordCore
import PlaybackQueue
import SwiftUI
import XCTest
@testable import BitChord

@MainActor
final class SmartDJTests: XCTestCase {
    private struct StubCatalog: SmartDJCatalogSource {
        var tracks: [Song]
        func radioTracks(for seedVideoId: String) async throws -> [Song] { tracks }
        func searchTracks(query: String) async throws -> [Song] { tracks }
    }

    func testSmartDJCoordinatorBuildsMixStartsQueueAndUpdatesFeedbackOnSkips() async {
        let app = makeBrowseTestApp()
        let homeSeed = Song(videoId: "dj-seed-1", title: "Midnight Pulse", artist: "Artist A", durationText: "3:15")
        let discoveryTrack = Song(videoId: "dj-disc-1", title: "Daybreak", artist: "Artist B", durationText: "3:40")

        app.smartDJ.catalogOverride = StubCatalog(tracks: [discoveryTrack])
        app.likeState.set(.like, for: homeSeed.videoId)

        await app.smartDJ.startSession(mood: .chill, homeSongs: [homeSeed])

        XCTAssertNotNil(app.smartDJ.lastMix)
        XCTAssertEqual(app.smartDJ.selectedMood, .chill)
        XCTAssertGreaterThanOrEqual(app.smartDJ.lastMix?.tracks.count ?? 0, 1)
        XCTAssertTrue(app.player.queueState.tracks.map(\.videoId).contains(homeSeed.videoId))

        let observer = SmartDJFeedbackObserver(
            feedback: app.smartDJFeedback,
            isEnabled: { app.settings.smartDjPersonalizationEnabled }
        )
        observer.playback(
            didStart: discoveryTrack,
            durationMs: 220_000,
            isPlaying: true,
            previous: homeSeed,
            previousListened: false,
            previousPositionMs: 4_000
        )
        XCTAssertTrue(app.smartDJFeedback.isTemporarilySuppressed(homeSeed))

        app.smartDJ.resetPersonalization()
        XCTAssertFalse(app.smartDJFeedback.isTemporarilySuppressed(homeSeed))
        XCTAssertNil(app.smartDJ.lastMix)
    }

    func testSmartDJShelfRendersCleanlyWithAndWithoutPersonalization() async {
        let app = makeBrowseTestApp()
        let shelf = SmartDJShelf(homeSongs: [
            Song(videoId: "s1", title: "Sample", artist: "Artist", durationText: "3:00"),
        ])
        _ = await host(shelf, app: app, colorScheme: .dark)

        app.settings.smartDjPersonalizationEnabled = false
        _ = await host(
            shelf.environment(\.accessibilityReduceTransparency, true),
            app: app,
            colorScheme: .light
        )
    }
}
