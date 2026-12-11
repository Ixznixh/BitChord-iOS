import BitChordCore
import Foundation

/// lrc.red — Apple Music TTML, per-syllable, filed by ISRC.
///
/// Every document lives at `https://lrc.red/s/{ISRC}.ttml`, so a track whose recording is
/// already known costs one request and cannot come back as the wrong edit. Without an ISRC,
/// `/search.json?q=` is asked with title and artist and filtered strictly by ``best(hits:title:artist:durationMs:)``.
public struct LrcRedProvider: LyricsProvider, Sendable {
    public struct Hit: Decodable, Equatable, Sendable {
        public let isrc: String?
        public let title: String?
        public let artist: String?
        public let album: String?
        public let year: Int?
        public let duration: Double?

        public init(isrc: String? = nil, title: String? = nil, artist: String? = nil, album: String? = nil, year: Int? = nil, duration: Double? = nil) {
            self.isrc = isrc
            self.title = title
            self.artist = artist
            self.album = album
            self.year = year
            self.duration = duration
        }
    }

    private struct SearchResponse: Decodable {
        let hits: [Hit]?
        let next: String?
    }

    private static let base = "https://lrc.red/"
    private static let durationToleranceSeconds = 3.0
    private static let isrcPattern = LyricsRegex(#"^[A-Z]{2}[A-Z0-9]{3}\d{7}$"#)
    private static let bracketed = LyricsRegex(#"[(\[][^)\]]*[)\]]"#)
    private static let whitespace = LyricsRegex(#"\s+"#)
    private static let artistSeparators = LyricsRegex(
        #"\s*(?:,|&|;|/|\s+and\s+|\s+x\s+|\s+with\s+|\s+feat\.?\s+|\s+ft\.?\s+)\s*"#,
        caseInsensitive: true
    )
    private static let versionWords: Set<String> = [
        "live", "remix", "remixed", "mix", "acoustic", "unplugged", "instrumental",
        "karaoke", "cappella", "acapella", "demo", "edit", "version", "cover",
        "sped", "slowed", "reverb", "nightcore", "lofi", "orchestral", "extended",
    ]

    private let http: LyricsHTTP

    public init(session: URLSession = BitChordHTTP.session) {
        http = LyricsHTTP(session: session)
    }

    /// Canonical `https://lrc.red/s/{ISRC}.ttml` URL for a valid ISRC, or nil.
    public static func documentUrl(isrc: String) -> String? {
        let trimmed = isrc.kTrimmed.uppercased()
        guard isrcPattern.matches(trimmed) else { return nil }
        return "\(base)s/\(trimmed).ttml"
    }

    public func lyrics(for request: LyricsProviderRequest) async throws -> LyricsProviderAnswer? {
        let known = request.isrc.flatMap(Self.documentUrl(isrc:))
        if let known, let lines = await document(url: known) {
            return LyricsProviderAnswer(lines: lines, isrc: request.isrc?.kTrimmed.uppercased())
        }

        let query = "\(request.title) \(request.artist)".kTrimmed
        guard !query.isEmpty,
              let url = LyricsURL.make("\(Self.base)search.json", [("q", query)]),
              let body = await http.get(url),
              let decoded = try? JSONDecoder().decode(SearchResponse.self, from: Data(body.utf8)),
              let hits = decoded.hits,
              let hit = Self.best(hits: hits, title: request.title, artist: request.artist, durationMs: request.durationMs),
              let hitISRC = hit.isrc,
              let found = Self.documentUrl(isrc: hitISRC),
              found != known,
              let lines = await document(url: found)
        else { return nil }

        return LyricsProviderAnswer(lines: lines, isrc: hitISRC.kTrimmed.uppercased())
    }

    private func document(url: String) async -> [LyricLine]? {
        guard let parsed = URL(string: url),
              let body = await http.get(parsed)
        else { return nil }
        return TTMLLyrics.parse(body).nonEmpty
    }

    /// Selects the closest matching hit that shares title core, version words, artist, and duration.
    public static func best(hits: [Hit], title: String, artist: String, durationMs: Int) -> Hit? {
        let wantedTitle = coreOf(title)
        let wantedVersion = versionOf(title)
        let wantedArtists = artistsOf(artist)
        let seconds = Double(durationMs) / 1000.0

        func distance(_ hit: Hit) -> Double {
            guard durationMs > 0, let duration = hit.duration else { return 0.0 }
            return abs(duration - seconds)
        }

        return hits
            .filter { hit in
                guard let name = hit.title,
                      let isrc = hit.isrc,
                      documentUrl(isrc: isrc) != nil
                else { return false }
                let artistMatches = wantedArtists.isEmpty || !artistsOf(hit.artist ?? "").isDisjoint(with: wantedArtists)
                return coreOf(name) == wantedTitle
                    && versionOf(name) == wantedVersion
                    && artistMatches
                    && distance(hit) <= durationToleranceSeconds
            }
            .min { distance($0) < distance($1) }
    }

    private static func coreOf(_ title: String) -> String {
        let stripped = bracketed.replacing(in: title, with: " ")
        let beforeDash = stripped.components(separatedBy: " - ").first ?? stripped
        let core = normalized(beforeDash)
        return core.isEmpty ? normalized(title) : core
    }

    private static func versionOf(_ title: String) -> Set<String> {
        let bracketParts = bracketed.allMatches(in: title).map(\.value).joined(separator: " ")
        let dashParts: String
        if let range = title.range(of: " - ") {
            dashParts = String(title[range.upperBound...])
        } else {
            dashParts = ""
        }
        let words = normalized("\(bracketParts) \(dashParts)").split(separator: " ").map(String.init)
        return Set(words.filter { versionWords.contains($0) })
    }

    private static func artistsOf(_ artist: String) -> Set<String> {
        let parts = artistSeparators.split(artist).map(normalized).filter { !$0.isEmpty }
        return Set(parts)
    }

    private static func normalized(_ value: String) -> String {
        let folded = value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let cleaned = String(folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " })
        return whitespace.replacing(in: cleaned, with: " ").kTrimmed
    }
}
