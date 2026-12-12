import SwiftUI
import XCTest
@testable import BitChord

@MainActor
final class HeaderBlurTests: XCTestCase {
    func testProgressiveHeaderBlurRendersInLightAndDarkAppearances() {
        for scheme in [ColorScheme.light, ColorScheme.dark] {
            let view = ScrollView {
                Text("Content")
            }
            .nativeProgressiveHeaderBlur()
            .preferredColorScheme(scheme)

            let host = UIHostingController(rootView: view)
            host.loadViewIfNeeded()
            XCTAssertNotNil(host.view)
        }
    }

    func testSpotifyStyleWidgetsRenderWithAndWithoutArtwork() {
        let colors = WidgetPaletteColors(
            primaryRed: 0.25, primaryGreen: 0.14, primaryBlue: 0.18,
            secondaryRed: 0.10, secondaryGreen: 0.06, secondaryBlue: 0.09
        )
        let recent = (0..<4).map { idx in
            WidgetRecentItem(
                id: "v\(idx)",
                title: "Track \(idx)",
                subtitle: "Artist \(idx)",
                artworkURL: nil,
                artworkFileName: nil,
                deepLinkURL: "bitchord://play?v=v\(idx)"
            )
        }
        let snapshot = NowPlayingSnapshot(
            videoId: "v0",
            title: "Starlight",
            artist: "Muse",
            isPlaying: true,
            isLiked: false,
            shuffleEnabled: false,
            repeatMode: "OFF",
            hasNext: true,
            hasPrevious: false,
            positionMs: 30_000,
            durationMs: 240_000,
            updatedAt: Date(),
            backgroundColors: colors,
            recentItems: recent
        )

        let smallPlaying = UIHostingController(rootView: CompactWidgetView(snapshot: snapshot, art: nil, canvas: .inline))
        smallPlaying.loadViewIfNeeded()
        XCTAssertNotNil(smallPlaying.view)

        let mediumPlaying = UIHostingController(rootView: WideWidgetView(snapshot: snapshot, art: nil, recentArt: [:], canvas: .inline))
        mediumPlaying.loadViewIfNeeded()
        XCTAssertNotNil(mediumPlaying.view)

        let smallEmpty = UIHostingController(rootView: CompactWidgetView(snapshot: nil, art: nil, canvas: .inline))
        smallEmpty.loadViewIfNeeded()
        XCTAssertNotNil(smallEmpty.view)

        let accentedSmall = UIHostingController(
            rootView: CompactWidgetView(snapshot: snapshot, art: nil, canvas: .inline)
                .environment(\.widgetRenderingMode, .accented)
        )
        accentedSmall.loadViewIfNeeded()
        XCTAssertNotNil(accentedSmall.view)

        let accentedMedium = UIHostingController(
            rootView: WideWidgetView(snapshot: snapshot, art: nil, recentArt: [:], canvas: .inline)
                .environment(\.widgetRenderingMode, .accented)
        )
        accentedMedium.loadViewIfNeeded()
        XCTAssertNotNil(accentedMedium.view)
    }
}
