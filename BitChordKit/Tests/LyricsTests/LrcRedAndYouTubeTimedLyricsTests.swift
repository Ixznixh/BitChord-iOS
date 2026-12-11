import BitChordCore
import XCTest
@testable import Lyrics

final class LrcRedAndYouTubeTimedLyricsTests: XCTestCase {

    func testLrcRedDocumentUrlValidatesAndUppercasesISRC() {
        XCTAssertEqual(LrcRedProvider.documentUrl(isrc: " usrc17607839 "), "https://lrc.red/s/USRC17607839.ttml")
        XCTAssertNil(LrcRedProvider.documentUrl(isrc: "not-an-isrc"))
        XCTAssertNil(LrcRedProvider.documentUrl(isrc: ""))
    }

    func testLrcRedBestFiltersVersionWordsArtistsAndDuration() {
        let hits = [
            LrcRedProvider.Hit(isrc: "GBUM71029601", title: "Bohemian Rhapsody (Operatic Section / 2011 A Cappella Mix)", artist: "Queen", duration: 354.0),
            LrcRedProvider.Hit(isrc: "GBUM71029602", title: "Bohemian Rhapsody (Live)", artist: "Queen", duration: 354.0),
            LrcRedProvider.Hit(isrc: "GBUM71029603", title: "Bohemian Rhapsody - 2011 Remaster", artist: "Queen", duration: 356.5),
            LrcRedProvider.Hit(isrc: "GBUM71029604", title: "Bohemian Rhapsody", artist: "Another Band", duration: 354.0),
        ]
        let matched = LrcRedProvider.best(hits: hits, title: "Bohemian Rhapsody", artist: "Queen", durationMs: 354_500)
        XCTAssertEqual(matched?.isrc, "GBUM71029603")
    }

    func testLrcRedBestDistinguishesLiveVersionFromStudio() {
        let hits = [
            LrcRedProvider.Hit(isrc: "USRC11111111", title: "Song", artist: "Artist", duration: 200.0),
            LrcRedProvider.Hit(isrc: "USRC22222222", title: "Song (Live)", artist: "Artist", duration: 200.0),
        ]
        let matched = LrcRedProvider.best(hits: hits, title: "Song (Live)", artist: "Artist", durationMs: 200_000)
        XCTAssertEqual(matched?.isrc, "USRC22222222")
    }

    func testYouTubeMusicTimedLyricsParsesTimedLyricsData() {
        let json = """
        {
          "contents": {
            "timedLyricsModel": {
              "lyricsData": {
                "timedLyricsData": [
                  {
                    "lyricLine": "First line",
                    "cueRange": { "startTimeMilliseconds": "1200", "endTimeMilliseconds": "3400" }
                  },
                  {
                    "lyricLine": "Second line",
                    "cueRange": { "startTimeMilliseconds": "4000", "endTimeMilliseconds": "6500" }
                  }
                ]
              }
            }
          }
        }
        """
        let lines = YouTubeMusicLyricsProvider.timedLines(inBrowse: LyricsJSON.parse(json))
        XCTAssertEqual(lines?.count, 2)
        XCTAssertEqual(lines?.first?.timeMs, 1_200)
        XCTAssertEqual(lines?.first?.text, "First line")
        XCTAssertEqual(lines?.first?.sungUntilMs, 3_400)
        XCTAssertEqual(lines?.last?.timeMs, 4_000)
    }

    func testYouTubeMusicProviderFallsBackFromTimedMobileToPlainWeb() async {
        struct StubClient: LyricsInnerTubeClient {
            let mobileData: Data
            let webData: Data

            func next(videoId: String) async throws -> Data {
                Data(#"{"contents":{"singleColumnMusicWatchNextResultsRenderer":{"tabbedRenderer":{"watchNextTabbedResultsRenderer":{"tabs":[{"tabRenderer":{"title":"Up next"}},{"tabRenderer":{"title":"Lyrics","endpoint":{"browseEndpoint":{"browseId":"MPLYt_test","params":"p1"}}}}]}}}}}"#.utf8)
            }

            func browse(browseId: String, params: String?) async throws -> Data { webData }
            func browseMobile(browseId: String, params: String?) async throws -> Data { mobileData }
            func transcript(videoId: String) async throws -> Data { Data() }
        }

        let timedClient = StubClient(
            mobileData: Data(#"{"timedLyricsData":[{"lyricLine":"Timed","cueRange":{"startTimeMilliseconds":"500","endTimeMilliseconds":"1500"}}]}"#.utf8),
            webData: Data(#"{"musicDescriptionShelfRenderer":{"description":{"runs":[{"text":"Plain"}]}}}"#.utf8)
        )
        let timed = await YouTubeMusicLyricsProvider(client: timedClient).lyrics(videoId: "dQw4w9WgXcQ")
        XCTAssertEqual(timed?.first?.timeMs, 500)
        XCTAssertEqual(timed?.first?.text, "Timed")

        let plainClient = StubClient(
            mobileData: Data("{}".utf8),
            webData: Data(#"{"musicDescriptionShelfRenderer":{"description":{"runs":[{"text":"Plain line"}]}}}"#.utf8)
        )
        let plain = await YouTubeMusicLyricsProvider(client: plainClient).lyrics(videoId: "dQw4w9WgXcQ")
        XCTAssertEqual(plain?.first?.timeMs, 0)
        XCTAssertEqual(plain?.first?.text, "Plain line")
    }
}
