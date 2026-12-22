import BitChordCore
import Foundation

/// All 14 personalized Smart DJ 3.0 mixes (on-device, no external paid AI).
public enum SmartDJMix: String, CaseIterable, Codable, Identifiable, Sendable {
    case tamilMelodies = "Tamil Melodies"
    case tamilTrending = "Tamil Trending"
    case tamilClassics = "Tamil Classics"
    case tamilIndependent = "Tamil Independent"
    case englishHits = "English Hits"
    case lateNightDrive = "Late Night Drive"
    case rainyDay = "Rainy Day"
    case morningEnergy = "Morning Energy"
    case workout = "Workout"
    case romantic = "Romantic"
    case sadSongs = "Sad Songs"
    case chill = "Chill"
    case rediscover = "Rediscover"
    case mixedForYou = "Mixed For You"

    public var id: String { rawValue }

    /// Lightweight time-of-day mix suggestion using local calendar hour.
    public static func suggested(for date: Date = Date(), calendar: Calendar = .current) -> SmartDJMix {
        let hour = calendar.component(.hour, from: date)
        switch hour {
        case 5..<10:  return .morningEnergy
        case 10..<16: return .mixedForYou
        case 16..<19: return .chill
        case 19..<22: return .tamilMelodies
        default:      return .lateNightDrive
        }
    }

    public var searchKeywords: [String] {
        switch self {
        case .tamilMelodies:    return ["tamil melody", "ar rahman", "harris jayaraj", "yuvan"]
        case .tamilTrending:    return ["tamil hit", "anirudh", "trending", "latest"]
        case .tamilClassics:    return ["ilaiyaraaja", "90s", "classic", "evergreen"]
        case .tamilIndependent: return ["indie", "think indie", "independent", "paal dabba", "santhosh"]
        case .englishHits:      return ["pop", "hits", "billboard", "english"]
        case .lateNightDrive:   return ["night", "drive", "chill", "lofi", "synth"]
        case .rainyDay:         return ["rain", "acoustic", "unplugged", "soft", "melody"]
        case .morningEnergy:    return ["morning", "energy", "fresh", "upbeat", "happy"]
        case .workout:          return ["workout", "gym", "mass", "kuthu", "energy", "bass"]
        case .romantic:         return ["love", "romantic", "kadhal", "romance"]
        case .sadSongs:         return ["sad", "heartbreak", "breakup", "pain", "emotional"]
        case .chill:            return ["chill", "lofi", "calm", "soft", "ambient"]
        case .rediscover:       return ["classic", "throwback", "old", "gold"]
        case .mixedForYou:      return []
        }
    }

    public var prefersTamil: Bool {
        switch self {
        case .tamilMelodies, .tamilTrending, .tamilClassics, .tamilIndependent: return true
        default: return false
        }
    }
}

/// On-device DJ commentary personality styles (no cloud LLM required).
public enum SmartDJPersonality: String, CaseIterable, Codable, Identifiable, Sendable {
    case friendly = "Friendly"
    case energetic = "Energetic"
    case calm = "Calm"
    case tamil = "Tamil"
    case english = "English"
    case tanglish = "Tanglish"

    public var id: String { rawValue }

    public var preferredSpeechLanguage: String {
        switch self {
        case .tamil: return "ta-IN"
        case .english: return "en-US"
        default: return "en-IN"
        }
    }

    public func introLine(mix: SmartDJMix, song: Song?) -> String {
        let title = song?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let artist = song?.artist.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasTrack = !title.isEmpty && !artist.isEmpty

        switch self {
        case .friendly:
            return hasTrack ? "Starting \(mix.rawValue) with \(title) by \(artist)." : "Smart DJ is on. Starting \(mix.rawValue)."
        case .energetic:
            return hasTrack ? "Let's go! Turning up \(mix.rawValue) with \(title) by \(artist)!" : "Let's go! \(mix.rawValue) is live!"
        case .calm:
            return hasTrack ? "Ease into \(mix.rawValue) with \(title), from \(artist)." : "Relax and enjoy \(mix.rawValue)."
        case .tamil:
            return hasTrack ? "\(mix.rawValue) ஆரம்பிக்கலாம். \(artist) பாடிய \(title)." : "ஸ்மார்ட் டிஜே ஆன். \(mix.rawValue) கேட்கலாம்."
        case .english:
            return hasTrack ? "Now spinning \(mix.rawValue), starting with \(title) by \(artist)." : "Smart DJ is ready with \(mix.rawValue)."
        case .tanglish:
            return hasTrack ? "Seri vibe start pannalam! \(mix.rawValue) — \(title) by \(artist)." : "Smart DJ on aachu machi! \(mix.rawValue) play aagudhu."
        }
    }
}

/// Configurable Smart DJ announcement frequency.
public enum SmartDJAnnouncementFrequency: String, CaseIterable, Codable, Identifiable, Sendable {
    case everyTrack = "Every track"
    case everyFewTracks = "Every 4 tracks"
    case setChangesOnly = "Set changes only"
    case off = "Off"

    public var id: String { rawValue }

    public func shouldAnnounce(playedCountInSet: Int, isSetChange: Bool) -> Bool {
        switch self {
        case .everyTrack: return true
        case .everyFewTracks: return isSetChange || playedCountInSet == 1 || playedCountInSet % 4 == 0
        case .setChangesOnly: return isSetChange
        case .off: return false
        }
    }
}

/// Pure Smart DJ 3.0 ranking helper blending Discovery vs Familiarity (`0.0` familiar … `1.0` discovery).
public enum SmartDJV3Ranker {
    public static func rank(
        candidates: [Song],
        mix: SmartDJMix,
        history: [Song],
        ratings: [String: LikeStatus],
        skipped: [Song],
        discoveryBalance: Double
    ) -> [Song] {
        let clampedBalance = max(0, min(1, discoveryBalance))
        let knownIDs = Set(history.map(\.videoId))
        let knownArtists = Set(history.flatMap { QueueBuilder.artistSet($0.artist) })
        let skippedArtists = Set(skipped.flatMap { QueueBuilder.artistSet($0.artist) })
        let keywords = mix.searchKeywords

        let eligible = candidates.filter { song in
            !song.videoId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            song.canStartStation &&
            !song.isDeviceFile &&
            ratings[song.videoId] != .dislike &&
            !skipped.contains(where: { QueueBuilder.isSameRecording($0, song) })
        }

        let scored = eligible.enumerated().map { index, song -> (song: Song, score: Double, index: Int) in
            var score = 0.0
            let artists = QueueBuilder.artistSet(song.artist)
            let isLiked = ratings[song.videoId] == .like
            let isFamiliar = knownIDs.contains(song.videoId) || (!artists.isEmpty && !artists.isDisjoint(with: knownArtists))

            if isLiked { score += (1.0 - clampedBalance) * 40.0 + 15.0 }
            if isFamiliar {
                score += (1.0 - clampedBalance) * 35.0
            } else {
                score += clampedBalance * 35.0
            }
            if !artists.isEmpty && !artists.isDisjoint(with: skippedArtists) {
                score -= 30.0
            }

            let haystack = (song.title + " " + song.artist + " " + (song.albumName ?? "")).lowercased()
            for keyword in keywords where haystack.contains(keyword) {
                score += 18.0
            }
            if mix.prefersTamil && SmartDJLanguageHint.detect(in: song.title + " " + song.artist) == .tamil {
                score += 28.0
            }
            if mix == .englishHits && SmartDJLanguageHint.detect(in: song.title + " " + song.artist) == .latin {
                score += 20.0
            }
            return (song, score, index)
        }
        .sorted { lhs, rhs in
            if abs(lhs.score - rhs.score) > 0.001 { return lhs.score > rhs.score }
            return lhs.index < rhs.index
        }
        .map(\.song)

        // Artist spacing pass so consecutive tracks stay varied.
        var remaining = scored
        var result: [Song] = []
        var lastArtists = Set<String>()
        while !remaining.isEmpty {
            if let idx = remaining.firstIndex(where: { candidate in
                let artists = QueueBuilder.artistSet(candidate.artist)
                return artists.isEmpty || artists.isDisjoint(with: lastArtists)
            }) {
                let item = remaining.remove(at: idx)
                result.append(item)
                lastArtists = QueueBuilder.artistSet(item.artist)
            } else {
                let item = remaining.removeFirst()
                result.append(item)
                lastArtists = QueueBuilder.artistSet(item.artist)
            }
        }
        return result
    }
}
