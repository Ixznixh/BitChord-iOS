import BitChordCore
import XCTest
@testable import BitChord

@MainActor
final class AutoMixSettingsTests: XCTestCase {
    func testAutoMixModeBridgesOffCrossfadeAndSmartCleanly() {
        let suite = "automix.mode.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults, credentials: InMemoryCredentialStore())
        XCTAssertEqual(settings.automixMode, .off)
        XCTAssertTrue(settings.automixHarmonicMatching)

        settings.automixMode = .crossfade
        XCTAssertFalse(settings.smartFadeEnabled)
        XCTAssertEqual(settings.crossfadeSeconds, 5)
        XCTAssertEqual(settings.automixMode, .crossfade)

        settings.crossfadeSeconds = 9
        XCTAssertEqual(settings.automixMode, .crossfade)

        settings.automixMode = .smart
        XCTAssertTrue(settings.smartFadeEnabled)
        XCTAssertEqual(settings.crossfadeSeconds, 9, "smart mode keeps fallback crossfade duration intact")
        XCTAssertEqual(settings.automixMode, .smart)

        settings.automixMode = .off
        XCTAssertFalse(settings.smartFadeEnabled)
        XCTAssertEqual(settings.crossfadeSeconds, 0)
        XCTAssertEqual(settings.automixMode, .off)
    }
}
