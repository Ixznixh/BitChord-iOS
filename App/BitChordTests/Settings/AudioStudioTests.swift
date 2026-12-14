import AudioDSP
import BitChordCore
import PlaybackPolicy
import SwiftUI
import XCTest
@testable import BitChord

@MainActor
final class AudioStudioTests: XCTestCase {
    func testHeadphoneTuningsAreNormalizedAndDistinct() {
        XCTAssertEqual(HeadphoneTuning.allCases.count, 5)
        for tuning in HeadphoneTuning.allCases {
            XCTAssertEqual(tuning.bandsDb.count, AppSettings.equalizerBandCount)
            XCTAssertTrue(tuning.matches(tuning.bandsDb))
            let curve = EqualizerCurve.manual(bandsDb: tuning.bandsDb)
            XCTAssertLessThanOrEqual(curve.preampDb, 0, "Headphone tuning \(tuning.rawValue) must apply negative preamp headroom when boosted")
        }
    }

    func testCustomEqualizerPresetStorePersistsMatchesAndDeletes() {
        let suite = "audio.studio.presets.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }

        let store = CustomEqualizerPresetStore(defaults: defaults)
        XCTAssertTrue(store.presets.isEmpty)

        let customBands: [Float] = [4.0, 2.5, 0.0, 1.5, 3.0, 2.0, 1.0]
        store.save(name: "Late Drive", bandsDb: customBands)
        XCTAssertEqual(store.presets.count, 1)
        XCTAssertEqual(store.matchingPreset(for: customBands)?.name, "Late Drive")

        let reloaded = CustomEqualizerPresetStore(defaults: defaults)
        XCTAssertEqual(reloaded.matchingPreset(for: customBands)?.name, "Late Drive")

        if let id = reloaded.presets.first?.id {
            reloaded.delete(id: id)
        }
        XCTAssertTrue(reloaded.presets.isEmpty)
    }

    func testAudioStudioSignalSummaryReportsIdleOrMeasuredStatsHonestly() {
        let app = makeSettingsTestApp(settings: makeSettingsTestSettings())
        let summary = AudioStudioSignalSummary.line(player: app.player, output: AudioOutputStatus.Snapshot(), accountName: nil)
        XCTAssertTrue(summary.contains(L10n.audioStudioIdle))
        XCTAssertFalse(summary.contains("Hi-Res"))
        XCTAssertFalse(summary.contains("Lossless"))
    }
}
