import XCTest
@testable import Automix

final class Automix2Tests: XCTestCase {
    func testHarmonicCompatibilityCheckMatchesFifthsAndTones() {
        XCTAssertTrue(TransitionPlanner.isHarmonicallyCompatible("C major", "G major"))
        XCTAssertTrue(TransitionPlanner.isHarmonicallyCompatible("C major", "D major"))
        XCTAssertFalse(TransitionPlanner.isHarmonicallyCompatible("C major", "F♯ major"))
    }

    func testOptionalHarmonicMatchingGatesAndUnlocksPhraseSwitchBlend() {
        // Two 126 BPM tracks with contrasting keys ("C" vs "F#") and full WSOLA phrases/beats.
        let beats = (0..<120).map { Double($0) * (60.0 / 126.0) }
        let downbeats = stride(from: 0, to: beats.count, by: 4).map { beats[$0] }
        let outgoing = TrackAnalysis(
            status: TrackAnalysis.statusReady,
            trackId: "out-1",
            duration: 180,
            bpm: 126,
            beatInterval: 60.0 / 126.0,
            beatConfidence: 0.9,
            downbeats: downbeats,
            phraseBoundaries: downbeats,
            firstBeat: 0,
            key: "C major",
            keyConfidence: 0.85,
            audibleStartTime: 0,
            contentEndTime: 180,
            outroStartTime: 164,
            mixOutTime: 170,
            mixOutCandidates: [MixCandidate(time: 176, score: 0.95, type: "outro_start")],
            energyCurve: stride(from: 0.0, through: 180.0, by: 1.0).map { EnergySample(time: $0, energy: 0.7) }
        )
        let incoming = TrackAnalysis(
            status: TrackAnalysis.statusReady,
            trackId: "in-1",
            duration: 180,
            bpm: 126,
            beatInterval: 60.0 / 126.0,
            beatConfidence: 0.9,
            downbeats: downbeats,
            phraseBoundaries: downbeats,
            firstBeat: 0,
            key: "F♯ major",
            keyConfidence: 0.85,
            audibleStartTime: 0,
            introEndTime: 16,
            contentEndTime: 180,
            mixInTime: 16,
            mixInCandidates: [MixCandidate(time: 16, score: 0.95, type: "main_drop")],
            energyCurve: stride(from: 0.0, through: 180.0, by: 1.0).map { EnergySample(time: $0, energy: 0.7) }
        )

        let strictPlan = TransitionPlanner.plan(
            analysis: outgoing,
            nextAnalysis: incoming,
            duration: 180,
            mode: .smart,
            requireHarmonicMatch: true
        )
        XCTAssertNotEqual(strictPlan.reason, "before-phrase-switch")

        let permissivePlan = TransitionPlanner.plan(
            analysis: outgoing,
            nextAnalysis: incoming,
            duration: 180,
            mode: .smart,
            requireHarmonicMatch: false
        )
        XCTAssertEqual(permissivePlan.transitionStyle, .djBlend)
    }
}
