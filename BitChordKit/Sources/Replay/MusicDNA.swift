import BitChordCore
import Foundation

/// On-device Music DNA profile computed strictly from real `ReplaySummary` history.
/// Never invents statistics; returns empty values when no listening data exists.
public struct MusicDNAProfile: Equatable, Sendable {
    public struct Slice: Identifiable, Equatable, Sendable {
        public var id: String { label }
        public var label: String
        public var fraction: Double
        public var plays: Int
        public var ms: Int64
    }

    public var isEmpty: Bool
    public var topGenres: [Slice]
    public var topLanguages: [Slice]
    public var topArtists: [Slice]
    public var moodDistribution: [Slice]
    /// 0.0 (calm) … 1.0 (high-energy), inferred from real song metadata keywords.
    public var energyPreference: Double
    /// 0.0 (familiar/repeat) … 1.0 (broad discovery), derived from unique songs / total plays.
    public var discoveryScore: Double
    public var repeatScore: Double
    public var peakHour: Int?
    public var personalityTitle: String
    public var personalitySubtitle: String
    public var insights: [String]
}

public enum MusicDNACalculator {
    public static func calculate(from summary: ReplaySummary) -> MusicDNAProfile {
        guard !summary.isEmpty, summary.totalMs > 0 else {
            return MusicDNAProfile(
                isEmpty: true,
                topGenres: [],
                topLanguages: [],
                topArtists: [],
                moodDistribution: [],
                energyPreference: 0,
                discoveryScore: 0,
                repeatScore: 0,
                peakHour: nil,
                personalityTitle: "Listener in the Making",
                personalitySubtitle: "Play a few songs to unlock your personal Music DNA.",
                insights: []
            )
        }

        let totalMs = Double(max(summary.totalMs, 1))
        let totalSongMs = Double(max(summary.songs.reduce(Int64(0)) { $0 + $1.ms }, 1))

        let topGenres = Array(summary.genres.prefix(6)).map { entry in
            MusicDNAProfile.Slice(
                label: entry.title,
                fraction: min(1, Double(entry.ms) / totalMs),
                plays: entry.plays,
                ms: entry.ms
            )
        }

        let topArtists = Array(summary.artists.prefix(6)).map { entry in
            MusicDNAProfile.Slice(
                label: entry.title,
                fraction: min(1, Double(entry.ms) / totalMs),
                plays: entry.plays,
                ms: entry.ms
            )
        }

        // Language distribution inferred from real track title & artist Unicode scripts.
        var langTotals: [String: (ms: Int64, plays: Int)] = [:]
        var moodTotals: [String: (ms: Int64, plays: Int)] = [:]
        var energySum = 0.0

        for item in summary.songs {
            let lang = detectedLanguageName(for: item.song)
            let prevLang = langTotals[lang] ?? (0, 0)
            langTotals[lang] = (prevLang.ms + item.ms, prevLang.plays + item.plays)

            let mood = detectedMoodName(for: item.song)
            let prevMood = moodTotals[mood] ?? (0, 0)
            moodTotals[mood] = (prevMood.ms + item.ms, prevMood.plays + item.plays)

            energySum += detectedEnergy(for: item.song) * (Double(item.ms) / totalSongMs)
        }

        let topLanguages = langTotals
            .sorted { $0.value.ms > $1.value.ms }
            .prefix(5)
            .map { key, val in
                MusicDNAProfile.Slice(
                    label: key,
                    fraction: min(1, Double(val.ms) / totalSongMs),
                    plays: val.plays,
                    ms: val.ms
                )
            }

        let moodDistribution = moodTotals
            .sorted { $0.value.ms > $1.value.ms }
            .prefix(5)
            .map { key, val in
                MusicDNAProfile.Slice(
                    label: key,
                    fraction: min(1, Double(val.ms) / totalSongMs),
                    plays: val.plays,
                    ms: val.ms
                )
            }

        let discoveryScore: Double
        if summary.totalPlays > 0 {
            discoveryScore = min(1.0, Double(summary.distinctSongs) / Double(summary.totalPlays))
        } else {
            discoveryScore = 0
        }
        let repeatScore = max(0.0, 1.0 - discoveryScore)
        let peakHour = summary.hourOfDay.enumerated().max(by: { $0.element < $1.element }).flatMap { $0.element > 0 ? $0.offset : nil }

        let (title, subtitle) = personality(
            discovery: discoveryScore,
            energy: energySum,
            peakHour: peakHour
        )

        var insights: [String] = []
        if let firstArtist = topArtists.first {
            insights.append("Your #1 artist is \(firstArtist.label) with \(firstArtist.plays) plays.")
        }
        if let firstLang = topLanguages.first {
            insights.append("\(Int((firstLang.fraction * 100).rounded()))% of your listening is \(firstLang.label) (script-inferred).")
        }
        if let peakHour {
            let formatted = String(format: "%02d:00", peakHour)
            insights.append("You listen most around \(formatted).")
        }
        insights.append(discoveryScore >= 0.65
            ? "You actively explore fresh tracks across \(summary.distinctArtists) artists."
            : "You love replaying your favourites deeply.")

        return MusicDNAProfile(
            isEmpty: false,
            topGenres: topGenres,
            topLanguages: topLanguages,
            topArtists: topArtists,
            moodDistribution: moodDistribution,
            energyPreference: min(1, max(0, energySum)),
            discoveryScore: discoveryScore,
            repeatScore: repeatScore,
            peakHour: peakHour,
            personalityTitle: title,
            personalitySubtitle: subtitle,
            insights: insights
        )
    }

    private static func detectedLanguageName(for song: Song) -> String {
        let text = song.title + " " + song.artist
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0B80...0x0BFF: return "Tamil"
            case 0x0900...0x097F: return "Hindi"
            case 0x0C00...0x0C7F: return "Telugu"
            case 0x0D00...0x0D7F: return "Malayalam"
            case 0x0C80...0x0CFF: return "Kannada"
            case 0x3040...0x30FF, 0x4E00...0x9FFF, 0xAC00...0xD7AF: return "CJK"
            default: continue
            }
        }
        return "English / Latin"
    }

    private static func detectedMoodName(for song: Song) -> String {
        let text = (song.title + " " + (song.albumName ?? "")).lowercased()
        if ["party", "dance", "remix", "edm", "club", "kuthu", "mass", "beat"].contains(where: { text.contains($0) }) { return "Energetic" }
        if ["love", "romantic", "kadhal", "pyaar", "ishq"].contains(where: { text.contains($0) }) { return "Romantic" }
        if ["sad", "heartbreak", "breakup", "pain", "alone"].contains(where: { text.contains($0) }) { return "Emotional" }
        if ["lofi", "chill", "calm", "soft", "rain", "acoustic", "sleep"].contains(where: { text.contains($0) }) { return "Chill" }
        return "Balanced"
    }

    private static func detectedEnergy(for song: Song) -> Double {
        let text = (song.title + " " + (song.albumName ?? "")).lowercased()
        if ["party", "workout", "gym", "kuthu", "mass", "edm", "remix"].contains(where: { text.contains($0) }) { return 0.88 }
        if ["lofi", "sleep", "calm", "rain", "soft", "acoustic"].contains(where: { text.contains($0) }) { return 0.28 }
        return 0.56
    }

    private static func personality(discovery: Double, energy: Double, peakHour: Int?) -> (String, String) {
        if let hour = peakHour, hour >= 22 || hour < 5 {
            return ("Night Owl Audiophile", "Late-night sessions define your sound.")
        }
        if discovery >= 0.7 {
            return ("Sound Explorer", "You love discovering fresh tracks and artists.")
        }
        if energy >= 0.72 {
            return ("Energy Driver", "High-tempo grooves keep your day moving.")
        }
        if energy <= 0.4 {
            return ("Velvet Chill Listener", "Smooth melodies and calm vibes lead your rotation.")
        }
        return ("Timeless Curator", "A balanced blend of favourites and fresh picks.")
    }
}
