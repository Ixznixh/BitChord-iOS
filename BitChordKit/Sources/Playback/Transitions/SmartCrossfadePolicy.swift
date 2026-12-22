import Foundation

/// Available Smart Crossfade duration presets (0 = Off).
public enum CrossfadePreset: Int, CaseIterable, Identifiable, Sendable {
    case off = 0
    case two = 2
    case four = 4
    case six = 6
    case eight = 8
    case ten = 10
    case twelve = 12

    public var id: Int { rawValue }
    public var label: String { rawValue == 0 ? "Off" : "\(rawValue)s" }
}

/// Pure policy deciding the effective crossfade duration without touching active audio decks.
public enum SmartCrossfadePolicy {
    public static func effectiveDurationSeconds(
        selectedSeconds: Int,
        autoEnabled: Bool,
        isRepeatOne: Bool,
        shouldConserveBattery: Bool,
        currentTitle: String,
        nextTitle: String
    ) -> Int {
        if isRepeatOne || shouldConserveBattery { return 0 }
        if !autoEnabled { return max(0, min(12, selectedSeconds)) }

        let combined = (currentTitle + " " + nextTitle).lowercased()
        let energeticTokens = ["party", "dance", "remix", "edm", "club", "kuthu", "mass", "beat", "workout"]
        let calmTokens = ["lofi", "chill", "ambient", "acoustic", "sleep", "slow", "rain", "melody"]
        if energeticTokens.contains(where: { combined.contains($0) }) { return 4 }
        if calmTokens.contains(where: { combined.contains($0) }) { return 8 }
        return 6
    }
}
