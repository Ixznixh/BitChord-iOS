import BitChordCore
import Foundation

/// Time Machine decade/year filter backed by real release-year metadata on tracks.
public enum TimeMachineFilter: Hashable, Identifiable, Sendable {
    case nineteenNineties
    case twoThousands
    case twentyTens
    case twentyTwenties
    case customYear(Int)

    public var id: String {
        switch self {
        case .nineteenNineties: return "1990s"
        case .twoThousands: return "2000s"
        case .twentyTens: return "2010s"
        case .twentyTwenties: return "2020s"
        case .customYear(let year): return "\(year)"
        }
    }

    public var title: String { id }

    public var yearRange: ClosedRange<Int> {
        switch self {
        case .nineteenNineties: return 1990...1999
        case .twoThousands: return 2000...2009
        case .twentyTens: return 2010...2019
        case .twentyTwenties: return 2020...2029
        case .customYear(let year): return year...year
        }
    }
}

/// Real-data Rediscover & Time Machine builder reusing Replay history.
public enum RediscoverEngine {
    private static let yearRegex = try? NSRegularExpression(pattern: "\\b(19[5-9]\\d|20[0-3]\\d)\\b")

    public static func extractYear(from text: String?) -> Int? {
        guard let text, !text.isEmpty, let regex = yearRegex else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let swiftRange = Range(match.range(at: 1), in: text) else { return nil }
        return Int(text[swiftRange])
    }

    public static func songYear(_ song: Song) -> Int? {
        extractYear(from: song.albumName) ?? extractYear(from: song.title)
    }

    public static func timeMachine(songs: [Song], filter: TimeMachineFilter, limit: Int = 20) -> [Song] {
        var seen = Set<String>()
        let range = filter.yearRange
        return songs.filter { song in
            guard let year = songYear(song), range.contains(year) else { return false }
            return seen.insert(song.videoId).inserted
        }.prefix(limit).map { $0 }
    }

    /// Prioritizes previously loved songs (`allTime` tracks that aren't dominating `thisMonth`).
    public static func forgottenFavourites(allTime: ReplaySummary, thisMonth: ReplaySummary, limit: Int = 15) -> [Song] {
        let recentIDs = Set(thisMonth.songs.prefix(20).map(\.song.videoId))
        var seen = Set<String>()
        return allTime.songs
            .filter { $0.plays >= 2 && !recentIDs.contains($0.song.videoId) }
            .filter { seen.insert($0.song.videoId).inserted }
            .prefix(limit)
            .map(\.song)
    }

    /// High-duration / high-repeat tracks outside the very top 5 hits.
    public static func hiddenGems(allTime: ReplaySummary, limit: Int = 15) -> [Song] {
        let topIDs = Set(allTime.songs.prefix(5).map(\.song.videoId))
        var seen = Set<String>()
        return allTime.songs
            .filter { $0.ms >= 120_000 && !topIDs.contains($0.song.videoId) }
            .sorted { $0.ms > $1.ms }
            .filter { seen.insert($0.song.videoId).inserted }
            .prefix(limit)
            .map(\.song)
    }
}
