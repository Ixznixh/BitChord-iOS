import BitChordCore
import UIKit
import XCTest
@testable import BitChord

@MainActor
final class SharingStudioTests: XCTestCase {
    private final class StubPasteboard: SnapchatPasteboardWriting {
        var items: [[String: Any]] = []
        func setItems(_ items: [[String: Any]], expirationDate: Date) -> Int {
            self.items = items
            return 1
        }
    }

    func testShareDeepLinkPrefersWatchURLForCatalogueAndAppSchemeForLocalTracks() {
        let catalogueSong = Song(videoId: "dQw4w9WgXcQ", title: "Track", artist: "Artist")
        XCTAssertEqual(ShareDeepLink.url(for: catalogueSong)?.absoluteString, "https://music.youtube.com/watch?v=dQw4w9WgXcQ")

        let localSong = Song(videoId: "local-1", title: "Local", artist: "Artist", localUri: "file:///tmp/track.m4a")
        XCTAssertEqual(ShareDeepLink.url(for: localSong)?.absoluteString, "bitchord://play?v=local-1")
    }

    func testInstagramStoriesConfigurationSanitizesUnexpandedBuildVariable() {
        XCTAssertNil(InstagramStoriesConfiguration.resolved(appIDOverride: "$(FACEBOOK_APP_ID)").appID)
        XCTAssertEqual(InstagramStoriesConfiguration.resolved(appIDOverride: " 1234567890 ").appID, "1234567890")
    }

    func testInstagramStoriesSharerPreparesPasteboardAndHandlesErrorsCleanly() async throws {
        let pngData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])
        let stubBoard = StubPasteboard()
        let contentURL = URL(string: "https://music.youtube.com/watch?v=dQw4w9WgXcQ")!

        let missingID = await InstagramStoriesSharer.share(
            media: .image(pngData),
            contentURL: contentURL,
            configuration: InstagramStoriesConfiguration(appID: nil),
            canOpenURL: { _ in true },
            pasteboard: stubBoard
        )
        XCTAssertEqual(missingID, .failed(.missingAppID))

        let notInstalled = await InstagramStoriesSharer.share(
            media: .image(pngData),
            contentURL: contentURL,
            configuration: InstagramStoriesConfiguration(appID: "987654321"),
            canOpenURL: { _ in false },
            pasteboard: stubBoard
        )
        XCTAssertEqual(notInstalled, .failed(.instagramNotInstalled))

        var openedURL: URL?
        let success = await InstagramStoriesSharer.share(
            media: .image(pngData),
            contentURL: contentURL,
            configuration: InstagramStoriesConfiguration(appID: "987654321"),
            canOpenURL: { _ in true },
            openURL: { url in
                openedURL = url
                return true
            },
            pasteboard: stubBoard
        )
        XCTAssertEqual(success, .openedInstagramStories)
        XCTAssertEqual(openedURL?.absoluteString, "instagram-stories://share?source_application=987654321")
        XCTAssertEqual(stubBoard.items.first?[InstagramStoriesKeys.contentURL] as? String, contentURL.absoluteString)
        XCTAssertEqual(stubBoard.items.first?[InstagramStoriesKeys.backgroundImage] as? Data, pngData)
    }

    func testLyricsShareThemesProduceDistinctVisualRendering() async {
        let request = LyricsShareRequest(
            song: Song(videoId: "theme-test", title: "Neon Nights", artist: "BitChord"),
            artworkUrl: nil,
            lines: [LyricsShareLine(text: "Shining through the static", subText: nil)]
        )
        let midnight = await LyricsShareCard.render(request: request, story: true, theme: .midnight)
        let ivory = await LyricsShareCard.render(request: request, story: true, theme: .ivory)
        XCTAssertEqual(midnight.cgImage?.width, 1080)
        XCTAssertEqual(midnight.cgImage?.height, 1920)
        XCTAssertEqual(ivory.cgImage?.width, 1080)
        XCTAssertEqual(ivory.cgImage?.height, 1920)
        XCTAssertNotEqual(midnight.pngData(), ivory.pngData())
    }
}
