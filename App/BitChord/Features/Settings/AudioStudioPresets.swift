import AudioDSP
import BitChordCore
import Foundation
import Observation
import PlaybackPolicy

/// Calibrated 7-band headphone profiles (`60`, `150`, `400`, `1k`, `2.5k`, `6k`, `14k` Hz),
/// intentionally separate from ``EqualizerPreset`` so BitChord's 16 canonical EQ presets remain exact.
enum HeadphoneTuning: String, CaseIterable, Hashable, Sendable, Identifiable {
    case inEar
    case studioOverEar
    case closedOverEar
    case openBackReference
    case vocalMonitor

    var id: String { rawValue }

    var label: String {
        switch self {
        case .inEar: return L10n.headphoneInEar
        case .studioOverEar: return L10n.headphoneStudioOverEar
        case .closedOverEar: return L10n.headphoneOverEarClosed
        case .openBackReference: return L10n.headphoneOpenBack
        case .vocalMonitor: return L10n.headphoneVocalStudio
        }
    }

    var bandsDb: [Float] {
        switch self {
        case .inEar: return [2.0, 1.0, -0.5, 1.5, 2.5, 2.0, 1.0]
        case .studioOverEar: return [1.0, 0.5, 0.0, 1.0, 2.0, 1.5, 0.5]
        case .closedOverEar: return [-2.0, -1.0, 0.5, 1.5, 2.0, 1.5, 0.5]
        case .openBackReference: return [2.5, 1.5, 0.0, 0.5, 0.5, 1.0, 1.5]
        case .vocalMonitor: return [-2.5, -1.0, 1.0, 3.5, 3.0, 1.5, -0.5]
        }
    }

    func matches(_ bands: [Float]) -> Bool {
        let normalized = EqualizerSettings.normalizedBands(bands)
        return zip(normalized, bandsDb).allSatisfy { abs($0 - $1) < 0.05 }
    }
}

struct CustomEqualizerPreset: Codable, Hashable, Sendable, Identifiable {
    let id: UUID
    var name: String
    var bandsDb: [Float]

    init(id: UUID = UUID(), name: String, bandsDb: [Float]) {
        self.id = id
        self.name = name
        self.bandsDb = EqualizerSettings.normalizedBands(bandsDb)
    }

    func matches(_ bands: [Float]) -> Bool {
        let normalized = EqualizerSettings.normalizedBands(bands)
        return zip(normalized, bandsDb).allSatisfy { abs($0 - $1) < 0.05 }
    }
}

/// Persistent store for user-created Audio Studio EQ curves.
@MainActor
@Observable
final class CustomEqualizerPresetStore {
    static let storageKey = "audio_studio_custom_presets"
    static let maxPresets = 24

    private(set) var presets: [CustomEqualizerPreset] = []
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    func save(name: String, bandsDb: [Float]) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let normalized = EqualizerSettings.normalizedBands(bandsDb)
        if let existingIndex = presets.firstIndex(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            presets[existingIndex].name = trimmed
            presets[existingIndex].bandsDb = normalized
        } else {
            presets.insert(CustomEqualizerPreset(name: trimmed, bandsDb: normalized), at: 0)
            if presets.count > Self.maxPresets {
                presets = Array(presets.prefix(Self.maxPresets))
            }
        }
        persist()
    }

    func delete(id: UUID) {
        presets.removeAll { $0.id == id }
        persist()
    }

    func matchingPreset(for bandsDb: [Float]) -> CustomEqualizerPreset? {
        presets.first { $0.matches(bandsDb) }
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

/// Honest live signal summary derived strictly from measured decoder & route state.
@MainActor
enum AudioStudioSignalSummary {
    static func line(player: PlayerController, output: AudioOutputStatus.Snapshot = AudioOutputStatus.shared.current, accountName: String?) -> String {
        let snapshot = PlayerQuality.snapshot(player: player)
        let routeName = PlayerOutputLabel.activeName(of: output.outputs, accountName: accountName)
        if let signalLine = PlayerNerdStatsText.line(snapshot) {
            return "\(signalLine) · \(routeName)"
        }
        if let stream = player.currentStream {
            return "\(PlayerNerdStatsText.sourceName(of: stream)) · \(routeName)"
        }
        return "\(L10n.audioStudioIdle) · \(routeName)"
    }
}
