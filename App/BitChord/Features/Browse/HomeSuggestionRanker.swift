import BitChordCore
import Foundation

/// Spotify-style ordering for Home screen shelves. Keeps every shelf and its original items intact
/// while floating personalized picks, recents, mixes and genre/mood recommendations to the top.
enum HomeSuggestionRanker {
    static func priority(for shelf: HomeShelf) -> Int {
        let title = shelf.title.lowercased()
        if title.contains("recently played") || title.contains("recents") { return 0 }
        if title.contains("speed dial") || title.contains("listen again") { return 1 }
        if title.contains("quick picks") || title.contains("top picks") { return 2 }
        if title.contains("mixed for you") || title.contains("made for you") || title.contains("for you") { return 3 }
        if title.contains("recommended") || title.contains("because you") || title.contains("similar to") { return 4 }
        if title.contains("mood") || title.contains("genre") || title.contains("vibe") { return 5 }
        if title.contains("new release") || title.contains("fresh") { return 6 }
        if title.contains("trending") || title.contains("chart") { return 7 }
        return 10
    }

    /// Stable sort: preserves YouTube Music's relative order within each priority tier.
    static func ordered(_ shelves: [HomeShelf]) -> [HomeShelf] {
        let nonEmpty = shelves.filter { !$0.items.isEmpty }
        return nonEmpty.enumerated()
            .sorted { lhs, rhs in
                let lp = priority(for: lhs.element)
                let rp = priority(for: rhs.element)
                if lp != rp { return lp < rp }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }
}
