import BitChordCore
import Foundation
import InnerTube
import Observation
import PlaybackQueue

/// Connects `SmartDJSessionBuilder` to local BitChord app data (Replay, LikeState, SearchHistory,
/// Downloads, and Home shelves) without external AI APIs or tracking servers.
@MainActor
@Observable
final class SmartDJCoordinator {
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored let feedback: SmartDJFeedbackStore
    @ObservationIgnored var catalogOverride: (any SmartDJCatalogSource)?

    var selectedMood: SmartDJMood = .autoForNow
    private(set) var isBuilding = false
    private(set) var lastMix: SmartDJMix?

    init(app: AppModel, feedback: SmartDJFeedbackStore) {
        self.app = app
        self.feedback = feedback
    }

    func mixTitle(for mood: SmartDJMood, hour: Int = Calendar.current.component(.hour, from: Date())) -> String {
        switch mood {
        case .autoForNow:
            switch SmartDJTimeSlot.from(hour: hour) {
            case .morning: return L10n.smartDjSlotMorning
            case .afternoon: return L10n.smartDjSlotAfternoon
            case .evening: return L10n.smartDjSlotEvening
            case .lateNight: return L10n.smartDjSlotLateNight
            }
        case .focus: return L10n.smartDjMoodFocus
        case .workout: return L10n.smartDjMoodWorkout
        case .chill: return L10n.smartDjMoodChill
        case .discover: return L10n.smartDjMoodDiscover
        }
    }

    func startSession(mood: SmartDJMood? = nil, homeSongs: [Song] = []) async {
        guard let app, !isBuilding else { return }
        let chosenMood = mood ?? selectedMood
        selectedMood = chosenMood
        isBuilding = true
        defer { isBuilding = false }

        let hour = Calendar.current.component(.hour, from: Date())
        let personalizationEnabled = app.settings.smartDjPersonalizationEnabled
        let likedIds = Set(app.likeState.overrides.compactMap { $0.value == .like ? $0.key : nil })
        let dislikedIds = Set(app.likeState.overrides.compactMap { $0.value == .dislike ? $0.key : nil })
        let recentQueries = app.searchHistory.recent.compactMap {
            let trimmed = $0.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        let replayStats = app.replayStats
        let replayPair = await Task.detached(priority: .userInitiated) {
            let year = replayStats.summary(for: .thisYear)
            let week = replayStats.summary(for: .thisWeek)
            return (year, week)
        }.value

        let offlineSongs = await app.downloadLibrary.listSongs(includeImported: true)

        var familiarSongs: [Song] = []
        if personalizationEnabled {
            if let mostReplayed = replayPair.0.mostReplayed?.song {
                familiarSongs.append(mostReplayed)
            }
            familiarSongs.append(contentsOf: replayPair.1.songs.map(\.song))
            familiarSongs.append(contentsOf: replayPair.0.songs.map(\.song))
            familiarSongs.append(contentsOf: homeSongs)
            familiarSongs.append(contentsOf: offlineSongs)
        } else {
            familiarSongs.append(contentsOf: homeSongs)
            familiarSongs.append(contentsOf: offlineSongs)
        }

        let artists = replayPair.0.artists.prefix(4).map(\.title)
        let genres = replayPair.0.genres.prefix(3).map(\.title)

        let context = SmartDJSeedContext(
            familiarSongs: familiarSongs,
            fallbackLibrarySongs: offlineSongs + homeSongs,
            favoriteArtists: artists,
            favoriteGenres: genres,
            likedVideoIds: likedIds,
            dislikedVideoIds: dislikedIds,
            recentQueries: recentQueries,
            hourOfDay: hour,
            personalizationEnabled: personalizationEnabled
        )

        let catalog: (any SmartDJCatalogSource)? = catalogOverride
            ?? (app.network.status.isOnline ? RepositorySmartDJSource(repository: app.repository) : nil)
        let mix = await SmartDJSessionBuilder.buildMix(
            mood: chosenMood,
            context: context,
            feedback: feedback,
            catalog: catalog
        )
        lastMix = mix

        guard !mix.tracks.isEmpty else {
            app.player.notice = QueueNotice(message: L10n.smartDjEmptyNotice, symbol: AppSymbol.error)
            return
        }

        let title = mixTitle(for: chosenMood, hour: hour)
        _ = app.player.play(
            mix.tracks,
            startAt: 0,
            source: QueueSource(title: title, type: .home)
        )
        Haptics.shared.play(.select)
        app.player.notice = QueueNotice(
            message: L10n.smartDjStarted(title, count: mix.tracks.count),
            symbol: "waveform.path.ecg"
        )
    }

    func resetPersonalization() {
        feedback.clearAll()
        lastMix = nil
        Haptics.shared.play(.select)
    }
}

private struct RepositorySmartDJSource: SmartDJCatalogSource {
    let repository: YTMusicRepository

    func radioTracks(for seedVideoId: String) async throws -> [Song] {
        try await repository.radio(videoId: seedVideoId)
    }

    func searchTracks(query: String) async throws -> [Song] {
        try await repository.search(query: query, filter: .songs).compactMap(\.song)
    }
}

/// Continuously adapts local Smart DJ taste weights from real skips, completed listens, and likes.
@MainActor
final class SmartDJFeedbackObserver: PlaybackEventObserver {
    private let feedback: SmartDJFeedbackStore
    private let isEnabled: () -> Bool

    init(feedback: SmartDJFeedbackStore, isEnabled: @escaping () -> Bool = { true }) {
        self.feedback = feedback
        self.isEnabled = isEnabled
    }

    func playback(
        didStart song: Song,
        durationMs: Int64,
        isPlaying: Bool,
        previous: Song?,
        previousListened: Bool,
        previousPositionMs: Int64
    ) {
        guard isEnabled(), let previous else { return }
        if previousListened {
            feedback.recordCompletedListen(previous)
        } else if previousPositionMs > 0 && previousPositionMs < 20_000 {
            feedback.recordEarlySkip(previous)
        }
    }

    func playback(didChangeLike status: LikeStatus, song: Song) {
        guard isEnabled() else { return }
        switch status {
        case .like: feedback.recordLike(song)
        case .dislike: feedback.recordDislike(song)
        case .indifferent: break
        }
    }
}
