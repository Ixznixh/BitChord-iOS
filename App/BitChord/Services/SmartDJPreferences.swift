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

/// Lightweight, local-only preferences for Smart DJ v2 (never modifies Build 23's `AppSettings`).
@MainActor
@Observable
final class SmartDJPreferences {
    static let shared = SmartDJPreferences()

    private static let voiceModeKey = "smart_dj_voice_mode_v2"
    private static let defaultVibeKey = "smart_dj_default_vibe_v2"

    private let defaults: UserDefaults

    var voiceMode: SmartDJVoiceMode {
        didSet { defaults.set(voiceMode.rawValue, forKey: Self.voiceModeKey) }
    }

    var defaultVibe: SmartDJVibe {
        didSet { defaults.set(defaultVibe.rawValue, forKey: Self.defaultVibeKey) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let raw = defaults.string(forKey: Self.voiceModeKey),
           let parsed = SmartDJVoiceMode(rawValue: raw) {
            voiceMode = parsed
        } else {
            voiceMode = .headphonesOrForeground
        }
        if let raw = defaults.string(forKey: Self.defaultVibeKey),
           let parsed = SmartDJVibe(rawValue: raw) {
            defaultVibe = parsed
        } else {
            defaultVibe = .mix
        }
    }

    static func hasHeadphonesOutput(session: AVAudioSession = .sharedInstance()) -> Bool {
        let headphonePorts: Set<AVAudioSession.Port> = [
            .headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .usbAudio, .airPlay
        ]
        return session.currentRoute.outputs.contains { headphonePorts.contains($0.portType) }
    }
}
