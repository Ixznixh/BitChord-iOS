import Foundation

/// YouTube's "Most replayed" curve for a video: how much each `segmentMs` stretch is replayed (`0...1`).
public struct ReplayHeatmap: Equatable, Sendable {
    public let segmentMs: Int64
    public let intensity: [Float]

    public var durationMs: Int64 { segmentMs * Int64(intensity.count) }

    public init(segmentMs: Int64, intensity: [Float]) {
        self.segmentMs = segmentMs
        self.intensity = intensity
    }
}

/// Where a song's best part starts, and what selected it.
public struct ReplayBestPartStart: Equatable, Sendable {
    public enum Source: String, Equatable, Sendable {
        case heatmap
        case lyrics
        case fallback
    }

    public let startMs: Int64
    public let source: Source

    public init(startMs: Int64, source: Source) {
        self.startMs = startMs
        self.source = source
    }
}

/// Lightweight lyric line input for Best Part chorus detection.
public struct ReplayLyricCue: Equatable, Sendable {
    public let timeMs: Int64
    public let text: String

    public init(timeMs: Int64, text: String) {
        self.timeMs = timeMs
        self.text = text
    }
}

/// Determines where a song's best-part preview starts (ports Android `BestPart.kt`).
public enum ReplayBestPart {
    public static let previewDurationMs: Int64 = 15_000

    public static func start(
        durationMs: Int64,
        heatmap: ReplayHeatmap? = nil,
        lyrics: [ReplayLyricCue] = []
    ) -> ReplayBestPartStart {
        if let heatmap, let peak = bestFromHeatmap(heatmap, durationMs: durationMs) {
            return ReplayBestPartStart(startMs: peak, source: .heatmap)
        }
        if let chorus = bestFromLyrics(lyrics, durationMs: durationMs) {
            return ReplayBestPartStart(startMs: chorus, source: .lyrics)
        }
        let fallbackStart = durationMs > 0
            ? min(max(Int64(Double(durationMs) * 0.28), 0), max(durationMs - previewDurationMs, 0))
            : 20_000
        return ReplayBestPartStart(startMs: fallbackStart, source: .fallback)
    }

    private static func bestFromHeatmap(_ heatmap: ReplayHeatmap, durationMs: Int64) -> Int64? {
        guard heatmap.segmentMs > 0, !heatmap.intensity.isEmpty else { return nil }
        // Ignore the opening 5% (intro replay spikes) and find the highest intensity segment.
        let skip = max(1, heatmap.intensity.count / 20)
        guard skip < heatmap.intensity.count else { return nil }
        var bestIdx = skip
        var bestVal: Float = -1
        for idx in skip..<heatmap.intensity.count {
            if heatmap.intensity[idx] > bestVal {
                bestVal = heatmap.intensity[idx]
                bestIdx = idx
            }
        }
        guard bestVal > 0.2 else { return nil }
        let rawStart = Int64(bestIdx) * heatmap.segmentMs
        if durationMs > previewDurationMs {
            return min(rawStart, durationMs - previewDurationMs)
        }
        return rawStart
    }

    private static func bestFromLyrics(_ lyrics: [ReplayLyricCue], durationMs: Int64) -> Int64? {
        let nonEmpty = lyrics.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard nonEmpty.count >= 4 else { return nil }
        var counts: [String: Int] = [:]
        for line in nonEmpty {
            let key = line.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            counts[key, default: 0] += 1
        }
        // First repeated line past the opening 10s usually marks the chorus.
        for line in nonEmpty where line.timeMs >= 10_000 {
            let key = line.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if (counts[key] ?? 0) >= 2 {
                if durationMs > previewDurationMs {
                    return min(line.timeMs, durationMs - previewDurationMs)
                }
                return line.timeMs
            }
        }
        return nil
    }
}
