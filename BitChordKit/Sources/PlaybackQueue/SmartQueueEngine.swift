import BitChordCore
import Foundation

/// Pure Smart Queue 2.0 helper: remaining duration, deduplicated suggestions, and artist spacing.
public enum SmartQueueEngine {
    /// Total remaining duration in milliseconds for the current track (if known) plus upcoming tracks.
    public static func remainingDurationMs(songs: [Song], currentIndex: Int, playheadMs: Int64 = 0) -> Int64 {
        guard songs.indices.contains(currentIndex) else { return 0 }
        let current = songs[currentIndex]
        let currentDuration = Int64(current.durationMillis ?? 0)
        let currentRemaining = max(0, currentDuration - max(0, playheadMs))
        let upcomingTotal = songs[(currentIndex + 1)...].reduce(Int64(0)) { sum, song in
            sum + Int64(song.durationMillis ?? 0)
        }
        return currentRemaining + upcomingTotal
    }

    /// Formats a millisecond duration cleanly (e.g. `1h 12m`, `18 min`).
    public static func formatDuration(ms: Int64) -> String {
        let totalMinutes = max(0, Int(ms / 60_000))
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        return "\(minutes) min"
    }

    /// Produces up to `limit` (default 5) next-track suggestions that:
    /// - exclude songs already in the queue or recently skipped
    /// - match language & mood of the seed song
    /// - maintain artist diversity spacing
    /// - preserve original Song IDs and routing metadata verbatim
    public static func suggestNext(
        candidates: [Song],
        seed: Song,
        existingQueue: [Song],
        skipped: [Song] = [],
        limit: Int = 5
    ) -> [Song] {
        guard limit > 0, !candidates.isEmpty else { return [] }
        let filtered = candidates.filter { song in
            !song.videoId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !song.isDeviceFile &&
            !existingQueue.contains(where: { QueueBuilder.isSameRecording($0, song) }) &&
            !skipped.contains(where: { QueueBuilder.isSameRecording($0, song) })
        }
        let ranked = Autoplay2MixRanker.rank(filtered, seed: seed)
        return Array(ranked.prefix(limit))
    }
}
