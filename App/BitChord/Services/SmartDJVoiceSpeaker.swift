import AVFoundation
import BitChordCore
import Foundation
import PlaybackQueue

/// Protocol seam around `AVSpeechSynthesizer` so commentary lifecycle, ducking, cancellation and
/// interruption recovery are unit-testable without real audio hardware.
@MainActor
protocol SmartDJSpeechBackend: AnyObject {
    var isSpeaking: Bool { get }
    var onEvent: ((SmartDJSpeechEvent) -> Void)? { get set }
    func speak(_ text: String, language: String)
    func stopImmediately()
}

enum SmartDJSpeechEvent: Equatable, Sendable {
    case started
    case finished
    case cancelled
}

/// Real on-device `AVSpeechSynthesizer` backend sharing BitChord's existing `.playback` audio
/// session (`usesApplicationAudioSession = true`). Never modifies audio session category, mode,
/// options, sample rate, or DSP, and never requests microphone permission.
@MainActor
private final class SystemSpeechBackend: NSObject, SmartDJSpeechBackend, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    var onEvent: ((SmartDJSpeechEvent) -> Void)?

    override init() {
        super.init()
        synthesizer.usesApplicationAudioSession = true
        synthesizer.delegate = self
    }

    var isSpeaking: Bool { synthesizer.isSpeaking }

    func speak(_ text: String, language: String) {
        synthesizer.usesApplicationAudioSession = true
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
            ?? AVSpeechSynthesisVoice(language: "en-IN")
            ?? AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.96
        utterance.volume = 0.92
        synthesizer.speak(utterance)
    }

    func stopImmediately() {
        guard synthesizer.isSpeaking else { return }
        synthesizer.stopSpeaking(at: .immediate)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.onEvent?(.started) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.onEvent?(.finished) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.onEvent?(.cancelled) }
    }
}

/// Isolated Smart DJ voice commentary controller.
///
/// - Lazily creates `AVSpeechSynthesizer` only when actually speaking (zero overhead when off).
/// - Shares the app's existing `.playback` `AVAudioSession` so Bluetooth/AirPods, lock-screen
///   controls, and background playback continue uninterrupted.
/// - Smoothly ducks music volume down to `duckLevel` during speech and restores to `1.0` when
///   commentary ends, is cancelled, Smart DJ is disabled, or an audio interruption begins.
/// - Never requests microphone permission or touches playback queue/resolution state.
@MainActor
final class SmartDJVoiceSpeaker {
    static let defaultDuckLevel: Float = 0.28

    private let makeBackend: (@MainActor () -> any SmartDJSpeechBackend)?
    private let applyDucking: (Float) -> Void
    private let observeInterruptions: Bool
    private var backend: (any SmartDJSpeechBackend)?
    nonisolated(unsafe) private var rampTask: Task<Void, Never>?
    nonisolated(unsafe) private var interruptionObserver: NSObjectProtocol?
    private(set) var currentDuckGain: Float = 1.0
    private(set) var isSpeaking = false
    private(set) var lastLanguage: String?

    init(
        makeBackend: (@MainActor () -> any SmartDJSpeechBackend)? = nil,
        applyDucking: @escaping (Float) -> Void,
        observeInterruptions: Bool = true
    ) {
        self.makeBackend = makeBackend
        self.applyDucking = applyDucking
        self.observeInterruptions = observeInterruptions
    }

    deinit {
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
        rampTask?.cancel()
    }

    func speak(_ message: String, languageHint: SmartDJLanguageHint? = nil) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            stop()
            return
        }
        let hint = languageHint ?? SmartDJLanguageHint.detect(in: trimmed)
        let language = hint.speechLanguage
        lastLanguage = language

        installInterruptionObserverIfNeeded()
        let activeBackend = ensureBackend()
        if activeBackend.isSpeaking {
            activeBackend.stopImmediately()
        }
        isSpeaking = true
        rampDucking(to: Self.defaultDuckLevel, durationMs: 200)
        activeBackend.speak(trimmed, language: language)
    }

    /// Cancels any active/pending commentary immediately and restores music volume to `1.0`.
    func stop() {
        isSpeaking = false
        rampTask?.cancel()
        rampTask = nil
        if let backend, backend.isSpeaking {
            backend.stopImmediately()
        }
        rampTask?.cancel()
        rampTask = nil
        setDuckGainImmediately(1.0)
    }

    private func ensureBackend() -> any SmartDJSpeechBackend {
        if let backend { return backend }
        let created = makeBackend?() ?? SystemSpeechBackend()
        created.onEvent = { [weak self] event in
            self?.handle(event)
        }
        backend = created
        return created
    }

    private func handle(_ event: SmartDJSpeechEvent) {
        switch event {
        case .started:
            isSpeaking = true
            rampDucking(to: Self.defaultDuckLevel, durationMs: 180)
        case .finished, .cancelled:
            guard isSpeaking else { return }
            isSpeaking = false
            rampDucking(to: 1.0, durationMs: 280)
        }
    }

    private func installInterruptionObserverIfNeeded() {
        guard observeInterruptions, interruptionObserver == nil else { return }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard let raw, let type = AVAudioSession.InterruptionType(rawValue: raw), type == .began else { return }
            MainActor.assumeIsolated {
                self?.stop()
            }
        }
    }

    private func setDuckGainImmediately(_ target: Float) {
        let clamped = max(0.05, min(1.0, target))
        currentDuckGain = clamped
        applyDucking(clamped)
    }

    private func rampDucking(to target: Float, durationMs: Int) {
        rampTask?.cancel()
        let clampedTarget = max(0.05, min(1.0, target))
        let start = currentDuckGain
        guard abs(clampedTarget - start) > 0.005 else {
            setDuckGainImmediately(clampedTarget)
            return
        }
        let steps = 8
        let stepNs = UInt64(max(1, durationMs / steps)) * 1_000_000
        rampTask = Task { [weak self] in
            for step in 1...steps {
                do {
                    try await Task.sleep(nanoseconds: stepNs)
                } catch {
                    return
                }
                guard let self, !Task.isCancelled else { return }
                let t = Float(step) / Float(steps)
                let gain = start + (clampedTarget - start) * t
                self.setDuckGainImmediately(gain)
            }
        }
    }
}
