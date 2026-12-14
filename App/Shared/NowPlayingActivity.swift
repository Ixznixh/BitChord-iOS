import Foundation
import ImageIO
import UIKit

#if canImport(ActivityKit)
import ActivityKit
#endif

/// Pure state & timing math backing BitChord's Lock Screen Live Activity and Dynamic Island
/// presentation, shared between the app and Widget Extension and testable without SpringBoard.
enum NowPlayingActivityModel {
    /// Minimum playhead drift (seconds) from the extrapolated timeline before pushing an IPC update.
    /// Regular 1Hz playback ticks stay strictly below this threshold so SpringBoard animates the
    /// progress view natively at zero battery wakeups.
    static let minimumSeekDriftSec: TimeInterval = 2.5

    struct RGB: Equatable, Hashable, Sendable {
        var red: Double
        var green: Double
        var blue: Double

        static let fallback = RGB(red: 0.42, green: 0.56, blue: 0.96)
    }

    struct UpdateSignature: Equatable, Hashable, Sendable {
        var videoId: String
        var title: String
        var artist: String
        var isPlaying: Bool
        var isLiked: Bool
        var isAutomixing: Bool
        var statusBadge: String?
        var artworkFileName: String?
        var durationMs: Int64
    }

    struct ContentSnapshot: Equatable, Sendable {
        var videoId: String
        var title: String
        var artist: String
        var isPlaying: Bool
        var isLiked: Bool
        var isAutomixing: Bool
        var statusBadge: String?
        var positionMs: Int64
        var durationMs: Int64
        var artworkFileName: String?
        var accent: RGB
        var updatedAt: Date

        var signature: UpdateSignature {
            UpdateSignature(
                videoId: videoId,
                title: title,
                artist: artist,
                isPlaying: isPlaying,
                isLiked: isLiked,
                isAutomixing: isAutomixing,
                statusBadge: statusBadge,
                artworkFileName: artworkFileName,
                durationMs: durationMs
            )
        }
    }

    /// Determines whether pushing an `Activity.update` is warranted. Returns `false` for normal
    /// continuous playback progress ticks so battery impact remains near zero.
    static func needsUpdate(previous: ContentSnapshot?, next: ContentSnapshot) -> Bool {
        guard let previous else { return true }
        if previous.signature != next.signature { return true }
        if next.positionMs == 0 && previous.positionMs > 0 { return true }

        let previousSec = Double(max(previous.positionMs, 0)) / 1_000.0
        let nextSec = Double(max(next.positionMs, 0)) / 1_000.0
        let projectedSec: Double
        if previous.isPlaying {
            let elapsedSincePrevious = max(0, next.updatedAt.timeIntervalSince(previous.updatedAt))
            let durationCap = next.durationMs > 0 ? Double(next.durationMs) / 1_000.0 : .greatestFiniteMagnitude
            projectedSec = min(durationCap, previousSec + elapsedSincePrevious)
        } else {
            projectedSec = previousSec
        }
        return abs(projectedSec - nextSec) > minimumSeekDriftSec
    }

    /// Wall-clock interval allowing `ProgressView(timerInterval:countsDown:)` to animate smoothly
    /// inside SpringBoard while playing, returning `nil` when paused or duration is unknown.
    static func timerRange(
        positionMs: Int64,
        durationMs: Int64,
        isPlaying: Bool,
        updatedAt: Date
    ) -> ClosedRange<Date>? {
        guard isPlaying, durationMs > 0 else { return nil }
        let durationSec = Double(durationMs) / 1_000.0
        let elapsedSec = min(durationSec, Double(max(positionMs, 0)) / 1_000.0)
        let start = updatedAt.addingTimeInterval(-elapsedSec)
        let end = start.addingTimeInterval(durationSec)
        guard end > start else { return nil }
        return start...end
    }

    /// Normalized `[0, 1]` progress fraction for paused states and compact static indicators.
    static func progressFraction(
        positionMs: Int64,
        durationMs: Int64,
        isPlaying: Bool,
        updatedAt: Date,
        at now: Date = .now
    ) -> Double {
        guard durationMs > 0 else { return 0 }
        let durationSec = Double(durationMs) / 1_000.0
        let baseSec = Double(max(positionMs, 0)) / 1_000.0
        let elapsedSec = isPlaying ? baseSec + max(0, now.timeIntervalSince(updatedAt)) : baseSec
        return min(1.0, max(0.0, elapsedSec / durationSec))
    }

    /// Derives a crisp, legible accent color for Dynamic Island keylines & waveform bars from
    /// widget artwork colors while avoiding muddy blacks against the dark pill surface.
    static func accentRGB(from palette: WidgetPaletteColors?) -> RGB {
        guard let palette else { return .fallback }
        let r = palette.primaryRed
        let g = palette.primaryGreen
        let b = palette.primaryBlue
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        if luminance < 0.02 { return .fallback }
        let targetMinLuminance = 0.34
        if luminance < targetMinLuminance {
            let lift = min(2.4, targetMinLuminance / max(luminance, 0.05))
            return RGB(
                red: min(0.98, r * lift + 0.08),
                green: min(0.98, g * lift + 0.08),
                blue: min(0.98, b * lift + 0.08)
            )
        }
        return RGB(
            red: min(0.98, max(0.12, r * 1.15)),
            green: min(0.98, max(0.12, g * 1.15)),
            blue: min(0.98, max(0.12, b * 1.15))
        )
    }

    /// Decodes a memory-bounded thumbnail directly inside the App Group container so Live Activity
    /// views stay well under WidgetKit's tight extension memory budget.
    static func thumbnail(for fileName: String?, maxPixelSize: CGFloat = 140) -> UIImage? {
        guard let fileName,
              let url = NowPlayingSnapshot.recentArtworkFileURL(for: fileName),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(48, maxPixelSize),
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}

#if canImport(ActivityKit)
@available(iOS 16.1, *)
struct NowPlayingActivityAttributes: ActivityAttributes {
    var sessionID: String

    struct ContentState: Codable, Hashable {
        var videoId: String
        var title: String
        var artist: String
        var isPlaying: Bool
        var isLiked: Bool
        var isAutomixing: Bool
        var statusBadge: String?
        var positionMs: Int64
        var durationMs: Int64
        var artworkFileName: String?
        var accentRed: Double
        var accentGreen: Double
        var accentBlue: Double
        var updatedAt: Date

        init(
            videoId: String,
            title: String,
            artist: String,
            isPlaying: Bool,
            isLiked: Bool,
            isAutomixing: Bool,
            statusBadge: String? = nil,
            positionMs: Int64,
            durationMs: Int64,
            artworkFileName: String? = nil,
            accentRed: Double,
            accentGreen: Double,
            accentBlue: Double,
            updatedAt: Date = Date()
        ) {
            self.videoId = videoId
            self.title = title
            self.artist = artist
            self.isPlaying = isPlaying
            self.isLiked = isLiked
            self.isAutomixing = isAutomixing
            self.statusBadge = statusBadge
            self.positionMs = positionMs
            self.durationMs = durationMs
            self.artworkFileName = artworkFileName
            self.accentRed = accentRed
            self.accentGreen = accentGreen
            self.accentBlue = accentBlue
            self.updatedAt = updatedAt
        }

        init(from snapshot: NowPlayingActivityModel.ContentSnapshot) {
            self.init(
                videoId: snapshot.videoId,
                title: snapshot.title,
                artist: snapshot.artist,
                isPlaying: snapshot.isPlaying,
                isLiked: snapshot.isLiked,
                isAutomixing: snapshot.isAutomixing,
                statusBadge: snapshot.statusBadge,
                positionMs: snapshot.positionMs,
                durationMs: snapshot.durationMs,
                artworkFileName: snapshot.artworkFileName,
                accentRed: snapshot.accent.red,
                accentGreen: snapshot.accent.green,
                accentBlue: snapshot.accent.blue,
                updatedAt: snapshot.updatedAt
            )
        }
    }
}
#endif
