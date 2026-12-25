import BitChordCore
import Foundation

/// One-tap crossfade / Automix transition presets mapped directly onto existing `AppSettings`.
enum TransitionPreset: String, CaseIterable, Identifiable, Sendable {
    case off = "Off"
    case cut = "Tight"
    case smooth = "Smooth"
    case beatMatch = "Beat-Match"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .off: return "stop.circle"
        case .cut: return "scissors"
        case .smooth: return "water.waves"
        case .beatMatch: return "sparkles"
        }
    }

    @MainActor
    static func current(settings: AppSettings) -> TransitionPreset {
        if settings.smartFadeEnabled { return .beatMatch }
        if settings.crossfadeSeconds > 0 { return .smooth }
        if settings.skipSilence { return .cut }
        return .off
    }

    @MainActor
    func apply(to settings: AppSettings) {
        switch self {
        case .off:
            settings.smartFadeEnabled = false
            settings.crossfadeSeconds = 0
            settings.skipSilence = false
        case .cut:
            settings.smartFadeEnabled = false
            settings.crossfadeSeconds = 0
            settings.skipSilence = true
        case .smooth:
            settings.smartFadeEnabled = false
            if settings.crossfadeSeconds == 0 {
                settings.crossfadeSeconds = 6
            }
        case .beatMatch:
            settings.smartFadeEnabled = true
            settings.automixPerformanceMode = .balanced
        }
    }
}
