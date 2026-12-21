import XCTest
import BitChordCore
@testable import PlaybackQueue

/// Regression tests for Smart DJ v2 (Build 27), including explicit guards against the Build 25
/// playback metadata overwrite, stale request races, destructive skip loops, and offline issues.
@MainActor
final class SmartDJV2Tests: XCTestCase {

    private func makeController(autoplay: Bool = false, radio: FakeRadioSource) -> (PlaybackQueueController, AppSettings) {
        let settings = makeSettings(autoplay: autoplay)
        let controller = PlaybackQueueController(settings: settings, radioSource: radio)
        controller.autoplayEmptyRefreshDelay = .milliseconds(10)
        return (controller, settings)
    }

    private func waitUntil(_ timeout: Duration = .seconds(2), _ predicate: () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(15))
        }
        return predicate()
    }

    func testNormalPlaybackUnaffectedWhenSmartDJDisabled() async {
        let radio = FakeRadioSource()
        radio.setStation("s1", station("r", count: 6))
        let (queue, settings) = makeController(autoplay: false, radio: radio)
        var announcements: [String?] = []
        queue.onSmartDJAnnouncement = { announcements.append($0) }

        queue.playSongs([testSong("s1")], startIndex: 0)
        try? await Task.sleep(for: .milliseconds(80))

        XCTAssertFalse(queue.smartDJEnabled)
        XCTAssertFalse(settings.autoplay)
        XCTAssertEqual(queue.state.songs.map(\.videoId), ["s1"])
        XCTAssertTrue(radio.requests.isEmpty)
        XCTAssertTrue(announcements.isEmpty)
    }

    func testSmartDJPreservesOriginalSongIDsAndRoutingMetadata() async throws {
        let radio = FakeRadioSource()
        let candidate = Song(videoId: "yt-rec-1", title: "Nenjukkul Peidhidum", artist: "Harris Jayaraj")
        radio.setStation("seed-1", [candidate])

        var seed = Song(videoId: "seed-1", title: "Vaseegara", artist: "Harris Jayaraj")
        seed.radioName = "Tamil Classics"
        seed.playbackSource = "Tamil Classics"
        seed.playbackSourceType = .sharedLink
        seed.playbackSourceId = "playlist-42"

        let selection = SmartDJSelection(vibe: .mix, history: [seed])
        let loaded = try await AutoplayLoader(source: radio).loadTracks(existing: [seed], seedSong: seed, smartDJ: selection)

        XCTAssertEqual(loaded.count, 1)
        let first = try XCTUnwrap(loaded.first)
        XCTAssertEqual(first.videoId, "yt-rec-1")
        XCTAssertEqual(first.title, "Nenjukkul Peidhidum")
        XCTAssertEqual(first.artist, "Harris Jayaraj")
        XCTAssertEqual(first.radioName, "Tamil Classics")
        XCTAssertEqual(first.playbackSource, "Tamil Classics")
        XCTAssertEqual(first.playbackSourceType, .sharedLink)
        XCTAssertEqual(first.playbackSourceId, "playlist-42")
        XCTAssertEqual(first.queueTier, .autoplay)
    }

    func testEnablePreservesCurrentSongAndManualQueue() async {
        let radio = FakeRadioSource()
        radio.setStation("cur", station("dj", count: 12))
        let (queue, settings) = makeController(autoplay: false, radio: radio)
        var announcements: [String?] = []
        queue.onSmartDJAnnouncement = { announcements.append($0) }

        queue.playSongs([testSong("cur"), testSong("album")], startIndex: 0)
        queue.playNext(testSong("manual"))
        let originalEntryId = queue.state.currentSong?.queueEntryId

        queue.setSmartDJEnabled(true, history: [testSong("cur")])
        let loaded = await waitUntil { queue.state.upcoming.filter(\.fromAutoplay).count == 10 }
        XCTAssertTrue(loaded)

        XCTAssertTrue(queue.smartDJEnabled)
        XCTAssertTrue(queue.smartDJVoiceEnabled)
        XCTAssertFalse(settings.autoplay, "Smart DJ must not mutate the user's normal AutoPlay setting")
        XCTAssertEqual(queue.state.currentSong?.queueEntryId, originalEntryId)
        XCTAssertEqual(Array(queue.state.upcomingIds.prefix(2)), ["manual", "album"])
        XCTAssertEqual(announcements.count, 1)
        XCTAssertNotNil(announcements.first ?? nil)
    }

    func testRepeatedToggleResetsStateAndCancelsCommentary() async {
        let radio = FakeRadioSource()
        radio.setStation("s1", station("dj", count: 6))
        let (queue, _) = makeController(autoplay: false, radio: radio)
        var events: [String?] = []
        queue.onSmartDJAnnouncement = { events.append($0) }

        queue.playSongs([testSong("s1")], startIndex: 0)

        for _ in 0..<3 {
            queue.setSmartDJEnabled(true, history: [testSong("s1")])
            XCTAssertTrue(queue.smartDJEnabled)
            queue.setSmartDJEnabled(false)
            XCTAssertFalse(queue.smartDJEnabled)
            XCTAssertNil(events.last ?? "unexpected")
            XCTAssertEqual(queue.state.upcoming.filter(\.fromAutoplay).count, 0)
        }
    }

    func testInvalidDislikedAndDeviceFileRecommendationsFilteredOut() {
        let liked = Song(videoId: "liked", title: "Fav", artist: "Artist A")
        let disliked = Song(videoId: "bad", title: "Nope", artist: "Artist B")
        let blankID = Song(videoId: "   ", title: "Broken", artist: "Artist C")
        let localFile = Song(videoId: "file:///var/mobile/song.m4a", title: "Local", artist: "Artist D")
        let skipped = Song(videoId: "skip1", title: "Skipped", artist: "Artist S")
        let fresh = Song(videoId: "fresh", title: "New Song", artist: "Artist N")

        let selection = SmartDJSelection(
            vibe: .mix,
            history: [liked],
            ratings: ["liked": .like, "bad": .dislike],
            skipped: [skipped]
        )

        let ranked = selection.rank([blankID, disliked, localFile, skipped, fresh, liked])
        XCTAssertEqual(ranked.map(\.videoId), ["liked", "fresh"])
    }

    func testLanguagePreferenceBoostsTamilAndEnglishMixes() {
        let tamilHistory = Song(videoId: "th", title: "காதல் ரோஜாவே", artist: "A. R. Rahman")
        let englishTrack = Song(videoId: "en1", title: "Starboy", artist: "The Weeknd")
        let tamilTrack = Song(videoId: "ta1", title: "முன்பே வா", artist: "Shreya Ghoshal")
        let cjkTrack = Song(videoId: "cj1", title: "夜に駆ける", artist: "YOASOBI")

        let selection = SmartDJSelection(vibe: .discovery, history: [tamilHistory])
        let ranked = selection.rank([cjkTrack, englishTrack, tamilTrack])
        XCTAssertEqual(ranked.first?.videoId, "ta1")
        XCTAssertEqual(SmartDJLanguageHint.detect(in: tamilTrack.title).speechLanguage, "ta-IN")
        XCTAssertEqual(SmartDJLanguageHint.detect(in: englishTrack.title).speechLanguage, "en-IN")
    }

    func testFailingRadioDoesNotSkipOrLoopInfinitely() async {
        let radio = FakeRadioSource()
        radio.setFailure("cur")
        let (queue, _) = makeController(autoplay: false, radio: radio)
        var changes = 0
        queue.onCurrentItemChange = { _ in changes += 1 }

        queue.playSongs([testSong("cur")], startIndex: 0)
        changes = 0

        queue.setSmartDJEnabled(true, history: [testSong("cur")])
        try? await Task.sleep(for: .milliseconds(120))

        XCTAssertEqual(queue.state.currentSong?.videoId, "cur")
        XCTAssertEqual(changes, 0, "Failed recommendations must never trigger automatic skipping")
        XCTAssertLessThanOrEqual(radio.requests.count, AutoplayPolicy.maxEmptyRefreshes + 1)
    }

    func testQuickSkipsDoNotTearDownQueueSynchronously() async {
        let radio = FakeRadioSource()
        radio.setStation("s1", [
            Song(videoId: "dj1", title: "One", artist: "Artist 1"),
            Song(videoId: "dj2", title: "Two", artist: "Artist 2"),
            Song(videoId: "dj3", title: "Three", artist: "Artist 3"),
            Song(videoId: "dj4", title: "Four", artist: "Artist 4"),
        ])
        let (queue, _) = makeController(autoplay: false, radio: radio)
        queue.playSongs([testSong("s1")], startIndex: 0)
        queue.setSmartDJEnabled(true, history: [testSong("s1")])
        let loaded = await waitUntil { queue.state.upcoming.filter(\.fromAutoplay).count == 4 }
        XCTAssertTrue(loaded)

        XCTAssertEqual(queue.skipToNext(), .done)
        XCTAssertEqual(queue.state.currentSong?.videoId, "dj1")
        XCTAssertEqual(queue.skipToNext(), .done)
        XCTAssertEqual(queue.state.currentSong?.videoId, "dj2")
        XCTAssertEqual(queue.skipToNext(), .done)
        XCTAssertEqual(queue.state.currentSong?.videoId, "dj3", "Skipping twice must not destroy upcoming tracks synchronously")
    }

    func testOfflineLocalTrackStaysIdleWithoutRadioRequest() async {
        let radio = FakeRadioSource()
        let (queue, _) = makeController(autoplay: false, radio: radio)
        let local = Song(videoId: "file:///var/mobile/offline.m4a", title: "Offline Track", artist: "Local Artist")

        queue.playSongs([local], startIndex: 0)
        queue.setSmartDJEnabled(true, history: [local])
        try? await Task.sleep(for: .milliseconds(80))

        XCTAssertEqual(queue.state.currentSong?.videoId, local.videoId)
        XCTAssertTrue(radio.requests.isEmpty)
    }

    func testStaleRecommendationRequestIsIgnoredAfterDisable() async {
        final class DelayedRadio: AutoplayRadioSource, @unchecked Sendable {
            func radio(seedVideoId: String) async throws -> [Song] {
                try await Task.sleep(for: .milliseconds(150))
                return [Song(videoId: "late", title: "Late", artist: "Artist")]
            }
        }
        let settings = makeSettings(autoplay: false)
        let queue = PlaybackQueueController(settings: settings, radioSource: DelayedRadio())
        queue.playSongs([testSong("s1")], startIndex: 0)

        queue.setSmartDJEnabled(true, history: [testSong("s1")])
        queue.setSmartDJEnabled(false)
        try? await Task.sleep(for: .milliseconds(250))

        XCTAssertEqual(queue.state.songs.map(\.videoId), ["s1"])
    }

    func testEnteringPartyDisablesSmartDJAndCancelsCommentary() {
        let radio = FakeRadioSource()
        let (queue, _) = makeController(autoplay: false, radio: radio)
        var events: [String?] = []
        queue.onSmartDJAnnouncement = { events.append($0) }

        queue.playSongs([testSong("s1")], startIndex: 0)
        queue.setSmartDJEnabled(true, history: [testSong("s1")])
        XCTAssertTrue(queue.smartDJEnabled)

        queue.party = AutoplayPartyContext(code: "ABCD", yourMemberId: "me", members: [.init(memberId: "me", isHost: true)])
        XCTAssertFalse(queue.smartDJEnabled)
        XCTAssertNil(events.last ?? "unexpected")
    }

    func testCommentaryAvoidsBlankArtistOrTitle() {
        XCTAssertNil(SmartDJCommentary.introducing(song: Song(videoId: "x", title: "  ", artist: "  "), isSetStart: true))
        XCTAssertEqual(
            SmartDJCommentary.introducing(song: Song(videoId: "x", title: "Track", artist: "Artist"), isSetStart: true),
            "Starting the set with Track by Artist."
        )
        XCTAssertEqual(
            SmartDJCommentary.introducing(song: Song(videoId: "x", title: "Track", artist: ""), isSetStart: false),
            "Continuing your mix with Track."
        )
    }

    func testAutoplay2MatchesMoodLanguageAndSpacesArtists() {
        let seed = Song(videoId: "seed", title: "Chill Lofi Night", artist: "Artist A")
        let sameArtistLofi = Song(videoId: "a1", title: "Soft Lofi Beats", artist: "Artist A")
        let freshLofi = Song(videoId: "b1", title: "Calm Acoustic Chill", artist: "Artist B")
        let freshLofi2 = Song(videoId: "c1", title: "Unplugged Lofi Mix", artist: "Artist C")
        let partyOther = Song(videoId: "d1", title: "Club Dance Remix", artist: "Artist D")

        let ranked = Autoplay2MixRanker.rank([partyOther, sameArtistLofi, freshLofi, freshLofi2], seed: seed)
        XCTAssertEqual(ranked.count, 4)
        XCTAssertEqual(ranked.last?.videoId, "d1", "Off-mood track should sit at the end")
        XCTAssertNotEqual(ranked.first?.artist, "Artist A", "Fresh matching artist leads before repeating seed artist")
    }
}
