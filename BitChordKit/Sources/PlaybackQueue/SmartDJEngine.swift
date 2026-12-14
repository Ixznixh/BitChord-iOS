import BitChordCore
import Foundation

/// Built-in mood and intent presets for local Smart DJ sessions.
public enum SmartDJMood: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case autoForNow = "auto"
    case focus = "focus"
    case workout = "workout"
    case chill = "chill"
    case discover = "discover"

    public var id: String { rawValue }
}

/// Time-of-day window used by ``SmartDJMood/autoForNow`` and query generation.
public enum SmartDJTimeSlot: String, CaseIterable, Hashable, Sendable {
    case morning
    case afternoon
    case evening
    case lateNight

    public static func from(hour: Int) -> SmartDJTimeSlot {
        switch hour {
        case 5...11: return .morning
        case 12...16: return .afternoon
        case 17...21: return .evening
        default: return .lateNight
        }
    }
}

/// Persisted on-device affinity weights driven by skips, completed listens, and likes.
/// Stored strictly in local `UserDefaults`; never leaves the device.
public final class SmartDJFeedbackStore: @unchecked Sendable {
    private struct Payload: Codable {
        var songWeights: [String: Double] = [:]
        var artistWeights: [String: Double] = [:]
        var skippedUntil: [String: TimeInterval] = [:]
    }

    private static let storageKey = "bitchord_smart_dj_feedback_v1"
    private static let maxEntries = 250
    private static let skipCooldownSeconds: TimeInterval = 6 * 3_600

    private let defaults: UserDefaults?
    private let lock = NSLock()
    private var payload: Payload

    public init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        if let data = defaults?.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(Payload.self, from: data) {
            self.payload = decoded
        } else {
            self.payload = Payload()
        }
    }

    public func recordCompletedListen(_ song: Song) {
        adjust(song: song, songDelta: 2.0, artistDelta: 1.0, suppressUntil: nil)
    }

    public func recordEarlySkip(_ song: Song, now: Date = Date()) {
        adjust(
            song: song,
            songDelta: -2.5,
            artistDelta: -0.75,
            suppressUntil: now.addingTimeInterval(Self.skipCooldownSeconds).timeIntervalSince1970
        )
    }

    public func recordLike(_ song: Song) {
        adjust(song: song, songDelta: 3.5, artistDelta: 1.5, suppressUntil: 0)
    }

    public func recordDislike(_ song: Song, now: Date = Date()) {
        adjust(
            song: song,
            songDelta: -6.0,
            artistDelta: -2.0,
            suppressUntil: now.addingTimeInterval(Self.skipCooldownSeconds * 4).timeIntervalSince1970
        )
    }

    public func weight(for song: Song) -> Double {
        let artistKey = leadArtistKey(song.artist)
        return lock.withLock {
            let songScore = payload.songWeights[song.videoId] ?? 0
            let artistScore = artistKey.flatMap { payload.artistWeights[$0] } ?? 0
            return songScore + artistScore * 0.65
        }
    }

    public func isTemporarilySuppressed(_ song: Song, now: Date = Date()) -> Bool {
        lock.withLock {
            guard let expiry = payload.skippedUntil[song.videoId], expiry > 0 else { return false }
            return expiry > now.timeIntervalSince1970
        }
    }

    public func clearAll() {
        lock.withLock {
            payload = Payload()
            defaults?.removeObject(forKey: Self.storageKey)
        }
    }

    private func adjust(song: Song, songDelta: Double, artistDelta: Double, suppressUntil: TimeInterval?) {
        let videoId = song.videoId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !videoId.isEmpty else { return }
        let artistKey = leadArtistKey(song.artist)

        lock.withLock {
            let currentSong = payload.songWeights[videoId] ?? 0
            payload.songWeights[videoId] = min(20, max(-20, currentSong + songDelta))
            if let artistKey {
                let currentArtist = payload.artistWeights[artistKey] ?? 0
                payload.artistWeights[artistKey] = min(20, max(-20, currentArtist + artistDelta))
            }
            if let suppressUntil {
                if suppressUntil == 0 {
                    payload.skippedUntil.removeValue(forKey: videoId)
                } else {
                    payload.skippedUntil[videoId] = suppressUntil
                }
            }
            trimIfNeeded(&payload.songWeights)
            trimIfNeeded(&payload.artistWeights)
            if let encoded = try? JSONEncoder().encode(payload) {
                defaults?.set(encoded, forKey: Self.storageKey)
            }
        }
    }

    private func trimIfNeeded(_ map: inout [String: Double]) {
        guard map.count > Self.maxEntries else { return }
        let weakest = map.sorted { abs($0.value) < abs($1.value) }.prefix(map.count - Self.maxEntries)
        for item in weakest { map.removeValue(forKey: item.key) }
    }

    private func leadArtistKey(_ raw: String) -> String? {
        QueueBuilder.artistSet(raw).min()
    }
}

/// Inputs gathered locally from listening history, likes, recent searches, and device clock.
public struct SmartDJSeedContext: Sendable {
    public var familiarSongs: [Song]
    public var fallbackLibrarySongs: [Song]
    public var favoriteArtists: [String]
    public var favoriteGenres: [String]
    public var likedVideoIds: Set<String>
    public var dislikedVideoIds: Set<String>
    public var recentQueries: [String]
    public var hourOfDay: Int
    public var personalizationEnabled: Bool

    public init(
        familiarSongs: [Song] = [],
        fallbackLibrarySongs: [Song] = [],
        favoriteArtists: [String] = [],
        favoriteGenres: [String] = [],
        likedVideoIds: Set<String> = [],
        dislikedVideoIds: Set<String> = [],
        recentQueries: [String] = [],
        hourOfDay: Int = 12,
        personalizationEnabled: Bool = true
    ) {
        self.familiarSongs = familiarSongs
        self.fallbackLibrarySongs = fallbackLibrarySongs
        self.favoriteArtists = favoriteArtists
        self.favoriteGenres = favoriteGenres
        self.likedVideoIds = likedVideoIds
        self.dislikedVideoIds = dislikedVideoIds
        self.recentQueries = recentQueries
        self.hourOfDay = hourOfDay
        self.personalizationEnabled = personalizationEnabled
    }
}

/// Read-only music source adapter backing Smart DJ discovery without external AI services.
public protocol SmartDJCatalogSource: Sendable {
    func radioTracks(for seedVideoId: String) async throws -> [Song]
    func searchTracks(query: String) async throws -> [Song]
}

public struct SmartDJMix: Hashable, Sendable {
    public var mood: SmartDJMood
    public var timeSlot: SmartDJTimeSlot
    public var tracks: [Song]
    public var familiarCount: Int
    public var discoveryCount: Int
    public var personalized: Bool

    public init(
        mood: SmartDJMood,
        timeSlot: SmartDJTimeSlot,
        tracks: [Song],
        familiarCount: Int,
        discoveryCount: Int,
        personalized: Bool
    ) {
        self.mood = mood
        self.timeSlot = timeSlot
        self.tracks = tracks
        self.familiarCount = familiarCount
        self.discoveryCount = discoveryCount
        self.personalized = personalized
    }
}

/// Builds balanced, duplicate-free, local-first Smart DJ queues combining familiar favorites
/// with fresh discovery candidates adapted to time of day, mood, skips, and likes.
public enum SmartDJSessionBuilder {
    public static let defaultLimit = 24

    public static func discoveryQueries(
        mood: SmartDJMood,
        timeSlot: SmartDJTimeSlot,
        context: SmartDJSeedContext
    ) -> [String] {
        let baseKeyword: String = switch mood {
        case .focus: "instrumental focus music"
        case .workout: "upbeat workout hits"
        case .chill: "chill acoustic mellow"
        case .discover: "new indie electronic discovery"
        case .autoForNow:
            switch timeSlot {
            case .morning: "morning acoustic feel good"
            case .afternoon: "indie groove focus hits"
            case .evening: "evening chill rnb pop"
            case .lateNight: "late night ambient lo-fi"
            }
        }

        guard context.personalizationEnabled else {
            return [baseKeyword]
        }

        var queries: [String] = []
        if let genre = context.favoriteGenres.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            queries.append("\(genre) \(baseKeyword)")
        }
        if let artist = context.favoriteArtists.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            let flavor = switch mood {
            case .focus: "instrumental chill"
            case .workout: "upbeat remix"
            case .chill: "acoustic chill"
            case .discover: "similar artists"
            case .autoForNow: timeSlot == .lateNight ? "late night" : "essential mix"
            }
            queries.append("\(artist) \(flavor)")
        }
        if queries.isEmpty, let query = context.recentQueries.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            queries.append(query)
        }
        if !queries.contains(baseKeyword) {
            queries.append(baseKeyword)
        }
        return Array(queries.prefix(2))
    }

    public static func buildMix(
        mood: SmartDJMood,
        context: SmartDJSeedContext,
        feedback: SmartDJFeedbackStore,
        catalog: (any SmartDJCatalogSource)?,
        limit: Int = defaultLimit,
        now: Date = Date()
    ) async -> SmartDJMix {
        let timeSlot = SmartDJTimeSlot.from(hour: context.hourOfDay)
        let personalized = context.personalizationEnabled

        let rawFamiliar: [Song] = personalized ? context.familiarSongs : []
        let filteredFamiliar = filterEligible(
            rawFamiliar + (personalized ? [] : context.fallbackLibrarySongs),
            disliked: context.dislikedVideoIds,
            feedback: personalized ? feedback : nil,
            now: now
        )
        let rankedFamiliar = scoreAndOrder(
            filteredFamiliar,
            context: context,
            feedback: personalized ? feedback : nil,
            isFamiliar: true
        )

        var discoveryCandidates: [Song] = []
        if let catalog {
            if personalized {
                let radioSeeds = rankedFamiliar
                    .filter { !$0.isDeviceFile }
                    .prefix(2)
                for seed in radioSeeds {
                    if let related = try? await catalog.radioTracks(for: seed.videoId) {
                        discoveryCandidates.append(contentsOf: related)
                    }
                }
            }
            for query in discoveryQueries(mood: mood, timeSlot: timeSlot, context: context) {
                if let hits = try? await catalog.searchTracks(query: query) {
                    discoveryCandidates.append(contentsOf: hits)
                }
            }
        }
        if discoveryCandidates.isEmpty {
            discoveryCandidates = context.fallbackLibrarySongs
        }

        let filteredDiscovery = filterEligible(
            discoveryCandidates,
            disliked: context.dislikedVideoIds,
            feedback: personalized ? feedback : nil,
            now: now
        )
        let rankedDiscovery = scoreAndOrder(
            filteredDiscovery,
            context: context,
            feedback: personalized ? feedback : nil,
            isFamiliar: false
        )

        let combined = interleaveBalanced(
            familiar: rankedFamiliar,
            discovery: rankedDiscovery,
            mood: mood,
            limit: limit
        )
        let familiarKeys = rankedFamiliar
        let familiarCount = combined.filter { song in
            familiarKeys.contains { QueueBuilder.isSameRecording($0, song) }
        }.count
        let tagged = combined.map { $0.asQueueEntry(.autoplay) }

        return SmartDJMix(
            mood: mood,
            timeSlot: timeSlot,
            tracks: tagged,
            familiarCount: familiarCount,
            discoveryCount: max(0, tagged.count - familiarCount),
            personalized: personalized
        )
    }

    private static func filterEligible(
        _ songs: [Song],
        disliked: Set<String>,
        feedback: SmartDJFeedbackStore?,
        now: Date
    ) -> [Song] {
        var unique: [Song] = []
        for song in songs {
            guard !song.videoId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            guard !disliked.contains(song.videoId) else { continue }
            if let feedback, feedback.isTemporarilySuppressed(song, now: now) { continue }
            if unique.contains(where: { QueueBuilder.isSameRecording($0, song) }) { continue }
            unique.append(song)
        }
        return unique
    }

    private static func scoreAndOrder(
        _ songs: [Song],
        context: SmartDJSeedContext,
        feedback: SmartDJFeedbackStore?,
        isFamiliar: Bool
    ) -> [Song] {
        let favArtists = Set(context.favoriteArtists.map { $0.lowercased() })
        return songs.enumerated().sorted { lhs, rhs in
            let s1 = affinityScore(
                song: lhs.element, index: lhs.offset, favArtists: favArtists,
                likedIds: context.likedVideoIds, feedback: feedback, isFamiliar: isFamiliar
            )
            let s2 = affinityScore(
                song: rhs.element, index: rhs.offset, favArtists: favArtists,
                likedIds: context.likedVideoIds, feedback: feedback, isFamiliar: isFamiliar
            )
            return s1 > s2
        }.map(\.element)
    }

    private static func affinityScore(
        song: Song,
        index: Int,
        favArtists: Set<String>,
        likedIds: Set<String>,
        feedback: SmartDJFeedbackStore?,
        isFamiliar: Bool
    ) -> Double {
        var score = max(0, 12.0 - Double(index) * 0.35)
        if likedIds.contains(song.videoId) { score += 3.0 }
        let artists = QueueBuilder.artistSet(song.artist)
        if !artists.isDisjoint(with: favArtists) { score += isFamiliar ? 1.5 : 2.0 }
        if let feedback { score += feedback.weight(for: song) }
        return score
    }

    /// Alternates familiar anchors and fresh discoveries cleanly while enforcing QueueBuilder's
    /// duplicate-recording and per-artist caps so one artist never takes over the mix.
    private static func interleaveBalanced(
        familiar: [Song],
        discovery: [Song],
        mood: SmartDJMood,
        limit: Int
    ) -> [Song] {
        let ratioDiscoveryFirst = mood == .discover ? 3 : 2
        let ratioFamiliarStep = mood == .discover ? 1 : 1
        var famIdx = 0
        var disIdx = 0
        var chosen: [Song] = []
        var artistCounts: [String: Int] = [:]

        func accept(_ candidate: Song) -> Bool {
            if chosen.contains(where: { QueueBuilder.isSameRecording($0, candidate) }) { return false }
            if let key = QueueBuilder.artistSet(candidate.artist).min() {
                let count = artistCounts[key] ?? 0
                if count >= QueueBuilder.perArtistLimit { return false }
                artistCounts[key] = count + 1
            }
            chosen.append(candidate)
            return true
        }

        // Open on a confident anchor if available unless pure discovery mode.
        if mood != .discover {
            while famIdx < familiar.count && chosen.isEmpty {
                let candidate = familiar[famIdx]
                famIdx += 1
                _ = accept(candidate)
            }
        }

        while chosen.count < limit && (famIdx < familiar.count || disIdx < discovery.count) {
            var addedDiscovery = 0
            while chosen.count < limit && addedDiscovery < ratioDiscoveryFirst && disIdx < discovery.count {
                let candidate = discovery[disIdx]
                disIdx += 1
                if accept(candidate) { addedDiscovery += 1 }
            }
            var addedFamiliar = 0
            while chosen.count < limit && addedFamiliar < ratioFamiliarStep && famIdx < familiar.count {
                let candidate = familiar[famIdx]
                famIdx += 1
                if accept(candidate) { addedFamiliar += 1 }
            }
            if addedDiscovery == 0 && addedFamiliar == 0 {
                // Loosen artist cap once pools are otherwise exhausted so requested mix stays full.
                break
            }
        }

        if chosen.count < limit {
            for song in (discovery + familiar) where chosen.count < limit {
                if !chosen.contains(where: { QueueBuilder.isSameRecording($0, song) }) {
                    chosen.append(song)
                }
            }
        }
        return Array(chosen.prefix(limit))
    }
}
