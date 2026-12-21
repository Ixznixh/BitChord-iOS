import BitChordCore
import Foundation
import PlaybackQueue
import XCTest
@testable import BitChord

@MainActor
final class Build28ConsolidatedTests: XCTestCase {

    func testPowerProfileConservesBatteryInLowPowerAndThermalStates() {
        XCTAssertFalse(PowerProfile.shouldConserveBattery(lowPower: false, thermal: .nominal))
        XCTAssertFalse(PowerProfile.shouldConserveBattery(lowPower: false, thermal: .fair))
        XCTAssertTrue(PowerProfile.shouldConserveBattery(lowPower: true, thermal: .nominal))
        XCTAssertTrue(PowerProfile.shouldConserveBattery(lowPower: false, thermal: .serious))
        XCTAssertTrue(PowerProfile.shouldConserveBattery(lowPower: false, thermal: .critical))

        XCTAssertTrue(PowerProfile.allowsSpeculativeVideoWarming(
            isInForeground: true, lowPower: false, thermal: .nominal, isCellularOrConstrained: false
        ))
        XCTAssertFalse(PowerProfile.allowsSpeculativeVideoWarming(
            isInForeground: false, lowPower: false, thermal: .nominal, isCellularOrConstrained: false
        ))
        XCTAssertFalse(PowerProfile.allowsSpeculativeVideoWarming(
            isInForeground: true, lowPower: true, thermal: .nominal, isCellularOrConstrained: false
        ))
        XCTAssertFalse(PowerProfile.allowsSpeculativeVideoWarming(
            isInForeground: true, lowPower: false, thermal: .serious, isCellularOrConstrained: false
        ))
        XCTAssertFalse(PowerProfile.allowsSpeculativeVideoWarming(
            isInForeground: true, lowPower: false, thermal: .nominal, isCellularOrConstrained: true
        ))
    }

    func testSmartDJVoiceModeRoutingRules() {
        XCTAssertTrue(SmartDJVoiceMode.foregroundOnly.allowsSpeaking(isInForeground: true, hasHeadphonesOutput: false))
        XCTAssertFalse(SmartDJVoiceMode.foregroundOnly.allowsSpeaking(isInForeground: false, hasHeadphonesOutput: true))

        XCTAssertTrue(SmartDJVoiceMode.headphonesOrForeground.allowsSpeaking(isInForeground: true, hasHeadphonesOutput: false))
        XCTAssertTrue(SmartDJVoiceMode.headphonesOrForeground.allowsSpeaking(isInForeground: false, hasHeadphonesOutput: true))
        XCTAssertFalse(SmartDJVoiceMode.headphonesOrForeground.allowsSpeaking(isInForeground: false, hasHeadphonesOutput: false))

        XCTAssertTrue(SmartDJVoiceMode.always.allowsSpeaking(isInForeground: false, hasHeadphonesOutput: false))
        XCTAssertFalse(SmartDJVoiceMode.off.allowsSpeaking(isInForeground: true, hasHeadphonesOutput: true))
    }

    func testCustomEqualizerPresetStoreSavesUpdatesAndDeletes() {
        let suite = "bitchord.eq.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CustomEqualizerPresetStore(defaults: defaults)
        XCTAssertTrue(store.presets.isEmpty)

        let saved = store.save(name: "My IEM", bandGainsDb: [20, 2, 0, -2, -20], preampDb: -15)
        XCTAssertNotNil(saved)
        XCTAssertEqual(saved?.bandGainsDb, [12, 2, 0, -2, -12])
        XCTAssertEqual(saved?.preampDb, -12)

        _ = store.save(name: "my iem", bandGainsDb: [1, 1, 1], preampDb: -1)
        XCTAssertEqual(store.presets.count, 1)
        XCTAssertEqual(store.presets.first?.bandGainsDb, [1, 1, 1])

        let reloaded = CustomEqualizerPresetStore(defaults: defaults)
        XCTAssertEqual(reloaded.presets.count, 1)

        if let id = reloaded.presets.first?.id {
            reloaded.delete(id: id)
        }
        XCTAssertTrue(reloaded.presets.isEmpty)
    }

    func testPortableBackupDocumentRoundTripAndSchemaGuard() throws {
        let preset = CustomEqualizerPreset(name: "Night", bandGainsDb: [2, 1, 0, -1, -2], preampDb: -2)
        let doc = PortableBackupDocument(
            customEQPresets: [preset],
            smartDJVoiceMode: .headphonesOrForeground,
            smartDJDefaultVibe: .discovery
        )

        let data = try doc.encodedJSON()
        let decoded = try PortableBackupDocument.decode(from: data)
        XCTAssertEqual(decoded.schemaVersion, PortableBackupDocument.currentSchemaVersion)
        XCTAssertEqual(decoded.customEQPresets, [preset])
        XCTAssertEqual(decoded.smartDJVoiceMode, .headphonesOrForeground)
        XCTAssertEqual(decoded.smartDJDefaultVibe, .discovery)

        var future = doc
        future.schemaVersion = 99
        let futureData = try future.encodedJSON()
        XCTAssertThrowsError(try PortableBackupDocument.decode(from: futureData))
    }

    func testPreferredDownloadURLsPrioritizeSideStoreThenAltStoreThenGitHub() {
        let ipa = URL(string: "https://github.com/Ixznixh/BitChord-iOS/releases/download/v1.0.4-build28/BitChord-1.0.4-28.ipa")!
        let urls = AppUpdateNotice.preferredDownloadURLs(for: ipa)
        XCTAssertEqual(urls.first?.scheme, "sidestore")
        XCTAssertEqual(urls.dropFirst().first?.scheme, "altstore")
        XCTAssertEqual(urls.last, AppUpdate.downloadURL)

        let fallback = AppUpdateNotice.preferredDownloadURLs(for: nil)
        XCTAssertEqual(fallback, [AppUpdate.downloadURL])
    }

    func testLyricsShareThemesHaveDistinctPalettes() {
        XCTAssertEqual(LyricsShareTheme.allCases.count, 4)
        for theme in LyricsShareTheme.allCases {
            XCTAssertGreaterThanOrEqual(theme.gradientColors.count, 2)
        }
    }

    func testWidgetOpenAppURLDoesNotExpandBigPlayer() {
        XCTAssertEqual(SharedConstants.openAppURL.absoluteString, "bitchord://app")
        XCTAssertNil(DeepLink.parse(SharedConstants.openAppURL), "Widget tap must open only the app, not the big player")
        XCTAssertEqual(DeepLink.parse(SharedConstants.openPlayerURL), .player)
    }

    func testHomeSuggestionRankerOrdersSpotifyStyle() {
        let sample = ShelfItem(title: "Song", subtitle: "Artist", thumbnailUrl: nil, videoId: "s1", browseId: nil)
        let charts = HomeShelf(title: "Trending Charts", items: [sample])
        let quick = HomeShelf(title: "Quick picks", items: [sample])
        let mixed = HomeShelf(title: "Mixed for you", items: [sample])
        let recent = HomeShelf(title: "Recently played", items: [sample])
        let empty = HomeShelf(title: "Listen again", items: [])

        let ordered = HomeSuggestionRanker.ordered([charts, mixed, empty, quick, recent])
        XCTAssertEqual(ordered.map(\.title), ["Recently played", "Quick picks", "Mixed for you", "Trending Charts"])
    }
}
