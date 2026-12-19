import AVFoundation
import BitChordCore
import PlaybackQueue
import XCTest
@testable import BitChord

@MainActor
final class SmartDJVoiceSpeakerTests: XCTestCase {

    private final class FakeSpeechBackend: SmartDJSpeechBackend {
        var isSpeaking = false
        var onEvent: ((SmartDJSpeechEvent) -> Void)?
        var spoken: [(text: String, language: String)] = []
        var stopCount = 0

        func speak(_ text: String, language: String) {
            isSpeaking = true
            spoken.append((text, language))
            onEvent?(.started)
        }

        func stopImmediately() {
            stopCount += 1
            guard isSpeaking else { return }
            isSpeaking = false
            onEvent?(.cancelled)
        }

        func finish() {
            isSpeaking = false
            onEvent?(.finished)
        }
    }

    func testBackendIsCreatedLazilyOnlyWhenSpeaking() {
        var created = 0
        var gains: [Float] = []
        let speaker = SmartDJVoiceSpeaker(
            makeBackend: {
                created += 1
                return FakeSpeechBackend()
            },
            applyDucking: { gains.append($0) },
            observeInterruptions: false
        )

        XCTAssertEqual(created, 0)
        speaker.stop()
        XCTAssertEqual(created, 0, "Stopping an unused speaker must never allocate AVSpeechSynthesizer")
        XCTAssertEqual(gains.last, 1.0)
    }

    func testSpeakDucksAndFinishRestoresVolume() async {
        let backend = FakeSpeechBackend()
        var lastGain: Float = 1.0
        let speaker = SmartDJVoiceSpeaker(
            makeBackend: { backend },
            applyDucking: { lastGain = $0 },
            observeInterruptions: false
        )

        speaker.speak("Starting the set with Vaseegara.", languageHint: .tamil)
        XCTAssertEqual(backend.spoken.count, 1)
        XCTAssertEqual(backend.spoken.first?.language, "ta-IN")
        try? await Task.sleep(for: .milliseconds(320))
        XCTAssertLessThan(lastGain, 0.5, "Music should be ducked while DJ commentary is speaking")

        backend.finish()
        try? await Task.sleep(for: .milliseconds(420))
        XCTAssertEqual(lastGain, 1.0, accuracy: 0.01)
        XCTAssertFalse(speaker.isSpeaking)
    }

    func testStopCancelsImmediatelyAndRestoresFullVolume() async {
        let backend = FakeSpeechBackend()
        var lastGain: Float = 1.0
        let speaker = SmartDJVoiceSpeaker(
            makeBackend: { backend },
            applyDucking: { lastGain = $0 },
            observeInterruptions: false
        )

        speaker.speak("Keeping the mix going.", languageHint: .latin)
        try? await Task.sleep(for: .milliseconds(250))
        XCTAssertLessThan(lastGain, 0.5)

        speaker.stop()
        XCTAssertEqual(backend.stopCount, 1)
        XCTAssertFalse(speaker.isSpeaking)
        XCTAssertEqual(lastGain, 1.0)
    }

    func testAudioInterruptionCancelsSpeechAndRestoresVolume() async {
        let backend = FakeSpeechBackend()
        var lastGain: Float = 1.0
        let speaker = SmartDJVoiceSpeaker(
            makeBackend: { backend },
            applyDucking: { lastGain = $0 },
            observeInterruptions: true
        )

        speaker.speak("Here's your next track.", languageHint: .latin)
        try? await Task.sleep(for: .milliseconds(250))
        XCTAssertTrue(speaker.isSpeaking)

        NotificationCenter.default.post(
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]
        )
        try? await Task.sleep(for: .milliseconds(80))

        XCTAssertFalse(speaker.isSpeaking)
        XCTAssertEqual(lastGain, 1.0)
    }
}
