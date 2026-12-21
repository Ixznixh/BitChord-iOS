import Foundation
import Darwin

/// Dominant colors extracted from album artwork in the main app and cached for the widget's
/// adaptive gradient background.
struct WidgetPaletteColors: Codable, Hashable {
    var primaryRed: Double
    var primaryGreen: Double
    var primaryBlue: Double
    var secondaryRed: Double
    var secondaryGreen: Double
    var secondaryBlue: Double

    /// Neutral dark fallback when artwork is unavailable.
    static let fallback = WidgetPaletteColors(
        primaryRed: 0.17,
        primaryGreen: 0.19,
        primaryBlue: 0.24,
        secondaryRed: 0.08,
        secondaryGreen: 0.09,
        secondaryBlue: 0.12
    )
}

/// One recently played item shown in the lower row of the medium Spotify-style widget.
struct WidgetRecentItem: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var subtitle: String?
    var artworkURL: String?
    var artworkFileName: String?
    var deepLinkURL: String
}

/// What the home-screen widget shows: the current or last played track and the player's state,
/// written by the app into the App Group whenever playback state or listening history changes.
///
/// Compiled into both the app and the widget. The app writes atomically to both the App Group
/// container JSON file and `UserDefaults(suiteName:)`; the widget reads with ``load(from:container:)``
/// in its timeline provider.
struct NowPlayingSnapshot: Codable, Hashable {
    /// Bumped when the shape changes incompatibly; a reader ignores a snapshot it doesn't know.
    static let currentVersion = 1

    var version: Int = NowPlayingSnapshot.currentVersion
    var videoId: String
    var title: String
    var artist: String
    var albumName: String?
    /// The remote cover, sized for the widget.
    var artworkURL: String?
    /// A JPEG of the cover in the App Group container (relative to its root), when one was saved.
    var artworkFileName: String?
    var isPlaying: Bool
    var isLiked: Bool
    var shuffleEnabled: Bool
    /// "OFF" / "ALL" / "ONE".
    var repeatMode: String
    var hasNext: Bool
    var hasPrevious: Bool
    var positionMs: Int64
    var durationMs: Int64
    /// When ``positionMs`` was sampled, so a widget can extrapolate progress while playing.
    var updatedAt: Date
    /// Dominant colors extracted from the current artwork for adaptive widget gradients.
    var backgroundColors: WidgetPaletteColors?
    /// Up to four recently played tracks for the medium widget's lower row.
    var recentItems: [WidgetRecentItem]?

    /// Where snapshots live: the App Group's defaults and atomic JSON file in the shared container.
    static let defaultsKey = "now_playing_snapshot"
    static let snapshotFileName = "now_playing_snapshot.json"
    static let artworkFileName = "now_playing_artwork.jpg"

    static var sharedDefaults: UserDefaults? { UserDefaults(suiteName: SharedConstants.effectiveAppGroup) }

    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedConstants.effectiveAppGroup)
    }

    /// The snapshot last written, or nil (nothing played yet, or an unknown version).
    /// Reads from both the atomic App Group container file and shared defaults, choosing the newer valid copy.
    static func load(from defaults: UserDefaults? = sharedDefaults, container: URL? = nil) -> NowPlayingSnapshot? {
        let effectiveContainer = container ?? (defaults === sharedDefaults ? containerURL : nil)
        let fileSnapshot: NowPlayingSnapshot? = {
            guard let fileURL = effectiveContainer?.appending(path: snapshotFileName),
                  let data = try? Data(contentsOf: fileURL),
                  let decoded = try? JSONDecoder().decode(NowPlayingSnapshot.self, from: data),
                  decoded.version == currentVersion else { return nil }
            return decoded
        }()
        let defaultsSnapshot: NowPlayingSnapshot? = {
            guard let data = defaults?.data(forKey: defaultsKey),
                  let decoded = try? JSONDecoder().decode(NowPlayingSnapshot.self, from: data),
                  decoded.version == currentVersion else { return nil }
            return decoded
        }()

        switch (fileSnapshot, defaultsSnapshot) {
        case (.some(let f), .some(let d)):
            return f.updatedAt >= d.updatedAt ? f : d
        case (.some(let f), .none):
            return f
        case (.none, .some(let d)):
            return d
        case (.none, .none):
            return nil
        }
    }

    func save(to defaults: UserDefaults? = NowPlayingSnapshot.sharedDefaults, container: URL? = nil) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults?.set(data, forKey: Self.defaultsKey)
        let effectiveContainer = container ?? (defaults === Self.sharedDefaults ? Self.containerURL : nil)
        if let fileURL = effectiveContainer?.appending(path: Self.snapshotFileName) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    /// Explicit reset when no snapshot should exist.
    static func clear(from defaults: UserDefaults? = sharedDefaults, container: URL? = nil) {
        defaults?.removeObject(forKey: defaultsKey)
        let effectiveContainer = container ?? (defaults === sharedDefaults ? containerURL : nil)
        if let fileURL = effectiveContainer?.appending(path: snapshotFileName) {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    /// The saved cover, when there is one.
    var artworkFileURL: URL? {
        guard let artworkFileName, let root = Self.containerURL else { return nil }
        return root.appending(path: artworkFileName)
    }

    /// Resolves a recent item's cached artwork inside the App Group container.
    static func recentArtworkFileURL(for fileName: String?, container: URL? = containerURL) -> URL? {
        guard let fileName, let root = container else { return nil }
        return root.appending(path: fileName)
    }
}

/// Lock-free playback-owner marker stored in the shared App Group container.
///
/// Previously this class retained a POSIX `flock()` descriptor inside the App Group container
/// while suspended, which causes iOS RunningBoard to terminate the app with `0xdead10cc`
/// when switching apps or locking the screen. Using an atomic marker file holds zero open
/// descriptors and zero file locks, preventing `0xdead10cc` permanently.
final class WidgetPlaybackOwner {
    private struct Marker: Codable {
        var active: Bool
        var pid: Int32
        var updatedAt: TimeInterval
    }

    private let fileURL: URL
    private static let name = "widget-playback-owner.state"
    private static let legacyLockName = "widget-playback-owner.lock"

    init?(container: URL?) {
        guard let container else { return nil }
        // Clean up any legacy lock file left by older builds.
        try? FileManager.default.removeItem(at: container.appendingPathComponent(Self.legacyLockName))
        let url = container.appendingPathComponent(Self.name)
        fileURL = url
        guard Self.write(Marker(active: true, pid: ProcessInfo.processInfo.processIdentifier, updatedAt: Date().timeIntervalSince1970), to: url) else {
            return nil
        }
    }

    deinit {
        _ = Self.write(Marker(active: false, pid: ProcessInfo.processInfo.processIdentifier, updatedAt: Date().timeIntervalSince1970), to: fileURL)
    }

    /// nil means the container is unavailable, not that playback stopped.
    static func isActive(container: URL?) -> Bool? {
        guard let container else { return nil }
        let url = container.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        guard let data = try? Data(contentsOf: url),
              let marker = try? JSONDecoder().decode(Marker.self, from: data) else {
            return false
        }
        return marker.active
    }

    @discardableResult
    private static func write(_ marker: Marker, to url: URL) -> Bool {
        guard let data = try? JSONEncoder().encode(marker) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

extension NowPlayingSnapshot {
    /// Never extrapolate a dead process's last 'playing' snapshot. Keep the cover, track and
    /// last observed playhead so the next tap can resume normally.
    func resolvingPlaybackOwner(_ active: Bool?) -> Self {
        guard active == false, isPlaying else { return self }
        var copy = self
        copy.isPlaying = false
        return copy
    }
}

/// How a widget draws track progress without being reloaded every second.
enum WidgetProgress: Equatable {
    /// Playing: a self-updating bar from the (extrapolated) start of the track to its end.
    case playing(ClosedRange<Date>)
    /// Paused, or the length is unknown: a still bar at this fraction (0...1).
    case paused(Double)
}

extension NowPlayingSnapshot {
    var progress: WidgetProgress {
        guard durationMs > 0 else { return .paused(0) }
        let position = min(max(positionMs, 0), durationMs)
        guard isPlaying else { return .paused(Double(position) / Double(durationMs)) }
        let start = updatedAt.addingTimeInterval(-Double(position) / 1000)
        return .playing(start...start.addingTimeInterval(Double(durationMs) / 1000))
    }
}
