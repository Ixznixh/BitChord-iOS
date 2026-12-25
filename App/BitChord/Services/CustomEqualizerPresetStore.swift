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
    private static let deviceMapKey = "custom_equalizer_device_map_v1"
    private static let autoSwitchKey = "custom_equalizer_auto_switch_v1"

    private let defaults: UserDefaults
    private(set) var presets: [CustomEqualizerPreset] = []
    /// Maps an `AudioOutputStatus.Snapshot.activeDeviceId` UID to a saved preset's UUID.
    private(set) var devicePresetMap: [String: UUID] = [:]
    /// Automatically applies the assigned EQ preset when the active output device changes.
    var autoSwitchEnabled: Bool {
        didSet { defaults.set(autoSwitchEnabled, forKey: Self.autoSwitchKey) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.autoSwitchEnabled = defaults.object(forKey: Self.autoSwitchKey) as? Bool ?? true
        load()
    }

    @discardableResult
    func save(name: String, bandGainsDb: [Double], preampDb: Double = 0) -> CustomEqualizerPreset? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !bandGainsDb.isEmpty else { return nil }
        let preset = CustomEqualizerPreset(name: trimmed, bandGainsDb: bandGainsDb, preampDb: preampDb)
        if let idx = presets.firstIndex(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            let previousID = presets[idx].id
            presets[idx] = CustomEqualizerPreset(
                id: previousID,
                name: preset.name,
                bandGainsDb: preset.bandGainsDb,
                preampDb: preset.preampDb
            )
            persist()
            return presets[idx]
        } else {
            presets.append(preset)
        }
        persist()
        return preset
    }

    func delete(id: UUID) {
        presets.removeAll { $0.id == id }
        devicePresetMap = devicePresetMap.filter { $0.value != id }
        persist()
    }

    func replaceAll(_ items: [CustomEqualizerPreset]) {
        presets = items
        let validIDs = Set(items.map(\.id))
        devicePresetMap = devicePresetMap.filter { validIDs.contains($0.value) }
        persist()
    }

    func assign(presetID: UUID?, toDeviceID deviceID: String) {
        let trimmed = deviceID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let presetID, presets.contains(where: { $0.id == presetID }) {
            devicePresetMap[trimmed] = presetID
        } else {
            devicePresetMap.removeValue(forKey: trimmed)
        }
        persist()
    }

    func replaceDeviceMappings(_ mappings: [String: UUID]) {
        let validIDs = Set(presets.map(\.id))
        devicePresetMap = mappings.filter { !$0.key.isEmpty && validIDs.contains($0.value) }
        persist()
    }

    func preset(forDeviceID deviceID: String) -> CustomEqualizerPreset? {
        guard let id = devicePresetMap[deviceID] else { return nil }
        return presets.first { $0.id == id }
    }

    /// Standard 10-band octave center frequencies (31 Hz … 16 kHz) for `HeadphoneTuningProfile`.
    static let tenBandHz: [Double] = [31, 62, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]
    /// BitChord's 7-band manual equalizer center frequencies (60 Hz … 14 kHz).
    static let sevenBandHz: [Double] = [60, 150, 400, 1_000, 2_500, 6_000, 14_000]

    /// Converts a stored curve (7-band or 10-band) to the app's 7-band `[Float]` slider layout
    /// by interpolating on a logarithmic frequency axis (`log2(Hz)`).
    static func sevenBandFloats(from gains: [Double], sourceFrequencies: [Double]? = nil) -> [Float] {
        guard !gains.isEmpty else { return Array(repeating: 0, count: 7) }
        if gains.count == 7 && sourceFrequencies == nil {
            return gains.map { Float(max(-12, min(12, $0))) }
        }
        if gains.count == 1 {
            let value = Float(max(-12, min(12, gains[0])))
            return Array(repeating: value, count: 7)
        }
        let freqs: [Double]
        if let sourceFrequencies, sourceFrequencies.count == gains.count {
            freqs = sourceFrequencies
        } else if gains.count == tenBandHz.count {
            freqs = tenBandHz
        } else {
            // Evenly spaced across log2(31...16000) when an arbitrary count is passed.
            let minLog = log2(31.0)
            let maxLog = log2(16_000.0)
            let step = (maxLog - minLog) / Double(gains.count - 1)
            freqs = (0..<gains.count).map { pow(2.0, minLog + Double($0) * step) }
        }
        let paired = zip(freqs, gains).sorted { $0.0 < $1.0 }
        let sortedFreqs = paired.map(\.0)
        let sortedGains = paired.map(\.1)
        return sevenBandHz.map { targetHz in
            let targetLog = log2(targetHz)
            if targetHz <= sortedFreqs[0] {
                return Float(max(-12, min(12, sortedGains[0])))
            }
            if targetHz >= sortedFreqs[sortedFreqs.count - 1] {
                return Float(max(-12, min(12, sortedGains[sortedGains.count - 1])))
            }
            for idx in 1..<sortedFreqs.count {
                if targetHz <= sortedFreqs[idx] {
                    let loLog = log2(sortedFreqs[idx - 1])
                    let hiLog = log2(sortedFreqs[idx])
                    let t = hiLog > loLog ? (targetLog - loLog) / (hiLog - loLog) : 0
                    let value = sortedGains[idx - 1] + (sortedGains[idx] - sortedGains[idx - 1]) * t
                    return Float(max(-12, min(12, value)))
                }
            }
            return Float(max(-12, min(12, sortedGains[sortedGains.count - 1])))
        }
    }

    private func load() {
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([CustomEqualizerPreset].self, from: data) {
            presets = decoded
        } else {
            presets = []
        }
        if let data = defaults.data(forKey: Self.deviceMapKey),
           let decoded = try? JSONDecoder().decode([String: UUID].self, from: data) {
            let validIDs = Set(presets.map(\.id))
            devicePresetMap = decoded.filter { validIDs.contains($0.value) }
        } else {
            devicePresetMap = [:]
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(presets) {
            defaults.set(data, forKey: Self.storageKey)
        }
        if let mapData = try? JSONEncoder().encode(devicePresetMap) {
            defaults.set(mapData, forKey: Self.deviceMapKey)
        }
    }
}
