import Foundation
import Observation

/// Lightweight Wi-Fi + charging smart-caching policy and storage formatting helpers.
@MainActor
@Observable
final class SmartCachePolicy {
    static let shared = SmartCachePolicy()
    private static let wifiOnlyKey = "smart_cache_wifi_only_v1"

    private let defaults: UserDefaults

    var wifiOnlySmartCache: Bool {
        didSet { defaults.set(wifiOnlySmartCache, forKey: Self.wifiOnlyKey) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.wifiOnlySmartCache = defaults.object(forKey: Self.wifiOnlyKey) as? Bool ?? false
    }

    /// Pure decision rule for background speculative caching (never blocks active playback).
    nonisolated static func allowsBackgroundCaching(
        isOnWifi: Bool,
        isCharging: Bool,
        lowPower: Bool,
        thermalState: ProcessInfo.ThermalState,
        wifiOnly: Bool
    ) -> Bool {
        guard !lowPower, thermalState != .serious, thermalState != .critical else { return false }
        if wifiOnly && !isOnWifi { return false }
        return isCharging || isOnWifi
    }

    /// Human-readable binary byte size (`"12.4 MB"`, `"1.2 GB"`, `"0 KB"`).
    nonisolated static func formatBytes(_ bytes: Int64) -> String {
        let clamped = max(bytes, 0)
        if clamped < 1_024 * 1_024 {
            return "\(clamped / 1_024) KB"
        }
        let mb = Double(clamped) / (1_024 * 1_024)
        if mb < 1_024 {
            return String(format: "%.1f MB", locale: Locale(identifier: "en_US_POSIX"), mb)
        }
        return String(format: "%.2f GB", locale: Locale(identifier: "en_US_POSIX"), mb / 1_024)
    }

    /// Computes total allocated regular file size under `directory` (safe off the main actor).
    nonisolated static func directorySize(at directory: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
        }
        return total
    }
}
