import BitChordCore
import Foundation

/// Android v1.11's fallback for an owned playlist that has no suggestion shelf.
public enum PlaylistSuggestions {
    public static let limit = 10

    private static func eligible(_ song: Song) -> Bool {
        song.localUri == nil && song.sourceQuality == nil &&
            song.videoId.utf8.count == 11 &&
            song.videoId.utf8.allSatisfy { (65...90).contains($0) || (97...122).contains($0) ||
                (48...57).contains($0) || $0 == 45 || $0 == 95 }
    }

    public static func seeds<R: RandomNumberGenerator>(_ playlist: [Song], using random: inout R) -> [Song] {
        var seen = Set<String>()
        let playable = playlist.filter { eligible($0) && seen.insert($0.videoId).inserted }
        guard let newest = playable.last else { return [] }
        return [newest] + Array(playable.dropLast().shuffled(using: &random).prefix(2))
    }

    private static func name(_ song: Song) -> String {
        let title = song.title.lowercased()
            .components(separatedBy: " (").first?
            .components(separatedBy: " [").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var artist = song.artist.lowercased()
        for separator in [",", " & ", " x ", " feat", " ft."] {
            artist = artist.components(separatedBy: separator).first ?? artist
        }
        return title + "|" + artist.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func merge(stations: [[Song]], excluding playlist: [Song]) -> [Song] {
        var ids = Set(playlist.map(\.videoId))
        var names = Set(playlist.map(name))
        var result: [Song] = []
        for index in 0..<(stations.map(\.count).max() ?? 0) {
            for station in stations where station.indices.contains(index) {
                let song = station[index]
                guard eligible(song), !song.isVideo, !ids.contains(song.videoId),
                      !names.contains(name(song)) else { continue }
                ids.insert(song.videoId)
                names.insert(name(song))
                result.append(song)
                if result.count == limit { return result }
            }
        }
        return result
    }
}
