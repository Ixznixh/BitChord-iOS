import XCTest
@testable import Lyrics

final class KaraokeLyrics2Tests: XCTestCase {
    func testTTMLPreservesIntraWordSyllableTimingsAndPacing() throws {
        let ttml = """
        <tt xmlns="http://www.w3.org/ns/ttml" itunes:timing="Word" xml:lang="en">
          <body><div>
            <p begin="10.000" end="12.000" ttm:agent="v1">
              <span begin="10.000" end="10.100">e</span><span begin="10.100" end="12.000">nough</span>
            </p>
          </div></body>
        </tt>
        """
        let lines = TTMLLyrics.parse(ttml).sung
        let line = try XCTUnwrap(lines.first)
        let word = try XCTUnwrap(line.words.first)
        XCTAssertEqual(word.text, "enough")
        // Semantic word equality remains backwards compatible with callers constructing whole words.
        XCTAssertEqual(word, LyricWord(startMs: 10_000, endMs: 12_000, text: "enough"))
        XCTAssertEqual(word.syllables.count, 2)
        XCTAssertEqual(word.syllables[0], LyricSyllable(startMs: 10_000, endMs: 10_100, text: "e"))
        XCTAssertEqual(word.syllables[1], LyricSyllable(startMs: 10_100, endMs: 12_000, text: "nough"))

        // At 10_100 ms, the fast opening syllable "e" is completely revealed (1.0 chars),
        // rather than linear 5% * 6 = 0.3 chars.
        XCTAssertEqual(line.revealedChars(10_100), 1.0, accuracy: 0.01)
        // Halfway through "nough" (11_050 ms), half of its 5 chars have revealed (1 + 2.5 = 3.5).
        XCTAssertEqual(line.revealedChars(11_050), 3.5, accuracy: 0.05)
    }

    func testMultilingualTamilAndHindiSyllablesPreserveUTF16Indices() {
        let tamilWord = LyricWord(
            startMs: 1_000,
            endMs: 2_200,
            text: "காதல்",
            syllables: [
                LyricSyllable(startMs: 1_000, endMs: 1_300, text: "கா"),
                LyricSyllable(startMs: 1_300, endMs: 2_200, text: "தல்"),
            ]
        )
        let hindiWord = LyricWord(
            startMs: 2_300,
            endMs: 3_300,
            text: "दिल",
            syllables: [
                LyricSyllable(startMs: 2_300, endMs: 2_700, text: "दि"),
                LyricSyllable(startMs: 2_700, endMs: 3_300, text: "ल"),
            ]
        )
        let line = LyricLine(timeMs: 1_000, text: "காதல் दिल", words: [tamilWord, hindiWord])
        XCTAssertEqual(line.revealedChars(1_300), Float("கா".utf16.count), accuracy: 0.01)
        XCTAssertEqual(line.revealedChars(3_300), Float("காதல் दिल".utf16.count), accuracy: 0.01)
    }

    func testClockJumpRewindsShortBackwardSeekWithinDiscontinuityWindow() {
        var reconciler = LyricClockReconciler(initialReportedMs: 10_000, initialObservedAtMs: 0, initialPlaying: true)
        // User taps a line only 700 ms earlier (inside seekDiscontinuityMs = 1250).
        let jumped = reconciler.jump(to: 9_300, observedAtMs: 500, isPlaying: true)
        XCTAssertEqual(jumped, 9_300)
        // Subsequent progress from the sought position advances normally.
        let next = reconciler.reconcile(displayedMs: 9_300, reportedMs: 9_750, observedAtMs: 950, isPlaying: true, playbackRate: 1.0)
        XCTAssertEqual(next, 9_750)
    }

    func testClockReconcileRespectsPlaybackRate() {
        var reconciler = LyricClockReconciler(initialReportedMs: 10_000, initialObservedAtMs: 0, initialPlaying: true)
        // At 1.5x speed, 1000 ms of wall time advances the song ~1500 ms cleanly without false seek resets.
        let next = reconciler.reconcile(displayedMs: 11_500, reportedMs: 11_480, observedAtMs: 1_000, isPlaying: true, playbackRate: 1.5)
        XCTAssertEqual(next, 11_500)
        XCTAssertTrue(reconciler.isAdvancing)
    }
}
