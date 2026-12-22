import BitChordCore
import Foundation
import Playback
import PlaybackQueue
import XCTest
@testable import BitChord

@MainActor
final class Build32Tests: XCTestCase {

    func testPrivateListeningSessionEnableDisableAndExpiry() {
        var currentTime = Date(timeIntervalSince1970: 1_000_000)
        let session = PrivateListeningSession(now: { currentTime })

        XCTAssertFalse(session.isCurrentlyActive)
        session.enable(expiry: .thirtyMinutes)
        XCTAssertTrue(session.isCurrentlyActive)
        XCTAssertNotNil(session.remainingTimeFormatted)

        currentTime = currentTime.addingTimeInterval(31 * 60)
        XCTAssertFalse(session.isCurrentlyActive, "Expired private session must automatically disable itself")
        XCTAssertNil(session.remainingTimeFormatted)
    }

    func testSmartQueueRemainingDurationAndSuggestionsDedupe() {
        let s1 = Song(videoId: "q1", title: "Chill Track", artist: "Artist A", durationText: "3:00")
        let s2 = Song(videoId: "q2", title: "Second Song", artist: "Artist B", durationText: "4:00")
        let remaining = SmartQueueEngine.remainingDurationMs(songs: [s1, s2], currentIndex: 0, playheadMs: 60_000)
        XCTAssertEqual(remaining, 360_000)
        XCTAssertEqual(SmartQueueEngine.formatDuration(ms: remaining), "6 min")

        let cand1 = Song(videoId: "q1", title: "Duplicate", artist: "Artist A")
        let cand2 = Song(videoId: "q3", title: "Calm Acoustic Chill", artist: "Artist C")
        let cand3 = Song(videoId: "q4", title: "Lofi Rain", artist: "Artist D")
        let local = Song(videoId: "file:///local.m4a", title: "Local", artist: "Artist E")

        let suggestions = SmartQueueEngine.suggestNext(candidates: [cand1, local, cand2, cand3], seed: s1, existingQueue: [s1, s2], limit: 5)
        XCTAssertEqual(suggestions.map(\.videoId), ["q3", "q4"])
    }

    func testSmartDJ3MixesPersonalitiesAndDiscoveryRanking() {
        XCTAssertEqual(SmartDJMix.allCases.count, 14)
        XCTAssertEqual(SmartDJPersonality.allCases.count, 6)
        XCTAssertEqual(SmartDJPersonality.tamil.preferredSpeechLanguage, "ta-IN")
        XCTAssertEqual(SmartDJPersonality.tanglish.preferredSpeechLanguage, "en-IN")
        XCTAssertTrue(SmartDJPersonality.tanglish.introLine(mix: .tamilMelodies, song: nil).contains("machi"))

        XCTAssertTrue(SmartDJAnnouncementFrequency.everyTrack.shouldAnnounce(playedCountInSet: 2, isSetChange: false))
        XCTAssertTrue(SmartDJAnnouncementFrequency.setChangesOnly.shouldAnnounce(playedCountInSet: 1, isSetChange: true))
        XCTAssertFalse(SmartDJAnnouncementFrequency.setChangesOnly.shouldAnnounce(playedCountInSet: 4, isSetChange: false))
        XCTAssertFalse(SmartDJAnnouncementFrequency.off.shouldAnnounce(playedCountInSet: 1, isSetChange: true))

        let familiar = Song(videoId: "fam", title: "Familiar Melody", artist: "Artist A")
        let fresh = Song(videoId: "new", title: "Fresh Discovery", artist: "Artist B")
        let famOrder = SmartDJV3Ranker.rank(candidates: [fresh, familiar], mix: .mixedForYou, history: [familiar], ratings: [:], skipped: [], discoveryBalance: 0.0)
        XCTAssertEqual(famOrder.first?.videoId, "fam")
        let discOrder = SmartDJV3Ranker.rank(candidates: [familiar, fresh], mix: .mixedForYou, history: [familiar], ratings: [:], skipped: [], discoveryBalance: 1.0)
        XCTAssertEqual(discOrder.first?.videoId, "new")
    }

    func testSmartCrossfadePolicyRespectsBatteryAndRepeatOne() {
        XCTAssertEqual(SmartCrossfadePolicy.effectiveDurationSeconds(
            selectedSeconds: 6, autoEnabled: true, isRepeatOne: true, shouldConserveBattery: false, currentTitle: "A", nextTitle: "B"
        ), 0)
        XCTAssertEqual(SmartCrossfadePolicy.effectiveDurationSeconds(
            selectedSeconds: 6, autoEnabled: true, isRepeatOne: false, shouldConserveBattery: true, currentTitle: "A", nextTitle: "B"
        ), 0)
        XCTAssertEqual(SmartCrossfadePolicy.effectiveDurationSeconds(
            selectedSeconds: 0, autoEnabled: true, isRepeatOne: false, shouldConserveBattery: false, currentTitle: "Party Remix", nextTitle: "Dance Beat"
        ), 4)
        XCTAssertEqual(SmartCrossfadePolicy.effectiveDurationSeconds(
            selectedSeconds: 0, autoEnabled: true, isRepeatOne: false, shouldConserveBattery: false, currentTitle: "Lofi Chill", nextTitle: "Acoustic Rain"
        ), 8)
        XCTAssertEqual(SmartCrossfadePolicy.effectiveDurationSeconds(
            selectedSeconds: 10, autoEnabled: false, isRepeatOne: false, shouldConserveBattery: false, currentTitle: "Normal", nextTitle: "Song"
        ), 10)
    }
}
