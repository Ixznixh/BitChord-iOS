import Foundation
import Observation

/// A user-saved 10-band equalizer preset persisted locally in `UserDefaults`.
public struct CustomEqualizerPreset: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// Band gains in dB, clamped to `-12...12`.
    public var bandGainsDb: [Double]
    public var preampDb: Double

    public init(id: UUID = UUID(), name: String, bandGainsDb: [Double], preampDb: Double = 0) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.bandGainsDb = bandGainsDb.map { max(-12, min(12, $0)) }
        self.preampDb = max(-12, min(12, preampDb))
    }
}

/// Built-in calibrated headphone tuning curves (pure preset data, never alters the render tap).
public enum HeadphoneTuningProfile: String, CaseIterable, Identifiable, Sendable {
    case studioFlat = "Studio Flat"
    case airPodsBalanced = "AirPods Balanced"
    case bassBoost = "Bass Boost"
    case vocalClarity = "Vocal Clarity"
    case lateNight = "Late Night"

    public var id: String { rawValue }

    /// 10-band gains in dB (31 Hz … 16 kHz).
    public var bandGainsDb: [Double] {
        switch self {
        case .studioFlat:      return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .airPodsBalanced: return [1.5, 1.0, 0.0, -0.5, 0.0, 1.0, 1.5, 1.0, 0.5, 0.0]
        case .bassBoost:       return [4.5, 4.0, 2.5, 1.0, 0.0, 0.0, 0.0, 0.5, 1.0, 1.0]
        case .vocalClarity:    return [-1.0, -0.5, 0.0, 1.0, 2.5, 3.0, 2.0, 1.0, 0.0, -0.5]
        case .lateNight:       return [2.0, 1.5, 0.5, 0.0, -0.5, -0.5, -1.0, -1.5, -2.0, -2.5]
        }
    }

    public var recommendedPreampDb: Double {
        let peak = bandGainsDb.max() ?? 0
        return peak > 0 ? -min(peak, 6) : 0
    }
}

/// Local store for user-defined EQ presets.
@MainActor
@Observable
final class CustomEqualizerPresetStore {
    static let shared = CustomEqualizerPresetStore()
    private static let storageKey = "custom_equalizer_presets_v1"

    private let defaults: UserDefaults
    private(set) var presets: [CustomEqualizerPreset] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    @discardableResult
    func save(name: String, bandGainsDb: [Double], preampDb: Double = 0) -> CustomEqualizerPreset? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !bandGainsDb.isEmpty else { return nil }
        let preset = CustomEqualizerPreset(name: trimmed, bandGainsDb: bandGainsDb, preampDb: preampDb)
        if let idx = presets.firstIndex(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            presets[idx] = preset
        } else {
            presets.append(preset)
        }
        persist()
        return preset
    }

    func delete(id: UUID) {
        presets.removeAll { $0.id == id }
        persist()
    }

    func replaceAll(_ items: [CustomEqualizerPreset]) {
        presets = items
        persist()
    }

    private func load() {
        guard let data = defaults.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([CustomEqualizerPreset].self, from: data) else {
            presets = []
            return
        }
        presets = decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(presets) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
