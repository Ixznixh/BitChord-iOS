import BitChordCore
import CoreText
import SwiftUI
import WidgetKit
import XCTest
@testable import BitChord

/// PORTING.md "Home-screen widgets": the small and medium widgets show the current song, and
/// play/pause works (MediaWidget.kt, MediaWidgetPill.kt, MediaWidgetActions.kt).
@MainActor
final class HomeScreenWidgetTests: XCTestCase {
    private func snapshot(playing: Bool = true, artist: String = "Daft Punk", hasPrevious: Bool = false, hasNext: Bool = true,
                          liked: Bool = false, shuffle: Bool = false) -> NowPlayingSnapshot {
        NowPlayingSnapshot(videoId: "v1", title: "Get Lucky", artist: artist, isPlaying: playing, isLiked: liked, shuffleEnabled: shuffle,
                           repeatMode: "OFF", hasNext: hasNext, hasPrevious: hasPrevious, positionMs: 0, durationMs: 1_000, updatedAt: Date())
    }

    func testTheWidgetShowsTheCurrentSongAndTheToggleFollowsPlayWhenReady() {
        let face = WidgetFace(snapshot(playing: true))
        XCTAssertTrue(face.hasTrack)
        XCTAssertEqual(face.title, "Get Lucky")
        XCTAssertEqual(face.artist, "Daft Punk")
        XCTAssertEqual(face.pillTitle, "Get Lucky - Daft Punk")
        XCTAssertEqual(face.toggleSymbol, "pause.fill")
        XCTAssertEqual(face.toggleLabel, L10n.widgetPause)

        let paused = WidgetFace(snapshot(playing: false))
        XCTAssertEqual(paused.toggleSymbol, "play.fill")
        XCTAssertEqual(paused.toggleLabel, L10n.widgetPlay)
    }

    func testTheEndsOfTheQueueAreDimmedAndABlankArtistIsHidden() {
        let face = WidgetFace(snapshot(artist: "  ", hasPrevious: false, hasNext: true))
        XCTAssertNil(face.artist, "the 4×2 hides a blank artist line")
        XCTAssertEqual(face.pillTitle, "Get Lucky", "the 4×1 shows the title alone")
        XCTAssertEqual(face.opacity(.previous), WidgetFace.disabledOpacity, accuracy: 0.001)
        XCTAssertEqual(face.opacity(.next), WidgetFace.enabledOpacity)
        XCTAssertEqual(face.opacity(.togglePlayPause), WidgetFace.enabledOpacity)
    }

    func testBeforeAnythingHasPlayedEveryControlIsDimmedAndTheTitleSaysSo() {
        let face = WidgetFace(nil)
        XCTAssertFalse(face.hasTrack)
        XCTAssertEqual(face.title, L10n.widgetNothingPlayed)
        XCTAssertEqual(face.pillTitle, L10n.widgetNothingPlayed)
        for action in WidgetTransportAction.allCases {
            XCTAssertEqual(face.opacity(action), WidgetFace.disabledOpacity, accuracy: 0.001, "\(action)")
        }
    }

    func testThePillsHeartAndShuffleFollowTheSnapshot() {
        let face = WidgetFace(snapshot(liked: true, shuffle: true))
        XCTAssertEqual(face.likeSymbol, "heart.fill")
        XCTAssertEqual(face.likeLabel, L10n.removeFromLiked)
        XCTAssertEqual(face.shuffleLabel, L10n.shuffleOn)
        let off = WidgetFace(snapshot(liked: false, shuffle: false))
        XCTAssertEqual(off.likeSymbol, "heart")
        XCTAssertEqual(off.likeLabel, L10n.like)
        XCTAssertEqual(off.shuffleLabel, L10n.shuffleOff)
    }

    func testProgressRunsFromTheTrackStartWhilePlayingAndStandsStillWhenPaused() {
        let now = Date(timeIntervalSince1970: 1_000)
        var snap = snapshot(playing: true)
        snap.durationMs = 200_000
        snap.positionMs = 60_000
        snap.updatedAt = now
        XCTAssertEqual(snap.progress, .playing(now.addingTimeInterval(-60)...now.addingTimeInterval(140)))

        snap.isPlaying = false
        XCTAssertEqual(snap.progress, .paused(0.3))

        snap.positionMs = 999_999
        XCTAssertEqual(snap.progress, .paused(1), "a position past the end is clamped")
        snap.durationMs = 0
        XCTAssertEqual(snap.progress, .paused(0), "an unknown length shows an empty bar")
    }

    /// The widget's strings come out of the app's string catalog, as L10n's do.
    func testWidgetStringsAreTheAppsLocalizedStrings() {
        XCTAssertEqual(SharedStrings.widgetNothingPlayed, L10n.widgetNothingPlayed)
        XCTAssertEqual(SharedStrings.widgetSquareLabel, L10n.widgetSquareLabel)
        XCTAssertNotEqual(SharedStrings.widgetPillDescription, "widget_pill_description")
    }

    /// The widget can't read the app's defaults, so the in-app language is mirrored into the App
    /// Group, once per change.
    func testTheInAppLanguageIsMirroredForTheWidget() throws {
        let appSuite = "bitchord.system.lang.app.\(UUID().uuidString)"
        let groupSuite = "bitchord.system.lang.group.\(UUID().uuidString)"
        let app = try XCTUnwrap(UserDefaults(suiteName: appSuite))
        let group = try XCTUnwrap(UserDefaults(suiteName: groupSuite))
        addTeardownBlock {
            app.removePersistentDomain(forName: appSuite)
            group.removePersistentDomain(forName: groupSuite)
        }
        let mirror = WidgetLanguageMirror.shared
        app.set("de", forKey: SharedStrings.languageOverrideKey)
        XCTAssertTrue(mirror.sync(from: app, to: group, reload: false))
        XCTAssertEqual(group.string(forKey: SharedStrings.languageOverrideKey), "de")
        XCTAssertFalse(mirror.sync(from: app, to: group, reload: false), "unchanged: no redraw")
        app.removeObject(forKey: SharedStrings.languageOverrideKey)
        XCTAssertTrue(mirror.sync(from: app, to: group, reload: false))
        XCTAssertNil(group.string(forKey: SharedStrings.languageOverrideKey), "back to the system language")
    }

    /// Play/pause, next, previous, like and shuffle, as the widget's buttons run them in the app.
    func testTheWidgetsButtonsDriveThePlayer() async throws {
        let suite = "bitchord.system.widget.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let harness = PlayerHarness(test: self)
        let observer = WidgetSnapshotObserver(player: harness.player, defaults: defaults, reloadsWidgets: false)
        harness.player.addObserver(observer)
        let songs = try (1...3).map { try harness.song("wwwwwwwwww\($0)") }
        harness.player.play(songs, startAt: 0)
        await waitUntil("playing") { harness.engine.isPlaying }

        WidgetTransport.perform(.togglePlayPause, player: harness.player, defaults: defaults, reloadWidgets: false)
        XCTAssertFalse(harness.player.playWhenReady, "a tap while playing pauses")
        await waitUntil("the widget says paused") { NowPlayingSnapshot.load(from: defaults)?.isPlaying == false }

        WidgetTransport.perform(.togglePlayPause, player: harness.player, defaults: defaults, reloadWidgets: false)
        XCTAssertTrue(harness.player.playWhenReady, "and a second tap plays")
        await waitUntil("the widget says playing") { NowPlayingSnapshot.load(from: defaults)?.isPlaying == true }

        WidgetTransport.perform(.next, player: harness.player, defaults: defaults, reloadWidgets: false)
        await waitUntil("next") { harness.player.currentSong?.videoId == songs[1].videoId }
        WidgetTransport.perform(.previous, player: harness.player, defaults: defaults, reloadWidgets: false)
        await waitUntil("previous") { harness.player.currentSong?.videoId == songs[0].videoId }

        WidgetTransport.perform(.like, player: harness.player, defaults: defaults, reloadWidgets: false)
        XCTAssertEqual(harness.player.likeStatus(), .like)
        XCTAssertEqual(NowPlayingSnapshot.load(from: defaults)?.isLiked, true)

        WidgetTransport.perform(.shuffle, player: harness.player, defaults: defaults, reloadWidgets: false)
        XCTAssertTrue(harness.player.shuffleEnabled)
        XCTAssertEqual(NowPlayingSnapshot.load(from: defaults)?.shuffleEnabled, true, "shuffle is written for the 4×1's button")
    }

    /// Shuffle toggled inside the app (Now Playing's button, not the widget's) still reaches the
    /// widget: it isn't a playback event, so the snapshot observer watches the queue for it.
    func testShuffleToggledInTheAppIsPublishedToTheWidget() async throws {
        let suite = "bitchord.system.widget.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let harness = PlayerHarness(test: self)
        let observer = WidgetSnapshotObserver(player: harness.player, defaults: defaults, reloadsWidgets: false)
        harness.player.addObserver(observer)
        let songs = try (1...3).map { try harness.song("ssssssssss\($0)") }
        harness.player.play(songs, startAt: 0)
        await waitUntil("the widget has the song") { NowPlayingSnapshot.load(from: defaults)?.videoId == songs[0].videoId }
        XCTAssertEqual(NowPlayingSnapshot.load(from: defaults)?.shuffleEnabled, false)

        harness.player.toggleShuffle()
        await waitUntil("shuffle on reaches the widget") { NowPlayingSnapshot.load(from: defaults)?.shuffleEnabled == true }
        harness.player.toggleShuffle()
        await waitUntil("and shuffle off") { NowPlayingSnapshot.load(from: defaults)?.shuffleEnabled == false }
        withExtendedLifetime(observer) {}
    }

    func testWithNothingQueuedTheButtonsDoNothing() {
        let harness = PlayerHarness(test: self)
        WidgetTransport.perform(.togglePlayPause, player: harness.player, defaults: nil, reloadWidgets: false)
        XCTAssertFalse(harness.player.playWhenReady)
        WidgetTransport.perform(.shuffle, player: harness.player, defaults: nil, reloadWidgets: false)
        XCTAssertFalse(harness.player.shuffleEnabled)
    }

    /// The Shared intents find the app's handler by name, and each button sends its own action.
    func testEachWidgetIntentReachesTheAppsHandler() async throws {
        XCTAssertTrue(SystemIntentBridge.handler == SystemIntentHandler.self, "the app registers its handler under the shared name")
        RecordingIntentHandler.actions = []
        SystemIntentBridge.handlerOverride = RecordingIntentHandler.self
        defer { SystemIntentBridge.handlerOverride = nil }
        _ = try await TogglePlaybackIntent().perform()
        _ = try await NextTrackIntent().perform()
        _ = try await PreviousTrackIntent().perform()
        _ = try await ToggleLikeIntent().perform()
        _ = try await ToggleShuffleIntent().perform()
        XCTAssertEqual(RecordingIntentHandler.actions, [.togglePlayPause, .next, .previous, .like, .shuffle])
    }

    func testTheArtIsBakedSmallWithABlurredFootAndBody() throws {
        let big = UIGraphicsImageRenderer(size: CGSize(width: 2_000, height: 2_000)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2_000, height: 2_000))
        }
        let art = try XCTUnwrap(WidgetArt.make(from: big))
        XCTAssertLessThanOrEqual(max(art.cover.size.width, art.cover.size.height) * art.cover.scale, WidgetArt.maxPixels)
        XCTAssertEqual(art.softened.size, art.cover.size)
        XCTAssertEqual(art.body.size, art.cover.size)
    }

    /// Render smoke: each widget, with a track and without, hosted and laid out.
    func testEveryWidgetRendersWithAndWithoutATrack() {
        let art = SystemWidgetGallery.sampleArt
        XCTAssertNotNil(art)
        let playing = snapshot()
        assertRendered(hostAndLayOut(CompactWidgetView(snapshot: playing, art: art, canvas: .inline).frame(width: 158, height: 158)), "2×2")
        assertRendered(hostAndLayOut(CompactWidgetView(snapshot: nil, art: nil, canvas: .inline).frame(width: 158, height: 158)), "2×2 empty")
        assertRendered(hostAndLayOut(WideWidgetView(snapshot: playing, art: art, canvas: .inline).frame(width: 338, height: 158)), "4×2")
        assertRendered(hostAndLayOut(WideWidgetView(snapshot: nil, art: nil, canvas: .inline).frame(width: 338, height: 158)), "4×2 empty")
        assertRendered(hostAndLayOut(PillWidgetView(snapshot: playing, art: art, canvas: .inline).frame(width: 338, height: 158)), "4×1")
        assertRendered(hostAndLayOut(PillWidgetView(snapshot: nil, art: nil, canvas: .inline).frame(width: 338, height: 158)), "4×1 empty")
        assertRendered(hostAndLayOut(SystemWidgetGallery().environment(\.layoutDirection, .rightToLeft).dynamicTypeSize(.accessibility3)), "RTL, large type")
    }

    func testBitChordWaveGlyphProducesNonEmptyVectorPath() {
        let path = BitChordWaveGlyph().path(in: CGRect(x: 0, y: 0, width: 24, height: 24))
        XCTAssertFalse(path.isEmpty)
        XCTAssertGreaterThan(path.boundingRect.width, 12)
        XCTAssertGreaterThan(path.boundingRect.height, 8)
    }

    func testWidgetRendersNormalAndClearAccentedAppearancesWithRecentsAndTwoLineTitle() {
        let art = SystemWidgetGallery.sampleArt
        let cover = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        let longTrack = NowPlayingSnapshot(
            videoId: "long01",
            title: "Paatha Oru Lookula Extended Edition Live Session",
            artist: "Santhosh Dhayanidhi & Ensemble",
            isPlaying: true,
            isLiked: false,
            shuffleEnabled: false,
            repeatMode: "OFF",
            hasNext: true,
            hasPrevious: true,
            positionMs: 42_000,
            durationMs: 210_000,
            updatedAt: Date(),
            backgroundColors: WidgetPaletteColors(
                primaryRed: 0.05, primaryGreen: 0.25, primaryBlue: 0.38,
                secondaryRed: 0.03, secondaryGreen: 0.16, secondaryBlue: 0.26
            ),
            recentItems: (1...4).map { idx in
                WidgetRecentItem(
                    id: "r\(idx)",
                    title: "Recent Track \(idx)",
                    subtitle: "Artist \(idx)",
                    deepLinkURL: "bitchord://play?v=r\(idx)"
                )
            }
        )
        let recentArt = Dictionary(uniqueKeysWithValues: (1...4).map { ("r\($0)", cover) })

        assertRendered(
            hostAndLayOut(
                CompactWidgetView(snapshot: longTrack, art: art, canvas: .inline, forcedRenderingMode: .fullColor)
                    .frame(width: 158, height: 158)
            ),
            "2x2 normal saturated 2-line"
        )
        assertRendered(
            hostAndLayOut(
                CompactWidgetView(snapshot: longTrack, art: art, canvas: .inline, forcedRenderingMode: .accented)
                    .frame(width: 158, height: 158)
            ),
            "2x2 clear/tinted accented"
        )
        assertRendered(
            hostAndLayOut(
                WideWidgetView(snapshot: longTrack, art: art, recentArt: recentArt, canvas: .inline, forcedRenderingMode: .accented)
                    .frame(width: 338, height: 158)
            ),
            "4x2 clear/tinted accented with 4 recents"
        )
    }

    func testBottomEdgeProgressBarSitsFlushAtBottomAndClipsToCorners() throws {
        let track = NowPlayingSnapshot(
            videoId: "prog01",
            title: "Progress Edge Test",
            artist: "BitChord Artist",
            isPlaying: false,
            isLiked: false,
            shuffleEnabled: false,
            repeatMode: "OFF",
            hasNext: true,
            hasPrevious: true,
            positionMs: 100_000,
            durationMs: 200_000,
            updatedAt: Date(),
            backgroundColors: WidgetPaletteColors(
                primaryRed: 0.04, primaryGreen: 0.28, primaryBlue: 0.42,
                secondaryRed: 0.03, secondaryGreen: 0.20, secondaryBlue: 0.31
            )
        )

        for (label, viewSize, widgetView) in [
            ("small", CGSize(width: 158, height: 158), AnyView(
                CompactWidgetView(snapshot: track, art: SystemWidgetGallery.sampleArt, canvas: .inline, forcedRenderingMode: .fullColor)
                    .frame(width: 158, height: 158)
            )),
            ("medium", CGSize(width: 338, height: 158), AnyView(
                WideWidgetView(snapshot: track, art: SystemWidgetGallery.sampleArt, canvas: .inline, forcedRenderingMode: .fullColor)
                    .frame(width: 338, height: 158)
            )),
        ] {
            let renderer = ImageRenderer(content: widgetView)
            renderer.scale = 1
            let cg = try XCTUnwrap(renderer.cgImage, "\(label) widget failed to render")
            let pixels = try rgbaPixels(of: cg)
            let w = cg.width
            let h = cg.height
            XCTAssertEqual(w, Int(viewSize.width))
            XCTAssertEqual(h, Int(viewSize.height))

            // Corner pixel (0, h - 1) must be clipped transparent by widget corner radius.
            let cornerAlpha = pixels[((h - 1) * w) * 4 + 3]
            XCTAssertEqual(cornerAlpha, 0, "\(label) widget bottom-left corner must stay clipped")

            // Bottom-edge row (y = h - 2) must contain active progress fill on the left half
            // (x = 30% of width) and subtle full-width track on the right half (x = 75% of width),
            // both brighter than the background right above the bar (y = h - 8).
            let yBar = h - 2
            let yAbove = h - 8
            let xLeft = Int(Double(w) * 0.30)
            let xRight = Int(Double(w) * 0.75)
            let leftBarLum = pixelBrightness(pixels, width: w, x: xLeft, y: yBar)
            let leftAboveLum = pixelBrightness(pixels, width: w, x: xLeft, y: yAbove)
            let rightBarLum = pixelBrightness(pixels, width: w, x: xRight, y: yBar)
            let rightAboveLum = pixelBrightness(pixels, width: w, x: xRight, y: yAbove)

            XCTAssertGreaterThan(leftBarLum, leftAboveLum + 0.35, "\(label) active progress bar must sit flush at absolute bottom edge")
            XCTAssertGreaterThan(rightBarLum, rightAboveLum + 0.05, "\(label) subtle progress track must extend edge-to-edge on bottom")
            XCTAssertGreaterThan(leftBarLum, rightBarLum + 0.25, "\(label) played 50% fill must stand out over remaining track")
        }
    }

    func testStandaloneBitChordLogoRendersWithoutRoundedSquareBoxAcrossAllAppearances() throws {
        for mode in [WidgetRenderingMode.fullColor, WidgetRenderingMode.accented] {
            for scheme in [ColorScheme.light, ColorScheme.dark] {
                let logoView = WidgetBrandLogo(size: 24, forcedRenderingMode: mode)
                    .padding(4)
                    .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: logoView)
                renderer.scale = 1
                let cg = try XCTUnwrap(renderer.cgImage)
                let pixels = try rgbaPixels(of: cg)
                // Corners of the logo canvas must remain transparent (no rounded-square icon background).
                let cornerAlpha = pixels[3]
                XCTAssertEqual(cornerAlpha, 0, "Logo must be standalone glyph with no rounded-square background in \(mode)/\(scheme)")

                var opaqueWhitePixels = 0
                for idx in stride(from: 0, to: pixels.count, by: 4) {
                    if pixels[idx + 3] > 200 && pixels[idx] > 200 && pixels[idx + 1] > 200 && pixels[idx + 2] > 200 {
                        opaqueWhitePixels += 1
                    }
                }
                XCTAssertGreaterThan(opaqueWhitePixels, 40, "Standalone white BitChord glyph must draw in \(mode)/\(scheme)")
            }
        }
    }

    func testWidgetLayoutMetricsAndMediumRecentTilesRemainIntact() {
        XCTAssertGreaterThanOrEqual(WidgetLayoutMetrics.smallPlayButtonSize, 42)
        XCTAssertGreaterThanOrEqual(WidgetLayoutMetrics.mediumPlayButtonSize, 40)
        XCTAssertEqual(WidgetLayoutMetrics.progressBarHeight, 3)
        XCTAssertEqual(WidgetLayoutMetrics.contentPadding, 14)

        let snap = snapshot(playing: false)
        assertRendered(
            hostAndLayOut(
                CompactWidgetView(snapshot: snap, art: SystemWidgetGallery.sampleArt, canvas: .inline, forcedRenderingMode: .fullColor)
                    .environment(\.colorScheme, .light)
                    .frame(width: 158, height: 158)
            ),
            "2x2 light appearance"
        )
        assertRendered(
            hostAndLayOut(
                CompactWidgetView(snapshot: snap, art: SystemWidgetGallery.sampleArt, canvas: .inline, forcedRenderingMode: .fullColor)
                    .environment(\.colorScheme, .dark)
                    .frame(width: 158, height: 158)
            ),
            "2x2 dark appearance"
        )
    }

    func testBundledFigtreeFontsAndLicenseAreRegisteredInWidgetExtension() throws {
        WidgetTypography.ensureRegistered()

        for fileName in WidgetTypography.fontFileNames {
            let base = (fileName as NSString).deletingPathExtension
            let ext = (fileName as NSString).pathExtension
            XCTAssertNotNil(
                Bundle.main.url(forResource: base, withExtension: ext)
                    ?? Bundle.main.url(forResource: base, withExtension: ext, subdirectory: "Fonts"),
                "\(fileName) must be bundled for app previews and tests"
            )
        }
        XCTAssertNotNil(
            Bundle.main.url(forResource: "Figtree-OFL", withExtension: "txt")
                ?? Bundle.main.url(forResource: "Figtree-OFL", withExtension: "txt", subdirectory: "Fonts"),
            "Open-source font license Figtree-OFL.txt must be bundled locally"
        )

        XCTAssertNotNil(UIFont(name: WidgetTypography.regularFontName, size: 11), "Figtree-Regular must resolve")
        XCTAssertNotNil(UIFont(name: WidgetTypography.semiBoldFontName, size: 15), "Figtree-SemiBold must resolve")
        XCTAssertNotNil(UIFont(name: WidgetTypography.boldFontName, size: 13.5), "Figtree-Bold must resolve")

        let widgetExtensionURL = try XCTUnwrap(
            Bundle.main.builtInPlugInsURL?.appendingPathComponent("BitChordWidgetExtension.appex"),
            "BitChordWidgetExtension.appex must be embedded in PlugIns"
        )
        let widgetBundle = try XCTUnwrap(Bundle(url: widgetExtensionURL), "Widget extension bundle must load")
        let widgetFonts = widgetBundle.object(forInfoDictionaryKey: "UIAppFonts") as? [String] ?? []
        for fileName in WidgetTypography.fontFileNames {
            XCTAssertTrue(widgetFonts.contains(fileName), "BitChordWidget-Info.plist must register \(fileName) in UIAppFonts")
            let base = (fileName as NSString).deletingPathExtension
            let ext = (fileName as NSString).pathExtension
            XCTAssertNotNil(
                widgetBundle.url(forResource: base, withExtension: ext)
                    ?? widgetBundle.url(forResource: base, withExtension: ext, subdirectory: "Fonts"),
                "BitChordWidgetExtension.appex must bundle \(fileName)"
            )
        }
        XCTAssertNotNil(
            widgetBundle.url(forResource: "Figtree-OFL", withExtension: "txt")
                ?? widgetBundle.url(forResource: "Figtree-OFL", withExtension: "txt", subdirectory: "Fonts"),
            "BitChordWidgetExtension.appex must bundle Figtree-OFL.txt"
        )
    }

    func testWidgetTypographySpecsAndMultilingualCoreTextFallbacks() throws {
        WidgetTypography.ensureRegistered()
        XCTAssertLessThan(WidgetTypography.titleTracking, 0)
        XCTAssertLessThan(WidgetTypography.artistTracking, 0)
        XCTAssertEqual(WidgetTypography.smallTitleSize, 13.5)
        XCTAssertEqual(WidgetTypography.smallArtistSize, 11)
        XCTAssertEqual(WidgetTypography.mediumTitleSize, 14)
        XCTAssertEqual(WidgetTypography.mediumArtistSize, 11.5)

        let titleCTFont = CTFontCreateWithName(WidgetTypography.boldFontName as CFString, 13.5, nil)
        XCTAssertEqual(CTFontCopyPostScriptName(titleCTFont) as String, WidgetTypography.boldFontName)

        let artistCTFont = CTFontCreateWithName(WidgetTypography.regularFontName as CFString, 11, nil)
        XCTAssertEqual(CTFontCopyPostScriptName(artistCTFont) as String, WidgetTypography.regularFontName)

        // Latin should render directly via Figtree-Bold; Tamil, Malayalam, and Hindi must resolve
        // non-zero glyphs via native CoreText fallback fonts without missing-glyph boxes.
        for (script, sample, expectFigtree) in [
            ("Latin", "Paatha Oru Lookula", true),
            ("Tamil", "பார்த்தா ஒரு லுக்குல", false),
            ("Malayalam", "മലയാളം ഗാനം", false),
            ("Hindi", "तुम ही हो", false),
        ] {
            let attr = NSAttributedString(
                string: sample,
                attributes: [NSAttributedString.Key(kCTFontAttributeName as String): titleCTFont]
            )
            let line = CTLineCreateWithAttributedString(attr)
            let runs = (CTLineGetGlyphRuns(line) as? [CTRun]) ?? []
            XCTAssertFalse(runs.isEmpty, "\(script) sample must produce CoreText glyph runs")
            var hasNonWhitespaceRun = false
            for run in runs {
                let count = CTRunGetGlyphCount(run)
                guard count > 0 else { continue }
                var glyphs = [CGGlyph](repeating: 0, count: count)
                CTRunGetGlyphs(run, CFRangeMake(0, count), &glyphs)
                XCTAssertTrue(glyphs.allSatisfy { $0 != 0 }, "\(script) sample contains missing .notdef glyph")

                let cfRange = CTRunGetStringRange(run)
                let substring = (sample as NSString).substring(with: NSRange(location: cfRange.location, length: cfRange.length))
                guard substring.contains(where: { !$0.isWhitespace }) else { continue }
                hasNonWhitespaceRun = true

                let runFont = try XCTUnwrap(
                    (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName as String] as? UIFont,
                    "\(script) run must carry CTFont"
                )
                if expectFigtree {
                    XCTAssertEqual(runFont.fontName, WidgetTypography.boldFontName, "\(script) text run must use Figtree-Bold")
                } else {
                    XCTAssertNotEqual(runFont.fontName, WidgetTypography.boldFontName, "\(script) script run must use native system fallback font")
                }
            }
            XCTAssertTrue(hasNonWhitespaceRun, "\(script) sample rendered zero non-whitespace runs")
        }
    }

    func testMultilingualAndAccessibleWidgetTypographyRendersAcrossAppearances() throws {
        let art = SystemWidgetGallery.sampleArt
        let multilingualSamples = [
            ("Tamil", "பார்த்தா ஒரு லுக்குல நீயும் பார்த்தா", "சந்தோஷ் தயாநிதி"),
            ("Malayalam", "മലയാളം രാത്രി ഗാനം നീണ്ട പേര്", "വിനീത് ശ്രീനിവാസൻ"),
            ("Hindi", "तुम ही हो अब तुम ही हो ज़िन्दगी", "अरिजीत सिंह और मित्र"),
        ]

        for (label, title, artist) in multilingualSamples {
            let snap = NowPlayingSnapshot(
                videoId: "ml-\(label)",
                title: title,
                artist: artist,
                isPlaying: true,
                isLiked: false,
                shuffleEnabled: false,
                repeatMode: "OFF",
                hasNext: true,
                hasPrevious: true,
                positionMs: 45_000,
                durationMs: 200_000,
                updatedAt: Date(),
                backgroundColors: WidgetPaletteColors(
                    primaryRed: 0.04, primaryGreen: 0.30, primaryBlue: 0.44,
                    secondaryRed: 0.03, secondaryGreen: 0.22, secondaryBlue: 0.34
                )
            )
            for (modeName, mode) in [("normal", WidgetRenderingMode.fullColor), ("clear", WidgetRenderingMode.accented)] {
                let small = CompactWidgetView(snapshot: snap, art: art, canvas: .inline, forcedRenderingMode: mode)
                    .frame(width: 158, height: 158)
                    .dynamicTypeSize(.xLarge)
                let smallRenderer = ImageRenderer(content: small)
                smallRenderer.scale = 1
                let smallCG = try XCTUnwrap(smallRenderer.cgImage, "\(label) Small \(modeName) render failed")
                XCTAssertEqual(smallCG.width, 158)
                XCTAssertEqual(smallCG.height, 158)

                let medium = WideWidgetView(snapshot: snap, art: art, canvas: .inline, forcedRenderingMode: mode)
                    .frame(width: 338, height: 158)
                    .dynamicTypeSize(.xLarge)
                let mediumRenderer = ImageRenderer(content: medium)
                mediumRenderer.scale = 1
                let mediumCG = try XCTUnwrap(mediumRenderer.cgImage, "\(label) Medium \(modeName) render failed")
                XCTAssertEqual(mediumCG.width, 338)
                XCTAssertEqual(mediumCG.height, 158)
            }
            assertRendered(
                hostAndLayOut(
                    PillWidgetView(snapshot: snap, art: art, canvas: .inline)
                        .frame(width: 338, height: 158)
                        .dynamicTypeSize(.xLarge)
                ),
                "Pill \(label) accessibility xLarge"
            )
        }
    }

    private func rgbaPixels(of cgImage: CGImage) throws -> [UInt8] {
        let w = cgImage.width
        let h = cgImage.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(
            data: &bytes,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        return bytes
    }

    private func pixelBrightness(_ pixels: [UInt8], width: Int, x: Int, y: Int) -> Double {
        let offset = (y * width + x) * 4
        return (Double(pixels[offset]) + Double(pixels[offset + 1]) + Double(pixels[offset + 2])) / (3.0 * 255.0)
    }

    func testPlayingAndPausedProgressBarsShareIdenticalThicknessOpacityAndAlignment() throws {
        let baseDate = Date(timeIntervalSinceReferenceDate: 1_000)
        let pausedSnap = NowPlayingSnapshot(
            videoId: "bar01",
            title: "Bar Consistency",
            artist: "BitChord",
            isPlaying: false,
            isLiked: false,
            shuffleEnabled: false,
            repeatMode: "OFF",
            hasNext: true,
            hasPrevious: true,
            positionMs: 100_000,
            durationMs: 200_000,
            updatedAt: baseDate,
            backgroundColors: WidgetPaletteColors(
                primaryRed: 0.08, primaryGreen: 0.22, primaryBlue: 0.36,
                secondaryRed: 0.05, secondaryGreen: 0.14, secondaryBlue: 0.25
            )
        )
        var playingSnap = pausedSnap
        playingSnap.isPlaying = true

        XCTAssertEqual(WidgetProgressBar.progressFraction(for: pausedSnap, at: baseDate), 0.5, accuracy: 1e-6)
        XCTAssertEqual(WidgetProgressBar.progressFraction(for: playingSnap, at: baseDate), 0.5, accuracy: 1e-6)
        XCTAssertEqual(
            WidgetProgressBar.progressFraction(for: playingSnap, at: baseDate.addingTimeInterval(50)),
            0.75,
            accuracy: 1e-6,
            "playing progress fraction must advance cleanly with entryDate without layout shifts"
        )

        for renderingMode in [WidgetRenderingMode.fullColor, WidgetRenderingMode.accented] {
            for (label, width, makeView) in [
                ("small-\(renderingMode)", 158, { (snap: NowPlayingSnapshot, date: Date) -> AnyView in
                    AnyView(
                        CompactWidgetView(snapshot: snap, art: SystemWidgetGallery.sampleArt, entryDate: date, canvas: .inline, forcedRenderingMode: renderingMode)
                            .frame(width: 158, height: 158)
                    )
                }),
                ("medium-\(renderingMode)", 338, { (snap: NowPlayingSnapshot, date: Date) -> AnyView in
                    AnyView(
                        WideWidgetView(snapshot: snap, art: SystemWidgetGallery.sampleArt, entryDate: date, canvas: .inline, forcedRenderingMode: renderingMode)
                            .frame(width: 338, height: 158)
                    )
                }),
            ] {
                let pausedRenderer = ImageRenderer(content: makeView(pausedSnap, baseDate))
                pausedRenderer.scale = 1
                let playingRenderer = ImageRenderer(content: makeView(playingSnap, baseDate))
                playingRenderer.scale = 1

                let pausedCG = try XCTUnwrap(pausedRenderer.cgImage, "\(label) paused render failed")
                let playingCG = try XCTUnwrap(playingRenderer.cgImage, "\(label) playing render failed")
                let pausedPx = try rgbaPixels(of: pausedCG)
                let playingPx = try rgbaPixels(of: playingCG)

                let w = width
                let h = 158
                // Check every bottom-bar row (h-3 ... h-1) across both track (75%) and active fill (25%)
                // — at equal progress, playing and paused progress bar rows must match byte-for-byte.
                for y in (h - 3)..<h {
                    for x in [Int(Double(w) * 0.25), Int(Double(w) * 0.75)] {
                        let offset = (y * w + x) * 4
                        XCTAssertEqual(playingPx[offset + 3], pausedPx[offset + 3], "\(label) alpha mismatch at (\(x),\(y))")
                        XCTAssertEqual(Int(playingPx[offset]), Int(pausedPx[offset]), accuracy: 1, "\(label) R mismatch at (\(x),\(y))")
                        XCTAssertEqual(Int(playingPx[offset + 1]), Int(pausedPx[offset + 1]), accuracy: 1, "\(label) G mismatch at (\(x),\(y))")
                        XCTAssertEqual(Int(playingPx[offset + 2]), Int(pausedPx[offset + 2]), accuracy: 1, "\(label) B mismatch at (\(x),\(y))")
                    }
                }
            }
        }
    }
}

/// Stands in for the app's handler so the intents can be run without a player.
final class RecordingIntentHandler: SystemIntentHandling {
    @MainActor static var actions: [WidgetTransportAction] = []
    @MainActor static var requests: [String?] = []
    @MainActor static var outcome: SystemPlayOutcome = .playing

    @MainActor static func perform(_ action: WidgetTransportAction) async { actions.append(action) }

    @MainActor static func play(request: String?) async -> SystemPlayOutcome {
        requests.append(request)
        return outcome
    }
}
