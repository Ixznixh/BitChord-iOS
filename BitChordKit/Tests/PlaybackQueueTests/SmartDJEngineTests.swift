import BitChordCore
import PlaybackQueue
import XCTest

final class SmartDJEngineTests: XCTestCase {
    private struct StubCatalog: SmartDJCatalogSource {
        var radioBySeed: [String: [Song]] = [:]
        var searchByQuery: [String: [Song]] = [:]

        func radioTracks(for seedVideoId: String) async throws -> [Song] {
            radioBySeed[seedVideoId] ?? []
        }

        func searchTracks(query: String) async throws -> [Song] {
            searchByQuery.first { query.localizedCaseInsensitiveContains($0.key) }?.value ?? []
        }
    }

    private func song(_ id: String, title: String? = nil, artist: String = "Artist") -> Song {
        Song(videoId: id, title: title ?? "Song \(id)", artist: artist, durationText: "3:20")
    }

    func testTimeSlotCoversFull24HourCycle() {
        XCTAssertEqual(SmartDJTimeSlot.from(hour: 8), .morning)
        XCTAssertEqual(SmartDJTimeSlot.from(hour: 14), .afternoon)
        XCTAssertEqual(SmartDJTimeSlot.from(hour: 19), .evening)
        XCTAssertEqual(SmartDJTimeSlot.from(hour: 23), .lateNight)
        XCTAssertEqual(SmartDJTimeSlot.from(hour: 2), .lateNight)
    }

    func testMixDeduplicatesSameRecordingBalancesDiscoveryAndRespectsSkipsAndLikes() async {
        let suite = "smartdj.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let store = SmartDJFeedbackStore(defaults: defaults)

        let skipped = song("skip-1", title: "Skipped One", artist: "Skip Artist")
        let liked = song("like-1", title: "Favorite Anthem", artist: "Fav Artist")
        let duplicateVideo = song("dup-1", title: "Favorite Anthem | Official Video", artist: "Fav Artist")
        let disliked = song("bad-1", title: "Disliked Song", artist: "Other")
        let fresh1 = song("new-1", title: "Fresh Sunset", artist: "New Band A")
        let fresh2 = song("new-2", title: "NightHorizon", artist: "New Band B")

        store.recordEarlySkip(skipped)
        store.recordLike(liked)

        let catalog = StubCatalog(
            radioBySeed: ["like-1": [duplicateVideo, disliked, fresh1]],
            searchByQuery: ["focus": [fresh2]]
        )
        let context = SmartDJSeedContext(
            familiarSongs: [skipped, liked, disliked],
            favoriteArtists: ["Fav Artist"],
            favoriteGenres: ["Electronic"],
            likedVideoIds: ["like-1"],
            dislikedVideoIds: ["bad-1"],
            hourOfDay: 14,
            personalizationEnabled: true
        )

        let mix = await SmartDJSessionBuilder.buildMix(
            mood: .focus,
            context: context,
            feedback: store,
            catalog: catalog,
            limit: 10
        )

        let ids = mix.tracks.map(\.videoId)
        XCTAssertFalse(ids.contains("skip-1"), "Early-skipped song should enter temporary cooldown")
        XCTAssertFalse(ids.contains("bad-1"), "Disliked song must be excluded")
        XCTAssertFalse(ids.contains("dup-1"), "Alternate video cut of an already-included recording must be deduped")
        XCTAssertTrue(ids.contains("like-1"))
        XCTAssertTrue(ids.contains("new-1"))
        XCTAssertTrue(ids.contains("new-2"))
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertGreaterThan(mix.familiarCount, 0)
        XCTAssertGreaterThan(mix.discoveryCount, 0)
    }

    func testDisabledPersonalizationAvoidsPersonalHistorySeeds() async {
        let suite = "smartdj.privacy.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let store = SmartDJFeedbackStore(defaults: defaults)
        let privateSong = song("private-1", title: "Private Habit", artist: "Private Artist")
        let genericSong = song("gen-1", title: "Ambient Flow", artist: "Focus Collective")

        let catalog = StubCatalog(
            radioBySeed: ["private-1": [song("leaked-1")]],
            searchByQuery: ["instrumental focus": [genericSong]]
        )
        let context = SmartDJSeedContext(
            familiarSongs: [privateSong],
            favoriteArtists: ["Private Artist"],
            favoriteGenres: ["Private Genre"],
            likedVideoIds: ["private-1"],
            hourOfDay: 10,
            personalizationEnabled: false
        )

        let queries = SmartDJSessionBuilder.discoveryQueries(mood: .focus, timeSlot: .morning, context: context)
        XCTAssertFalse(queries.joined(separator: " ").contains("Private Artist"))
        XCTAssertFalse(queries.joined(separator: " ").contains("Private Genre"))

        let mix = await SmartDJSessionBuilder.buildMix(
            mood: .focus,
            context: context,
            feedback: store,
            catalog: catalog,
            limit: 8
        )
        XCTAssertFalse(mix.personalized)
        XCTAssertFalse(mix.tracks.map(\.videoId).contains("private-1"))
        XCTAssertTrue(mix.tracks.map(\.videoId).contains("gen-1"))
    }
}
