import BitChordCore
import Foundation
import PlaybackPolicy
import PlaybackQueue
import Replay
import UIKit
import XCTest
@testable import BitChord

@MainActor
final class Build34FeatureTests: XCTestCase {

    func testPerHeadphoneEQAutoSwitchAndCurveConversion() throws {
        let suite = "bitchord.eq.autoswitch.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CustomEqualizerPresetStore(defaults: defaults)
        XCTAssertTrue(store.autoSwitchEnabled)
        let airPodsPreset = try XCTUnwrap(store.save(name: "AirPods Pro", bandGainsDb: [2, 1, 0, 0, 1, 2, 1]))
        store.assign(presetID: airPodsPreset.id, toDeviceID: "bt-airpods-uid")
        XCTAssertEqual(store.preset(forDeviceID: "bt-airpods-uid")?.id, airPodsPreset.id)

        // Updating by same name preserves UUID so headphone mapping stays linked.
        let updated = try XCTUnwrap(store.save(name: "airpods pro", bandGainsDb: [3, 2, 1, 0, 0, 1, 1]))
        XCTAssertEqual(updated.id, airPodsPreset.id)
        XCTAssertEqual(store.preset(forDeviceID: "bt-airpods-uid")?.bandGainsDb, [3, 2, 1, 0, 0, 1, 1])

        // Deleting removes stale device mapping.
        store.delete(id: airPodsPreset.id)
        XCTAssertNil(store.preset(forDeviceID: "bt-airpods-uid"))

        // 10-band (31 Hz … 16 kHz) -> 7-band (60 Hz … 14 kHz) log-frequency interpolation with clamping.
        let tenBand: [Double] = [15, 2, 1, 0, 0, 0, 1, 2, 3, -15]
        let seven = CustomEqualizerPresetStore.sevenBandFloats(from: tenBand)
        XCTAssertEqual(seven.count, 7)
        XCTAssertEqual(seven[0], 2.6, accuracy: 0.2)
        XCTAssertEqual(seven[3], 0.0, accuracy: 0.01)
        XCTAssertEqual(seven[6], -11.5, accuracy: 0.2)
        let extreme = CustomEqualizerPresetStore.sevenBandFloats(from: Array(repeating: 20.0, count: 10))
        XCTAssertEqual(extreme, Array(repeating: Float(12), count: 7))
    }

    func testPortableBackupRoundTripWithDeviceMappingsAndMood() throws {
        let preset = CustomEqualizerPreset(name: "DAC Flat", bandGainsDb: [0, 0, 0, 0, 0, 0, 0])
        let doc = PortableBackupDocument(
            customEQPresets: [preset],
            smartDJVoiceMode: .headphonesOrForeground,
            smartDJDefaultVibe: .mix,
            deviceEQPresets: ["usb-dac": preset.id],
            smartDJMood: .tamilHits
        )
        let decoded = try PortableBackupDocument.decode(from: doc.encodedJSON())
        XCTAssertEqual(decoded.deviceEQPresets?["usb-dac"], preset.id)
        XCTAssertEqual(decoded.smartDJMood, .tamilHits)

        // Legacy v1 JSON lacking optional Build 34 fields still decodes cleanly.
        let legacyJSON = """
        {"schemaVersion":1,"exportedAt":"2026-12-24T00:00:00Z","customEQPresets":[],"smartDJVoiceMode":"Off","smartDJDefaultVibe":"For You"}
        """.data(using: .utf8)!
        let legacy = try PortableBackupDocument.decode(from: legacyJSON)
        XCTAssertNil(legacy.deviceEQPresets)
        XCTAssertNil(legacy.smartDJMood)
    }

    func testSmartDJMoodMatchingAndPersistence() {
        let suite = "bitchord.smartdj.mood.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let prefs = SmartDJPreferences(defaults: defaults)
        XCTAssertEqual(prefs.selectedMood, .all)
        prefs.selectedMood = .workout
        XCTAssertEqual(SmartDJPreferences(defaults: defaults).selectedMood, .workout)

        let tamilSong = Song(videoId: "t1", title: "காற்றுக்குள்ளே", artist: "Anirudh Ravichander")
        let workoutSong = Song(videoId: "w1", title: "Beast Gym Phonk Remix", artist: "DJ")
        let chillSong = Song(videoId: "c1", title: "Midnight Rain Lo-Fi Acoustic", artist: "Indie")
        XCTAssertTrue(SmartDJMood.tamilHits.matches(song: tamilSong))
        XCTAssertTrue(SmartDJMood.workout.matches(song: workoutSong))
        XCTAssertTrue(SmartDJMood.lateNight.matches(song: chillSong))
        XCTAssertTrue(SmartDJMood.chill.matches(song: chillSong))
    }

    func testTransitionPresetsApplyToSettings() {
        let settings = makeTestSettings()
        TransitionPreset.off.apply(to: settings)
        XCTAssertEqual(TransitionPreset.current(settings: settings), .off)

        TransitionPreset.cut.apply(to: settings)
        XCTAssertTrue(settings.skipSilence)
        XCTAssertEqual(TransitionPreset.current(settings: settings), .cut)

        TransitionPreset.smooth.apply(to: settings)
        XCTAssertFalse(settings.smartFadeEnabled)
        XCTAssertGreaterThan(settings.crossfadeSeconds, 0)
        XCTAssertEqual(TransitionPreset.current(settings: settings), .smooth)

        TransitionPreset.beatMatch.apply(to: settings)
        XCTAssertTrue(settings.smartFadeEnabled)
        XCTAssertEqual(TransitionPreset.current(settings: settings), .beatMatch)
    }

    func testSmartCachePolicyAndByteFormatting() {
        XCTAssertTrue(SmartCachePolicy.allowsBackgroundCaching(isOnWifi: true, isCharging: false, lowPower: false, thermalState: .nominal, wifiOnly: true))
        XCTAssertFalse(SmartCachePolicy.allowsBackgroundCaching(isOnWifi: false, isCharging: true, lowPower: false, thermalState: .nominal, wifiOnly: true))
        XCTAssertTrue(SmartCachePolicy.allowsBackgroundCaching(isOnWifi: false, isCharging: true, lowPower: false, thermalState: .nominal, wifiOnly: false))
        XCTAssertFalse(SmartCachePolicy.allowsBackgroundCaching(isOnWifi: true, isCharging: true, lowPower: true, thermalState: .nominal, wifiOnly: false))
        XCTAssertFalse(SmartCachePolicy.allowsBackgroundCaching(isOnWifi: true, isCharging: true, lowPower: false, thermalState: .serious, wifiOnly: false))

        XCTAssertEqual(SmartCachePolicy.formatBytes(0), "0 KB")
        XCTAssertEqual(SmartCachePolicy.formatBytes(1_572_864), "1.5 MB")
        XCTAssertEqual(SmartCachePolicy.formatBytes(1_610_612_736), "1.50 GB")
    }

    func testReplayStreaksInsightsAndLanguageSplit() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let buckets = [
            ReplayStoredBucket(month: "2026-12", days: [23: 60_000, 24: 120_000, 25: 180_000, 20: 0])
        ]
        let dates = ReplayStreaksInsights.activeDates(from: buckets, calendar: calendar)
        XCTAssertEqual(dates.count, 3)
        let ref = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 18))!
        let streak = ReplayStreakCalculator.calculate(listeningDates: dates, referenceDate: ref, calendar: calendar)
        XCTAssertEqual(streak.currentStreakDays, 3)
        XCTAssertEqual(streak.longestStreakDays, 3)
        XCTAssertEqual(streak.activeDaysCount, 3)

        let summary = ReplaySummary(
            period: .thisMonth,
            label: "Dec 2026",
            songs: [
                ReplayRankedSong(song: Song(videoId: "a", title: "அஞ்சலி", artist: "AR"), ms: 60_000, plays: 2),
                ReplayRankedSong(song: Song(videoId: "b", title: "Starlight", artist: "Muse"), ms: 60_000, plays: 3),
            ]
        )
        let split = ReplayStreaksInsights.languageSplit(from: summary)
        XCTAssertEqual(split.tamil, 2)
        XCTAssertEqual(split.english, 3)
        XCTAssertEqual(split.other, 0)
    }

    func testAudioPipelineDiagnosticsFormatIncludesRouteAndLimit() {
        let stats = NerdStats.Snapshot(mimeType: "audio/eac3", bitrateKbps: 768, sampleRateHz: 48_000, channels: 6, bitDepth: nil, sourceName: "Test")
        var output = AudioOutputStatus.Snapshot()
        output.deviceName = "Wired Headphones"
        output.routeKind = .wired
        output.hardwareSampleRateHz = 48_000
        output.outputChannels = 2
        output.maximumOutputChannels = 2
        output.systemSpatialAudioEnabled = false

        let pipeline = AudioPipeline.build(stats: stats, output: output, dsp: .init())
        let report = AudioPipelineDiagnostics.format(
            pipeline: pipeline,
            output: output,
            stats: stats,
            appVersion: "1.0.4",
            build: "34",
            osVersion: "27.3"
        )
        XCTAssertTrue(report.contains("BitChord 1.0.4 (34) · iOS 27.3"))
        XCTAssertTrue(report.contains("Route: Wired Headphones (WIRED)"))
        XCTAssertTrue(report.contains("Format Flag: Dolby Atmos"))
        XCTAssertTrue(report.contains("Route Limit: Dolby Atmos downmixed to stereo on this route"))
    }

    func testLyricsShareCardRendersThemesAndSleepTimerFadeOptions() async {
        let request = LyricsShareRequest(
            song: Song(videoId: "ly1", title: "Lighthouse", artist: "BitChord"),
            artworkUrl: nil,
            lines: [LyricsShareLine(text: "Keep the signal clear", subText: nil)]
        )
        let artworkCard = await LyricsShareCard.render(request: request, story: false, theme: .artwork, loader: { _ in nil })
        let ivoryCard = await LyricsShareCard.render(request: request, story: false, theme: .ivory, loader: { _ in nil })
        XCTAssertGreaterThan(artworkCard.size.width, 0)
        XCTAssertGreaterThan(ivoryCard.size.height, 0)

        var seenThemes: [LyricsShareTheme] = []
        let model = LyricsShareModel(theme: .artwork, draw: { _, theme in
            seenThemes.append(theme)
            return UIImage()
        })
        await model.render()
        await model.selectTheme(.vibrant)
        XCTAssertEqual(model.theme, .vibrant)
        XCTAssertEqual(seenThemes, [.artwork, .vibrant])

        XCTAssertEqual(SleepTimer.fadeOptionsSeconds, [0, 15, 30])
        let timer = SleepTimer()
        timer.fadeDurationMs = 15_000
        XCTAssertEqual(timer.fadeDurationMs, 15_000)
        XCTAssertEqual(SleepTimer.calculateFadeVolume(remainingMs: 7_500, fadeDurationMs: 15_000, fadeEnabled: true), 0.5, accuracy: 0.001)
        XCTAssertEqual(SleepTimer.calculateFadeVolume(remainingMs: 7_500, fadeDurationMs: 0, fadeEnabled: false), 1.0, accuracy: 0.001)
    }

    func testLyricsShareModelIgnoresStaleRenderAfterThemeChange() async {
        var continuations: [CheckedContinuation<UIImage?, Never>] = []
        let model = LyricsShareModel(theme: .artwork, draw: { _, _ in
            await withCheckedContinuation { continuation in
                continuations.append(continuation)
            }
        })

        let first = Task { await model.render() }
        while continuations.count < 1 { await Task.yield() }

        let second = Task { await model.selectTheme(.midnight) }
        while continuations.count < 2 { await Task.yield() }

        let newImage = UIImage()
        continuations[1].resume(returning: newImage)
        await second.value
        XCTAssertTrue(model.card === newImage)
        XCTAssertFalse(model.failed)

        // Older render finishes last as failure — must not overwrite newer card or set failed.
        continuations[0].resume(returning: nil)
        await first.value
        XCTAssertTrue(model.card === newImage)
        XCTAssertFalse(model.failed)
    }
}
