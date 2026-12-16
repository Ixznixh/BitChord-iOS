import BitChordCore
import Foundation
import XCTest
@testable import InnerTube

final class PlaylistSuggestionsTests: XCTestCase {
    private func song(_ id: String, _ title: String, artist: String = "Artist", video: Bool = false) -> Song {
        Song(videoId: id, title: title, artist: artist, isVideo: video)
    }

    func testNewestSeedAndBoundedDistinctCatalogueSeeds() {
        var random = SystemRandomNumberGenerator()
        let tracks = [
            song("aaaaaaaaaaa", "A"), song("bbbbbbbbbbb", "B"),
            song("ccccccccccc", "C"), song("ddddddddddd", "D"),
            song("local:file", "Local")
        ]
        let seeds = PlaylistSuggestions.seeds(tracks, using: &random)
        XCTAssertEqual(seeds.first?.videoId, "ddddddddddd")
        XCTAssertEqual(seeds.count, 3)
        XCTAssertEqual(Set(seeds.map(\.videoId)).count, 3)
    }

    func testInterleaveAndExcludeDuplicateRecordingAndVideos() {
        let playlist = [song("aaaaaaaaaaa", "Hello (feat. Friend)", artist: "Artist, Friend")]
        let stations = [
            [song("bbbbbbbbbbb", "Hello"), song("ccccccccccc", "Third"), song("vvvvvvvvvvv", "Video", video: true)],
            [song("ddddddddddd", "First"), song("eeeeeeeeeee", "Second"), song("fffffffffff", "First")]
        ]
        XCTAssertEqual(PlaylistSuggestions.merge(stations: stations, excluding: playlist).map(\.videoId),
                       ["ddddddddddd", "ccccccccccc", "eeeeeeeeeee"])
    }

    func testLimitAndEmpty() {
        let tracks = (0..<20).map { song(String(format: "%011d", $0), "Track \($0)") }
        XCTAssertEqual(PlaylistSuggestions.merge(stations: [tracks], excluding: []).count, 10)
        XCTAssertEqual(PlaylistSuggestions.merge(stations: [], excluding: []), [])
    }
}
