import Foundation
import BitChordCore

// Ports playback/Autoplay.kt and the AutoPlay constants of PlaybackService.kt.

/// Where AutoPlay and "Start radio" get related songs.
///
/// Declared here because PlaybackQueue depends only on Core. The app backs it with InnerTube's
/// radio (YouTube Music's `RDAMVM<videoId>` watch queue) and, for source-backed tracks, with a
/// Sources/InnerTube search that finds the track's YouTube counterpart.
public protocol AutoplayRadioSource: Sendable {
    /// The YouTube id that should seed a station for `song`, or nil when it has none.
    ///
    /// Module tracks do not carry YouTube ids, so they are matched on YouTube before the radio
    /// request (Android's `youtubeSeedFor`). The default returns `song.videoId`, which is right for
    /// every catalogue row, and nil for a file on this device, whose id is a local URI.
    func youtubeSeed(for song: Song) async -> String?

    /// The related tracks YouTube Music's radio for `seedVideoId` lists, in order. Throws on a
    /// network or parse failure, which AutoPlay distinguishes from an empty station.
    func radio(seedVideoId: String) async throws -> [Song]
}

extension AutoplayRadioSource {
    /// Android passes a device file's `content://` id to YouTube's radio as it is, and the request
    /// fails every time the queue reaches one; there is no station to find for a local URI.
    public func youtubeSeed(for song: Song) async -> String? { song.isDeviceFile ? nil : song.videoId }
}

/// Loads, de-duplicates and tags AutoPlay batches and explicit stations.
public struct AutoplayLoader: Sendable {
    /// Most AutoPlay-suggested tracks kept queued ahead of the current one at once.
    public static let maxQueuedAutoplay = 10
    /// A full first page for an explicitly requested station ("Start radio"), before AutoPlay tops
    /// it up.
    public static let initialStationTracks = 24

    public let source: any AutoplayRadioSource

    public init(source: any AutoplayRadioSource) {
        self.source = source
    }

    /// Loads one batch related to `seedSong`: nothing already in `existing`, no recording twice, no
    /// artist taking over (see ``QueueBuilder``), at most `limit` tracks. Each comes back as a fresh
    /// AUTOPLAY entry carrying the seed's station name and "Playing from" source, so the whole
    /// station keeps naming itself after skips.
    ///
    /// An empty result (no YouTube seed, or nothing new in the mix) is not an error; a failed radio
    /// request throws.
    public func loadTracks(existing: [Song], seedSong: Song, limit: Int = maxQueuedAutoplay, smartDJ: SmartDJSelection? = nil) async throws -> [Song] {
        // Never send a local/offline device file as a Smart DJ radio seed, even if a custom
        // AutoplayRadioSource overrides `youtubeSeed(for:)` without filtering local URIs.
        if smartDJ != nil, seedSong.isDeviceFile { return [] }
        guard let seed = await source.youtubeSeed(for: seedSong) else { return [] }
        let related = try await source.radio(seedVideoId: seed)
        let candidates = smartDJ?.rank(related) ?? Autoplay2MixRanker.rank(related, seed: seedSong)
        return QueueBuilder.extend(existing: existing, candidates: candidates, limit: limit).map { song in
            var tagged = song
            // Always preserve the seed's routing metadata (including for Smart DJ) so stream
            // resolution, history and "Playing from" attribution match Build 23 exactly.
            tagged.radioName = seedSong.radioName
            tagged.playbackSource = seedSong.playbackSource
            tagged.playbackSourceType = seedSong.playbackSourceType
            tagged.playbackSourceId = seedSong.playbackSourceId
            return tagged.asQueueEntry(.autoplay)
        }
    }
}

/// What AutoPlay needs to know about a Listen Together party. The app fills it from
/// ListenTogether's state (PlaybackQueue does not depend on that module).
public struct AutoplayPartyContext: Hashable, Sendable {
    public struct Member: Hashable, Sendable {
        public var memberId: String
        public var isHost: Bool
        public var connected: Bool

        public init(memberId: String, isHost: Bool = false, connected: Bool = true) {
            self.memberId = memberId
            self.isHost = isHost
            self.connected = connected
        }
    }

    /// The party code; nil outside a party.
    public var code: String?
    /// This device's member id.
    public var yourMemberId: String?
    public var members: [Member]
    /// The party's own AutoPlay switch, which overrides this phone's while in the party.
    public var partyAutoplayEnabled: Bool
    /// The host has locked the party to their own controls.
    public var hostOnlyControl: Bool
    /// This device is a listener in a party its host controls: queue edits are refused.
    public var controlsLocked: Bool
    /// The party's canonical queue after its current track, as queue songs (manual tracks
    /// `.userQueue`, AutoPlay's `.autoplay`). A tap on a song while in a party keeps only the manual ones.
    public var upcomingTracks: [Song]

    /// Not in a party.
    public static let solo = AutoplayPartyContext()

    public init(
        code: String? = nil,
        yourMemberId: String? = nil,
        members: [Member] = [],
        partyAutoplayEnabled: Bool = true,
        hostOnlyControl: Bool = false,
        controlsLocked: Bool = false,
        upcomingTracks: [Song] = []
    ) {
        self.code = code
        self.yourMemberId = yourMemberId
        self.members = members
        self.partyAutoplayEnabled = partyAutoplayEnabled
        self.hostOnlyControl = hostOnlyControl
        self.controlsLocked = controlsLocked
        self.upcomingTracks = upcomingTracks
    }

    public var inParty: Bool { code != nil }
}

/// The questions AutoPlay asks before it does anything.
public enum AutoplayPolicy {
    /// Most tracks a party member may have queued ahead of the party's current one.
    public static let maxPartyUpcoming = 25

    /// How long a party supplier waits for its AutoPlay tracks to appear in the party's queue before
    /// treating them as refused. See ``PlaybackQueueController/partyAutoplaySupplier``.
    public static let partyQueueEchoTimeout: Duration = .seconds(5)

    /// A radio that came back empty or failed while the current track is the last one gets one
    /// more try after this long: bounded, so a radio with no usable unique songs doesn't turn into
    /// permanent background polling.
    public static let emptyRefreshDelay: Duration = .seconds(2)
    public static let maxEmptyRefreshes = 1

    /// Whether AutoPlay is on for the music this device is playing.
    ///
    /// In a party it is the party's setting and not this phone's: AutoPlay is shared there, so one
    /// member's preference can't be what decides. `localPreference` (AppSettings.autoplay) applies
    /// everywhere else. Shared by the queue and every surface that draws the toggle, because they
    /// went their own ways once and the result was a button that lied: the player read the local
    /// preference while the service obeyed the party's.
    public static func isEnabled(party: AutoplayPartyContext, localPreference: Bool) -> Bool {
        party.inParty ? party.partyAutoplayEnabled : localPreference
    }

    /// The one device in a party that tops the queue up, or nil if there is none.
    ///
    /// Everybody runs this over the same membership and gets the same answer, which is what stops
    /// five phones appending five different sets of suggestions to one queue. The host supplies
    /// while it is connected; otherwise the lowest connected member id takes over, chosen for being
    /// stable rather than for meaning anything.
    ///
    /// Except in a party locked to its host, where there is no stand-in: the server refuses a
    /// listener's `queueAdd` there (`host_only`), so electing one produced a control that was always
    /// refused. Returning nil lets AutoPlay wait for the host, which is the party's own policy.
    public static func supplierId(party: AutoplayPartyContext) -> String? {
        guard party.inParty else { return nil }
        let host = party.members.first { $0.isHost && $0.connected }?.memberId
        if party.hostOnlyControl { return host }
        return host ?? party.members.filter(\.connected).map(\.memberId).min()
    }

    /// Whether AutoPlay should forget its last seed and try the current track again.
    ///
    /// A completed load normally leaves its seed behind to de-duplicate the several callbacks one
    /// queue edit causes. If the edit leaves the current track with nothing after it, though, the
    /// seed is no longer useful: keeping it would make an enabled AutoPlay queue stay empty forever.
    public static func queueNeedsRefresh(
        enabled: Bool,
        repeatAll: Bool,
        currentIndex: Int,
        itemCount: Int,
        loadInProgress: Bool
    ) -> Bool {
        enabled && !repeatAll && !loadInProgress && currentIndex >= 0 && currentIndex == itemCount - 1
    }
}

// MARK: - AutoPlay 2.0 (genre, mood, language & artist-diversity mix)

/// Pure on-device ranking for ordinary AutoPlay 2.0.
/// - Preserves original radio order as tiebreaker (keeps YouTube Music's relevance intact).
/// - Matches script/language vibe of the seed song (e.g., Tamil, English, Hindi, etc.).
/// - Scores genre/mood keyword affinity from titles/albums/radioName.
/// - Spaces out tracks by the same artist so the mix never floods back-to-back songs.
public enum Autoplay2MixRanker {
    private static let moodKeywords: [[String]] = [
        ["lofi", "lo-fi", "chill", "ambient", "sleep", "calm", "soft", "acoustic", "unplugged", "melody"],
        ["party", "dance", "club", "dj", "remix", "edm", "bass", "kuthu", "mass", "banger", "beat"],
        ["sad", "heartbreak", "breakup", "pain", "alone", "emotional", "miss"],
        ["love", "romantic", "romance", "kadhal", "pyaar", "ishq", "feel"],
        ["workout", "gym", "beast", "energy", "hype", "power", "motivation"],
        ["classic", "retro", "90s", "80s", "old", "evergreen", "gold", "vintage"],
        ["devotional", "bhajan", "mantra", "gospel", "worship", "spiritual"],
        ["rap", "hip hop", "hip-hop", "drill", "trap", "freestyle"],
    ]

    public static func detectedMoodGroups(for song: Song) -> Set<Int> {
        let haystack = [song.title, song.albumName ?? "", song.radioName ?? "", song.playbackSource ?? ""]
            .joined(separator: " ")
            .lowercased()
        var matches = Set<Int>()
        for (idx, group) in moodKeywords.enumerated() {
            if group.contains(where: { haystack.contains($0) }) {
                matches.insert(idx)
            }
        }
        return matches
    }

    public static func rank(_ candidates: [Song], seed: Song) -> [Song] {
        guard candidates.count > 1 else { return candidates }
        let seedLang = SmartDJLanguageHint.detect(in: seed.title + " " + seed.artist)
        let seedMoods = detectedMoodGroups(for: seed)
        let seedArtists = QueueBuilder.artistSet(seed.artist)

        let scored = candidates.enumerated().map { index, song -> (song: Song, score: Int, index: Int) in
            var score = 0
            let lang = SmartDJLanguageHint.detect(in: song.title + " " + song.artist)
            if lang == seedLang { score += 40 }
            if !seedMoods.isEmpty {
                let songMoods = detectedMoodGroups(for: song)
                score += seedMoods.intersection(songMoods).count * 25
            }
            let artists = QueueBuilder.artistSet(song.artist)
            // Keep tracks from the same artist slightly below fresh related artists to mimic Spotify Radio.
            if !artists.isEmpty, !seedArtists.isEmpty, !artists.isDisjoint(with: seedArtists) {
                score -= 10
            }
            return (song, score, index)
        }
        .sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.index < rhs.index
        }
        .map(\.song)

        // Artist-spacing pass: avoid consecutive tracks from the same artist whenever another track exists.
        var remaining = scored
        var arranged: [Song] = []
        arranged.reserveCapacity(scored.count)
        var lastArtists = seedArtists

        while !remaining.isEmpty {
            if let pickIdx = remaining.firstIndex(where: { candidate in
                let artists = QueueBuilder.artistSet(candidate.artist)
                return artists.isEmpty || artists.isDisjoint(with: lastArtists)
            }) {
                let picked = remaining.remove(at: pickIdx)
                arranged.append(picked)
                lastArtists = QueueBuilder.artistSet(picked.artist)
            } else {
                let picked = remaining.removeFirst()
                arranged.append(picked)
                lastArtists = QueueBuilder.artistSet(picked.artist)
            }
        }
        return arranged
    }
}

// MARK: - Smart DJ (on-device, no external AI)

/// On-device preference modes for Smart DJ. Existing radio providers supply playable catalogue
/// tracks; Smart DJ only selects, filters and orders them using listening history, liked songs and
/// skip feedback without replacing song IDs or routing metadata.
public enum SmartDJVibe: String, CaseIterable, Codable, Hashable, Sendable {
    case mix = "For You"
    case familiar = "Familiar favourites"
    case discovery = "Discover"
}

/// Lightweight script hint derived locally from track titles/artists so mixes respect Tamil,
/// English and other listening languages without any cloud call.
public enum SmartDJLanguageHint: String, Hashable, Sendable {
    case tamil
    case indic
    case cjk
    case arabic
    case cyrillic
    case latin

    public static func detect(in text: String) -> SmartDJLanguageHint {
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0B80...0x0BFF: return .tamil
            case 0x0900...0x0D7F: return .indic
            case 0x3040...0x30FF, 0x4E00...0x9FFF, 0xAC00...0xD7AF: return .cjk
            case 0x0600...0x06FF: return .arabic
            case 0x0400...0x04FF: return .cyrillic
            default: continue
            }
        }
        return .latin
    }

    public static func preferredLanguages(from history: [Song]) -> Set<SmartDJLanguageHint> {
        guard !history.isEmpty else { return [] }
        var counts: [SmartDJLanguageHint: Int] = [:]
        for song in history {
            let hint = detect(in: song.title + " " + song.artist)
            counts[hint, default: 0] += 1
        }
        return Set(counts.filter { $0.value >= 1 }.keys)
    }

    /// Best BCP-47 voice language for on-device announcements of a song or mix.
    public var speechLanguage: String {
        switch self {
        case .tamil: return "ta-IN"
        default: return "en-IN"
        }
    }
}

/// Immutable selection snapshot for one bounded recommendation fetch.
public struct SmartDJSelection: Sendable {
    public var vibe: SmartDJVibe
    public var history: [Song]
    public var ratings: [String: LikeStatus]
    public var skipped: [Song]
    public var preferredLanguages: Set<SmartDJLanguageHint>

    public init(
        vibe: SmartDJVibe,
        history: [Song],
        ratings: [String: LikeStatus] = [:],
        skipped: [Song] = [],
        preferredLanguages: Set<SmartDJLanguageHint>? = nil
    ) {
        self.vibe = vibe
        self.history = history
        self.ratings = ratings
        self.skipped = skipped
        self.preferredLanguages = preferredLanguages ?? SmartDJLanguageHint.preferredLanguages(from: history)
    }

    /// Rotates through distinct familiar artists (prioritizing liked tracks) while skipping
    /// disliked, recently skipped and local-only files. Falls back cleanly to `current`.
    public func seed(current: Song, round: Int, request: Song? = nil) -> Song {
        if let request, request.canStartStation, !request.isDeviceFile { return request }
        var seenArtists = Set<String>()
        let eligible = history.filter { song in
            song.canStartStation && !song.isDeviceFile &&
            ratings[song.videoId] != .dislike &&
            !skipped.contains(where: { QueueBuilder.isSameRecording($0, song) })
        }
        let liked = eligible.filter { ratings[$0.videoId] == .like }
        let choices = (liked + eligible).filter { song in
            let key = QueueBuilder.artistSet(song.artist).min() ?? song.videoId
            return seenArtists.insert(key).inserted
        }
        guard !choices.isEmpty else { return current }
        if vibe == .mix, round % 2 == 0, current.canStartStation, !current.isDeviceFile {
            return current
        }
        let step = vibe == .mix ? (round / 2) : round
        return choices[step % choices.count]
    }

    /// Stable ranking preserving radio relevance inside each bucket.
    /// - Filters out unresolvable/device-only tracks, disliked songs and recently skipped recordings.
    /// - Balances familiar favorites with fresh discoveries and boosts language matches.
    /// - Never mutates or synthesizes song identifiers or metadata.
    public func rank(_ songs: [Song]) -> [Song] {
        let knownArtists = Set(history.flatMap { QueueBuilder.artistSet($0.artist) })
        let skippedArtists = Set(skipped.flatMap { QueueBuilder.artistSet($0.artist) })
        let knownIDs = Set(history.map(\.videoId))

        let eligible = songs.filter { song in
            !song.videoId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            song.canStartStation &&
            !song.isDeviceFile &&
            ratings[song.videoId] != .dislike &&
            !skipped.contains(where: { QueueBuilder.isSameRecording($0, song) })
        }

        var familiar: [Song] = []
        var fresh: [Song] = []
        var demoted: [Song] = []

        for song in eligible {
            let artists = QueueBuilder.artistSet(song.artist)
            if ratings[song.videoId] == .like {
                familiar.append(song)
            } else if !artists.isEmpty, !artists.isDisjoint(with: skippedArtists) {
                demoted.append(song)
            } else if knownIDs.contains(song.videoId) || (!artists.isEmpty && !artists.isDisjoint(with: knownArtists)) {
                familiar.append(song)
            } else {
                fresh.append(song)
            }
        }

        if !preferredLanguages.isEmpty {
            let matchesLang: (Song) -> Bool = { song in
                preferredLanguages.contains(SmartDJLanguageHint.detect(in: song.title + " " + song.artist))
            }
            familiar = familiar.filter(matchesLang) + familiar.filter { !matchesLang($0) }
            fresh = fresh.filter(matchesLang) + fresh.filter { !matchesLang($0) }
        }

        switch vibe {
        case .familiar:
            return familiar + fresh + demoted
        case .discovery:
            return fresh + familiar + demoted
        case .mix:
            var interleaved: [Song] = []
            interleaved.reserveCapacity(familiar.count + fresh.count + demoted.count)
            for index in 0..<max(familiar.count, fresh.count) {
                if index < familiar.count { interleaved.append(familiar[index]) }
                if index < fresh.count { interleaved.append(fresh[index]) }
            }
            return interleaved + demoted
        }
    }
}

/// Pure, bounded commentary messages generated on-device (no generative AI API).
public enum SmartDJCommentary {
    public static func activation() -> String {
        "Smart DJ is on. Building a mix from your listening history."
    }

    public static func vibeChange(_ vibe: SmartDJVibe) -> String {
        switch vibe {
        case .mix: return "Switching back to a balanced mix for you."
        case .familiar: return "Playing more of your familiar favourites."
        case .discovery: return "Branching out with fresh picks for you."
        }
    }

    public static func introducing(song: Song, isSetStart: Bool) -> String? {
        let artist = song.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = song.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !artist.isEmpty && !title.isEmpty {
            return isSetStart ? "Starting the set with \(title) by \(artist)." : "Keeping the mix going with \(artist)."
        }
        if !artist.isEmpty {
            return isSetStart ? "Starting the set with \(artist)." : "Keeping the mix going with \(artist)."
        }
        if !title.isEmpty {
            return isSetStart ? "Up next, \(title)." : "Continuing your mix with \(title)."
        }
        return nil
    }
}
