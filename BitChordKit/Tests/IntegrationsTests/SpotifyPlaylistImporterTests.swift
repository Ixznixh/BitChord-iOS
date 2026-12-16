import XCTest
@testable import Integrations

final class SpotifyPlaylistImporterTests: XCTestCase {

    func testParsesPlaylistIDFromWebAndURILinks() {
        XCTAssertEqual(
            SpotifyPlaylistImporter.parsePlaylistID(from: "https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=abc123"),
            "37i9dQZF1DXcBWIGoYBM5M"
        )
        XCTAssertEqual(
            SpotifyPlaylistImporter.parsePlaylistID(from: "spotify:playlist:37i9dQZF1DXcBWIGoYBM5M"),
            "37i9dQZF1DXcBWIGoYBM5M"
        )
        XCTAssertNil(SpotifyPlaylistImporter.parsePlaylistID(from: "https://example.com/playlist/123"))
        XCTAssertNil(SpotifyPlaylistImporter.parsePlaylistID(from: "not a link"))
        XCTAssertNil(SpotifyPlaylistImporter.parsePlaylistID(from: "https://open.spotify.com.evil.example/playlist/123"))
        XCTAssertNil(SpotifyPlaylistImporter.parsePlaylistID(from: "http://open.spotify.com/playlist/123"))
    }

    func testParsesEmbedHTMLNextDataTracks() throws {
        let html = """
        <html><head><script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"state":{"data":{"entity":{"name":"Late Night Drive","trackList":[{"title":"Midnight City","subtitle":"M83"},{"title":"Nightcall","subtitle":"Kavinsky"}]}}}}}}</script></head></html>
        """
        let playlist = try SpotifyPlaylistImporter.parseEmbedHTML(html)
        XCTAssertEqual(playlist.name, "Late Night Drive")
        XCTAssertEqual(playlist.tracks.count, 2)
        XCTAssertEqual(playlist.tracks.first?.title, "Midnight City")
        XCTAssertEqual(playlist.tracks.first?.artist, "M83")
        XCTAssertEqual(playlist.tracks.first?.searchQuery, "Midnight City M83")
    }
}
