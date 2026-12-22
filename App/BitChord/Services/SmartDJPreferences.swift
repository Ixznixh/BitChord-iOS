import AVFoundation
import Foundation
import Observation
import PlaybackQueue

/// Controls when Smart DJ voice commentary is allowed to speak (battery & etiquette friendly).
public enum SmartDJVoiceMode: String, CaseIterable, Codable, Hashable, Sendable {
    case foregroundOnly = "Foreground only"
    case headphonesOrForeground = "Headphones or foreground"
    case always = "Always"
    case off = "Off"

    public func allowsSpeaking(isInForeground: Bool, hasHeadphonesOutput: Bool) -> Bool {
        switch self {
        case .foregroundOnly: return isInForeground
        case .headphonesOrForeground: return isInForeground || hasHeadphonesOutput
        case .always: return true
        case .off: return false
        }
    }
}

/// Lightweight, local-only preferences for Smart DJ 3.0 (never modifies Build 23's `AppSettings`).
@MainActor
@Observable
final class SmartDJPreferences {
    static let shared = SmartDJPreferences()

    private static let voiceModeKey = "smart_dj_voice_mode_v2"
    private static let defaultVibeKey = "smart_dj_default_vibe_v2"
    private static let selectedMixKey = "smart_dj_mix_v3"
    private static let personalityKey = "smart_dj_personality_v3"
    private static let frequencyKey = "smart_dj_frequency_v3"
    private static let discoveryBalanceKey = "smart_dj_discovery_balance_v3"

    private let defaults: UserDefaults

    var voiceMode: SmartDJVoiceMode {
        didSet { defaults.set(voiceMode.rawValue, forKey: Self.voiceModeKey) }
    }

    var defaultVibe: SmartDJVibe {
        didSet { defaults.set(defaultVibe.rawValue, forKey: Self.defaultVibeKey) }
    }

    var selectedMix: SmartDJMix {
        didSet { defaults.set(selectedMix.rawValue, forKey: Self.selectedMixKey) }
    }

    var personality: SmartDJPersonality {
        didSet { defaults.set(personality.rawValue, forKey: Self.personalityKey) }
    }

    var announcementFrequency: SmartDJAnnouncementFrequency {
        didSet { defaults.set(announcementFrequency.rawValue, forKey: Self.frequencyKey) }
    }

    /// 0.0 (Familiar favourites) … 1.0 (Fresh discovery).
    var discoveryBalance: Double {
        didSet {
            let clamped = max(0, min(1, discoveryBalance))
            if discoveryBalance != clamped { discoveryBalance = clamped; return }
            defaults.set(clamped, forKey: Self.discoveryBalanceKey)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        voiceMode = defaults.string(forKey: Self.voiceModeKey).flatMap(SmartDJVoiceMode.init(rawValue:)) ?? .headphonesOrForeground
        defaultVibe = defaults.string(forKey: Self.defaultVibeKey).flatMap(SmartDJVibe.init(rawValue:)) ?? .mix
        selectedMix = defaults.string(forKey: Self.selectedMixKey).flatMap(SmartDJMix.init(rawValue:)) ?? SmartDJMix.suggested()
        personality = defaults.string(forKey: Self.personalityKey).flatMap(SmartDJPersonality.init(rawValue:)) ?? .friendly
        announcementFrequency = defaults.string(forKey: Self.frequencyKey).flatMap(SmartDJAnnouncementFrequency.init(rawValue:)) ?? .everyFewTracks
        if defaults.object(forKey: Self.discoveryBalanceKey) != nil {
            discoveryBalance = max(0, min(1, defaults.double(forKey: Self.discoveryBalanceKey)))
        } else {
            discoveryBalance = 0.45
        }
    }

    static func hasHeadphonesOutput(session: AVAudioSession = .sharedInstance()) -> Bool {
        let headphonePorts: Set<AVAudioSession.Port> = [
            .headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .usbAudio, .airPlay
        ]
        return session.currentRoute.outputs.contains { headphonePorts.contains($0.portType) }
    }
}
