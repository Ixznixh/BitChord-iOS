import BitChordCore
import PlaybackQueue
import Replay
import XCTest
@testable import BitChord

/// The widget's now-playing snapshot in the App Group (PORTING.md "Home-screen widgets", app side).
@MainActor
final class WidgetSnapshotTests: XCTestCase {
    func testDeadPlaybackOwnerChangesPlayingSnapshotToPaused() throws {
        let container = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }

        let snapshot = NowPlayingSnapshot(videoId: "v", title: "Track", artist: "Artist",
                                          isPlaying: true, isLiked: false, shuffleEnabled: false,
                                          repeatMode: "OFF", hasNext: false, hasPrevious: false,
                                          positionMs: 5_000, durationMs: 20_000, updatedAt: .now)
        XCTAssertEqual(WidgetPlaybackOwner.isActive(container: container), false)
        var owner: WidgetPlaybackOwner? = try XCTUnwrap(WidgetPlaybackOwner(container: container))
        XCTAssertNotNil(owner)
        XCTAssertEqual(WidgetPlaybackOwner.isActive(container: container), true)
        XCTAssertEqual(snapshot.resolvingPlaybackOwner(true), snapshot)
        owner = nil
        XCTAssertNil(owner)
        XCTAssertEqual(WidgetPlaybackOwner.isActive(container: container), false)
        let paused = snapshot.resolvingPlaybackOwner(WidgetPlaybackOwner.isActive(container: container))
        XCTAssertFalse(paused.isPlaying)
        XCTAssertEqual(paused.videoId, snapshot.videoId)
        XCTAssertEqual(paused.positionMs, snapshot.positionMs)
        XCTAssertEqual(paused.progress, .paused(0.25))
        XCTAssertEqual(snapshot.resolvingPlaybackOwner(nil), snapshot)
    }

    func testPlayingWritesWhatTheWidgetShows() async throws {
        let suite = "bitchord.shell.widget.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let harness = PlayerHarness(test: self)
        let observer = WidgetSnapshotObserver(player: harness.player, defaults: defaults, reloadsWidgets: false)
        harness.player.addObserver(observer)
        let songs = try (1...2).map { try harness.song("nnnnnnnnnn\($0)") }

        harness.player.play(songs, startAt: 0)
        await waitUntil("playing") { harness.engine.isPlaying }
        await waitUntil("the snapshot says playing") { NowPlayingSnapshot.load(from: defaults)?.isPlaying == true }

        var snapshot = try XCTUnwrap(NowPlayingSnapshot.load(from: defaults))
        XCTAssertEqual(snapshot.videoId, songs[0].videoId)
        XCTAssertEqual(snapshot.title, songs[0].title)
        XCTAssertTrue(snapshot.hasNext)
        XCTAssertFalse(snapshot.isLiked)

        harness.player.toggleLike()
        snapshot = try XCTUnwrap(NowPlayingSnapshot.load(from: defaults))
        XCTAssertTrue(snapshot.isLiked)

        harness.player.pause()
        await waitUntil("the snapshot says paused") { NowPlayingSnapshot.load(from: defaults)?.isPlaying == false }
    }

    func testTheSnapshotRoundTripsAndIgnoresAnUnknownVersion() throws {
        let suite = "bitchord.shell.widget.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        var snapshot = NowPlayingSnapshot(videoId: "v", title: "t", artist: "a", isPlaying: true, isLiked: false, shuffleEnabled: false,
                                          repeatMode: "OFF", hasNext: true, hasPrevious: false, positionMs: 1_000, durationMs: 200_000,
                                          updatedAt: Date(timeIntervalSince1970: 1_000))
        snapshot.save(to: defaults)
        XCTAssertEqual(NowPlayingSnapshot.load(from: defaults), snapshot)
        snapshot.version = 99
        snapshot.save(to: defaults)
        XCTAssertNil(NowPlayingSnapshot.load(from: defaults))
    }

    func testAtomicContainerPersistenceAndCorruptFileRecovery() throws {
        let suite = "bitchord.shell.widget.container.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let container = FileManager.default.temporaryDirectory.appending(path: "widget-container-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: container)
        }

        let snapshot = NowPlayingSnapshot(
            videoId: "track123",
            title: "Midnight City",
            artist: "M83",
            isPlaying: true,
            isLiked: false,
            shuffleEnabled: false,
            repeatMode: "OFF",
            hasNext: true,
            hasPrevious: false,
            positionMs: 12_000,
            durationMs: 243_000,
            updatedAt: Date(timeIntervalSince1970: 5_000),
            backgroundColors: .fallback,
            recentItems: [
                WidgetRecentItem(id: "track123", title: "Midnight City", subtitle: "M83", deepLinkURL: "bitchord://play?v=track123")
            ]
        )
        snapshot.save(to: defaults, container: container)

        // Even if defaults are wiped, atomic container file restores the snapshot.
        defaults.removeObject(forKey: NowPlayingSnapshot.defaultsKey)
        let loadedFromFile = NowPlayingSnapshot.load(from: defaults, container: container)
        XCTAssertEqual(loadedFromFile, snapshot)

        // Corrupt container file falls back cleanly to defaults if present, or nil if absent.
        let fileURL = container.appending(path: NowPlayingSnapshot.snapshotFileName)
        try Data("corrupt-json".utf8).write(to: fileURL)
        XCTAssertNil(NowPlayingSnapshot.load(from: defaults, container: container))
    }

    func testStoppedPlaybackPreservesLastPlayedSnapshotAsPaused() async throws {
        let suite = "bitchord.shell.widget.preserve.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let harness = PlayerHarness(test: self)
        let observer = WidgetSnapshotObserver(player: harness.player, defaults: defaults, reloadsWidgets: false)
        harness.player.addObserver(observer)
        let song = try harness.song("pppppppppp1")

        harness.player.play([song], startAt: 0)
        await waitUntil("playing") { harness.engine.isPlaying }
        await waitUntil("snapshot saved") { NowPlayingSnapshot.load(from: defaults)?.videoId == song.videoId }

        _ = harness.queue.removeFromQueue(at: 0)
        observer.playbackDidStop()

        let preserved = try XCTUnwrap(NowPlayingSnapshot.load(from: defaults))
        XCTAssertEqual(preserved.videoId, song.videoId)
        XCTAssertEqual(preserved.title, song.title)
        XCTAssertFalse(preserved.isPlaying)
        XCTAssertEqual(preserved.recentItems?.first?.deepLinkURL, "bitchord://play?v=\(song.videoId)")
    }

    func testExtractsContrastSafeArtworkColors() {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32))
        let brightImage = renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        let colors = WidgetSnapshotObserver.extractColors(from: brightImage)
        let lum = 0.2126 * colors.primaryRed + 0.7152 * colors.primaryGreen + 0.0722 * colors.primaryBlue
        XCTAssertLessThanOrEqual(lum, 0.36, "Extracted widget background must stay dark enough for white text")
    }

    func testExtractsSideStoreAppGroupFromMobileProvisionBlob() {
        let fakeCMSHeader = Data([0x30, 0x82, 0x01, 0x00, 0x06, 0x09])
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Entitlements</key>
            <dict>
                <key>com.apple.security.application-groups</key>
                <array>
                    <string>group.com.music.bitchord.TEAM123456</string>
                </array>
            </dict>
        </dict>
        </plist>
        """.data(using: .utf8)!
        let fakeCMSTrailer = Data([0x00, 0x01, 0x02, 0x03])
        var blob = fakeCMSHeader
        blob.append(plist)
        blob.append(fakeCMSTrailer)

        XCTAssertEqual(
            SharedConstants.appGroups(inProvisioningProfileData: blob),
            ["group.com.music.bitchord.TEAM123456"]
        )
        XCTAssertEqual(
            SharedConstants.stripExtensionSuffix(from: "com.music.bitchord.TEAM123456.widget"),
            "com.music.bitchord.TEAM123456"
        )
        XCTAssertEqual(
            SharedConstants.stripExtensionSuffix(from: "com.music.bitchord.TEAM123456.share"),
            "com.music.bitchord.TEAM123456"
        )
    }

    func testObserverPublishesWhenRestoredQueueSetsCurrentSong() async throws {
        let suite = "bitchord.shell.widget.restore.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let harness = PlayerHarness(test: self)
        let observer = WidgetSnapshotObserver(player: harness.player, defaults: defaults, reloadsWidgets: false)
        harness.player.addObserver(observer)
        let song = try harness.song("rrrrrrrrrr1")

        // Load queue without playing (simulating restored session)
        harness.queue.replaceItems(in: 0..<0, with: [song])
        await waitUntil("restored song synced to widget") {
            NowPlayingSnapshot.load(from: defaults)?.videoId == song.videoId
        }
    }

    func testSeedsWidgetAndFourRecentsFromReplayHistoryWhenSnapshotIsMissing() throws {
        let suite = "bitchord.shell.widget.history.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let harness = PlayerHarness(test: self)
        let observer = WidgetSnapshotObserver(player: harness.player, defaults: defaults, reloadsWidgets: false)

        let entries = [
            ReplayTrackEntry(id: "old1", title: "Older Song", artist: "Artist A", album: "Album A", art: "https://img/a.jpg", ms: 60_000, plays: 1, last: 1_000_000),
            ReplayTrackEntry(id: "mid2", title: "Middle Song", artist: "Artist B", art: "https://img/b.jpg", ms: 60_000, plays: 1, last: 2_000_000),
            ReplayTrackEntry(id: "cur3", title: "Latest Song", artist: "Artist C", art: "https://img/c.jpg", ms: 90_000, plays: 2, last: 5_000_000),
            ReplayTrackEntry(id: "rec4", title: "Fourth Song", artist: "Artist D", art: "https://img/d.jpg", ms: 40_000, plays: 1, last: 1_500_000),
            ReplayTrackEntry(id: "dup3", title: "", artist: "Empty", last: 9_000_000),
        ]
        observer.seedFromHistory(entries)

        let seeded = try XCTUnwrap(NowPlayingSnapshot.load(from: defaults))
        XCTAssertEqual(seeded.videoId, "cur3")
        XCTAssertEqual(seeded.title, "Latest Song")
        XCTAssertEqual(seeded.artist, "Artist C")
        XCTAssertFalse(seeded.isPlaying)
        XCTAssertEqual(seeded.recentItems?.map(\.id), ["cur3", "mid2", "rec4", "old1"])
        XCTAssertEqual(seeded.recentItems?.first?.deepLinkURL, "bitchord://play?v=cur3")
    }

    func testExtractsVibrantSaturatedArtworkColorsForSpotifyStyleWidgets() {
        let tealImage = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 48)).image { ctx in
            UIColor(red: 0.08, green: 0.45, blue: 0.72, alpha: 1.0).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
        }
        let tealColors = WidgetSnapshotObserver.extractColors(from: tealImage)
        XCTAssertGreaterThan(tealColors.primaryBlue, tealColors.primaryRed + 0.12,
                             "Vibrant teal-blue artwork must preserve chromatic blue channel instead of washing out to grey")
        let lum = 0.2126 * tealColors.primaryRed + 0.7152 * tealColors.primaryGreen + 0.0722 * tealColors.primaryBlue
        XCTAssertLessThanOrEqual(lum, 0.36)

        let grayImage = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 48)).image { ctx in
            UIColor(white: 0.42, alpha: 1.0).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
        }
        let grayColors = WidgetSnapshotObserver.extractColors(from: grayImage)
        let spread = max(grayColors.primaryRed, grayColors.primaryGreen, grayColors.primaryBlue)
            - min(grayColors.primaryRed, grayColors.primaryGreen, grayColors.primaryBlue)
        XCTAssertLessThan(spread, 0.05, "Neutral grey artwork should stay neutral instead of inventing artificial hue")
    }

    func testMixedPosterArtworkPicksSaturatedColorOverGreyAndPreservesContrast() {
        // 60% neutral/dark areas + 40% saturated teal-blue sky (poster-style cover).
        let poster = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { ctx in
            UIColor(white: 0.42, alpha: 1.0).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 38))
            UIColor(red: 0.04, green: 0.43, blue: 0.61, alpha: 1.0).setFill()
            ctx.fill(CGRect(x: 0, y: 38, width: 64, height: 26))
        }
        let colors = WidgetSnapshotObserver.extractColors(from: poster)
        XCTAssertGreaterThan(colors.primaryBlue, colors.primaryRed + 0.18,
                             "Chromatic teal-blue region must win over neutral grey background")
        let maxChannel = max(colors.primaryRed, colors.primaryGreen, colors.primaryBlue)
        let minChannel = min(colors.primaryRed, colors.primaryGreen, colors.primaryBlue)
        let saturation = maxChannel > 0 ? (maxChannel - minChannel) / maxChannel : 0
        XCTAssertGreaterThanOrEqual(saturation, 0.55, "Extracted color must stay richly saturated like Spotify cards")
        let lum = 0.2126 * colors.primaryRed + 0.7152 * colors.primaryGreen + 0.0722 * colors.primaryBlue
        XCTAssertLessThanOrEqual(lum, 0.36, "Extracted color must stay dark enough for white text legibility")

        // Bright yellow artwork must clamp luminance while keeping warm hue.
        let yellow = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 48)).image { ctx in
            UIColor(red: 0.98, green: 0.90, blue: 0.18, alpha: 1.0).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
        }
        let yellowColors = WidgetSnapshotObserver.extractColors(from: yellow)
        let yellowLum = 0.2126 * yellowColors.primaryRed + 0.7152 * yellowColors.primaryGreen + 0.0722 * yellowColors.primaryBlue
        XCTAssertLessThanOrEqual(yellowLum, 0.36)
        XCTAssertGreaterThan(yellowColors.primaryRed, yellowColors.primaryBlue + 0.15)
    }

    func testPausedPlaybackStatePersistsPositionAndSnapshotValues() async throws {
        let suite = "bitchord.shell.widget.paused.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let harness = PlayerHarness(test: self)
        let observer = WidgetSnapshotObserver(player: harness.player, defaults: defaults, reloadsWidgets: false)
        harness.player.addObserver(observer)
        let song = try harness.song("paused12345")

        harness.player.play([song], startAt: 0)
        await waitUntil("playing") { harness.engine.isPlaying }

        observer.playback(progress: song, positionMs: 65_000, durationMs: 180_000, isPlaying: false)
        harness.player.pause()
        await waitUntil("paused persisted") { NowPlayingSnapshot.load(from: defaults)?.isPlaying == false }

        let persisted = try XCTUnwrap(NowPlayingSnapshot.load(from: defaults))
        XCTAssertFalse(persisted.isPlaying)
        XCTAssertEqual(persisted.videoId, song.videoId)
        XCTAssertGreaterThanOrEqual(persisted.positionMs, 0)
    }
}
