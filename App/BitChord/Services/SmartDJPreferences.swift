import AVFoundation
import BitChordCore
import Foundation
import Observation
import PlaybackQueue

/// On-device mood chips for Smart DJ v3 (biases selection toward matching tracks while falling
/// back cleanly to full listening history if nothing matches).
public enum SmartDJMood: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case all = "All"
    case lateNight = "Late Night"
    case workout = "Workout"
    case tamilHits = "Tamil Hits"
    case chill = "Chill"
    case throwbacks = "Throwbacks"

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .all: return "sparkles"
        case .lateNight: return "moon.stars.fill"
        case .workout: return "flame.fill"
        case .tamilHits: return "music.note.list"
        case .chill: return "wind"
        case .throwbacks: return "clock.arrow.circlepath"
        }
    }

    public func matches(song: Song) -> Bool {
        let text = (song.title + " " + song.artist + " " + (song.albumName ?? "")).lowercased()
        switch self {
        case .all:
            return true
        case .tamilHits:
            if SmartDJLanguageHint.detect(in: song.title + " " + song.artist) == .tamil { return true }
            return Self.tamilKeywords.contains { text.contains($0) }
        case .lateNight:
            return Self.lateNightKeywords.contains { text.contains($0) }
        case .workout:
            return Self.workoutKeywords.contains { text.contains($0) }
        case .chill:
            return Self.chillKeywords.contains { text.contains($0) }
        case .throwbacks:
            return Self.throwbackKeywords.contains { text.contains($0) }
        }
    }

    public var announcementText: String {
        switch self {
        case .all: return "Switching Smart DJ back to your full mix."
        case .lateNight: return "Setting the mood to Late Night."
        case .workout: return "Turning up the energy for Workout."
        case .tamilHits: return "Focusing your mix on Tamil Hits."
        case .chill: return "Keeping things smooth and chill."
        case .throwbacks: return "Spinning some throwbacks."
        }
    }

    private static let tamilKeywords = [
        "tamil", "anirudh", "rahman", "harris", "yuvan", "ilayaraja", "ilaiyaraaja",
        "santhosh narayanan", "gv prakash", "sai abhyankkar", "kollywood", "gana"
    ]
    private static let lateNightKeywords = [
        "night", "midnight", "slowed", "reverb", "lofi", "lo-fi", "dream", "moon", "rain", "sleep", "acoustic"
    ]
    private static let workoutKeywords = [
        "phonk", "gym", "workout", "bass", "remix", "beast", "fire", "mass", "anthem", "bgm", "theme", "trap"
    ]
    private static let chillKeywords = [
        "chill", "lofi", "lo-fi", "unplugged", "acoustic", "piano", "instrumental", "melody", "soft", "ambient", "calm"
    ]
    private static let throwbackKeywords = [
        "90s", "80s", "2000s", "classic", "retro", "old", "evergreen", "nostalgia", "throwback", "vintage"
    ]
}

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

/// Lightweight, local-only preferences for Smart DJ v2/v3 (never modifies Build 23's `AppSettings`).
@MainActor
@Observable
final class SmartDJPreferences {
    static let shared = SmartDJPreferences()

    private static let voiceModeKey = "smart_dj_voice_mode_v2"
    private static let defaultVibeKey = "smart_dj_default_vibe_v2"
    private static let selectedMoodKey = "smart_dj_mood_v3"

    private let defaults: UserDefaults

    var voiceMode: SmartDJVoiceMode {
        didSet { defaults.set(voiceMode.rawValue, forKey: Self.voiceModeKey) }
    }

    var defaultVibe: SmartDJVibe {
        didSet { defaults.set(defaultVibe.rawValue, forKey: Self.defaultVibeKey) }
    }

    var selectedMood: SmartDJMood {
        didSet { defaults.set(selectedMood.rawValue, forKey: Self.selectedMoodKey) }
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
        if let raw = defaults.string(forKey: Self.selectedMoodKey),
           let parsed = SmartDJMood(rawValue: raw) {
            selectedMood = parsed
        } else {
            selectedMood = .all
        }
    }

    static func hasHeadphonesOutput(session: AVAudioSession = .sharedInstance()) -> Bool {
        let headphonePorts: Set<AVAudioSession.Port> = [
            .headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .usbAudio, .airPlay
        ]
        return session.currentRoute.outputs.contains { headphonePorts.contains($0.portType) }
    }
}
