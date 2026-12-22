import BitChordCore
import Foundation
import XCTest
@testable import Replay

final class ReplayBuild32Tests: XCTestCase {

    func testMusicDNAEmptyAndRealCalculation() {
        let empty = ReplaySummary(period: .allTime, label: "All Time")
        let emptyDNA = MusicDNACalculator.calculate(from: empty)
        XCTAssertTrue(emptyDNA.isEmpty)
        XCTAssertEqual(emptyDNA.discoveryScore, 0)

        let tamil = Song(videoId: "t1", title: "காதல் ரோஜாவே", artist: "A. R. Rahman", albumName: "Roja (1992)")
        let chill = Song(videoId: "e1", title: "Soft Lofi Chill", artist: "Chillhop", albumName: "Night Study 2022")
        var hours = Array(repeating: Int64(0), count: 24)
        hours[23] = 600_000
        let summary = ReplaySummary(
            period: .allTime,
            label: "All Time",
            totalMs: 600_000,
            totalPlays: 4,
            songs: [
                ReplayRankedSong(song: tamil, ms: 400_000, plays: 3),
                ReplayRankedSong(song: chill, ms: 200_000, plays: 1),
            ],
            artists: [ReplayRankedEntry(title: "A. R. Rahman", ms: 400_000, plays: 3)],
            genres: [ReplayRankedEntry(title: "Soundtrack", ms: 400_000, plays: 3)],
            hourOfDay: hours,
            distinctSongs: 2,
            distinctArtists: 2,
            distinctAlbums: 2
        )
        let dna = MusicDNACalculator.calculate(from: summary)
        XCTAssertFalse(dna.isEmpty)
        XCTAssertEqual(dna.topLanguages.first?.label, "Tamil")
        XCTAssertEqual(dna.discoveryScore, 0.5, accuracy: 0.001)
        XCTAssertEqual(dna.repeatScore, 0.5, accuracy: 0.001)
        XCTAssertEqual(dna.peakHour, 23)
        XCTAssertEqual(dna.personalityTitle, "Night Owl Audiophile")
    }

    func testRediscoverAndTimeMachineFilters() {
        let s1995 = Song(videoId: "y95", title: "Classic Track", artist: "Ilaiyaraaja", albumName: "Gold (1995)")
        let s2008 = Song(videoId: "y08", title: "Vaaranam Aayiram 2008", artist: "Harris Jayaraj", albumName: nil)
        let s2024 = Song(videoId: "y24", title: "New Single", artist: "Anirudh", albumName: "Hits 2024")
        let noYear = Song(videoId: "ny", title: "Unknown", artist: "Artist")

        XCTAssertEqual(RediscoverEngine.timeMachine(songs: [s1995, s2008, s2024, noYear], filter: .nineteenNineties).map(\.videoId), ["y95"])
        XCTAssertEqual(RediscoverEngine.timeMachine(songs: [s1995, s2008, s2024, noYear], filter: .twoThousands).map(\.videoId), ["y08"])
        XCTAssertEqual(RediscoverEngine.timeMachine(songs: [s1995, s2008, s2024, noYear], filter: .customYear(2024)).map(\.videoId), ["y24"])

        let allTime = ReplaySummary(period: .allTime, label: "All", totalMs: 500_000, totalPlays: 5, songs: [
            ReplayRankedSong(song: s2024, ms: 200_000, plays: 2),
            ReplayRankedSong(song: s1995, ms: 300_000, plays: 3),
        ])
        let thisMonth = ReplaySummary(period: .thisMonth, label: "Month", totalMs: 200_000, totalPlays: 2, songs: [
            ReplayRankedSong(song: s2024, ms: 200_000, plays: 2),
        ])
        let forgotten = RediscoverEngine.forgottenFavourites(allTime: allTime, thisMonth: thisMonth)
        XCTAssertEqual(forgotten.map(\.videoId), ["y95"])
    }
}
