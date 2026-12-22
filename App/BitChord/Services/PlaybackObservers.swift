import BitChordCore
import Foundation
import Integrations
import Playback
import Replay
import StreamResolution
import UIKit
import WidgetKit

// What PlaybackService.kt did alongside playing: scrobbling, Discord presence, the Replay listening
// record, YouTube Music history pings and the widget. Each one listens to PlayerController.

/// Last.fm and ListenBrainz: "now playing", then a scrobble once enough of the track has played
/// (ScrobbleTracker's timing rules), persisting failed scrobbles in ``ScrobbleQueue`` to flush
/// once connectivity returns.
@MainActor
final class ScrobblingObserver: PlaybackEventObserver {
    private let settings: AppSettings
    private let session: URLSession
    private let listenBrainz: ListenBrainzClient
    private let tracker: ScrobbleTracker
    private let queue: ScrobbleQueue
    private let gate: ScrobbleGate
    private let network: (any NetworkStatusProviding)?
    private var networkTask: Task<Void, Never>?
    private var accountTracker: ChangeTracker?
    private var startedAtMs: Int64 = 0
    private var pendingStart: (song: Song, durationMs: Int64)?

    init(
        settings: AppSettings,
        session: URLSession = BitChordHTTP.session,
        network: (any NetworkStatusProviding)? = nil,
        queue: ScrobbleQueue = ScrobbleQueue()
    ) {
        self.settings = settings
        self.session = session
        let listenBrainz = ListenBrainzClient(session: session)
        self.listenBrainz = listenBrainz
        self.queue = queue
        self.network = network
        // The submitters read the switches at the moment they fire, so turning scrobbling off takes
        // effect on the track already playing.
        let gate = ScrobbleGate(settings: settings, queue: queue)
        self.gate = gate
        tracker = ScrobbleTracker(
            configuration: Self.configuration(settings),
            nowPlaying: { event in
                let state = await gate.snapshot()
                guard state.lastFMNowPlaying else { return }
                let lastFM = LastFMClient(configuration: state.lastFMConfiguration, session: session)
                do {
                    try await lastFM.updateNowPlaying(
                        artist: event.artist,
                        track: event.title,
                        album: event.album,
                        durationSeconds: event.durationSeconds
                    )
                } catch {
                    TrackLog.w("Scrobbling", "Last.fm now-playing failed", error: error)
                }
            },
            scrobble: { event in
                let state = await gate.snapshot()
                guard state.lastFMScrobble else { return }
                let lastFM = LastFMClient(configuration: state.lastFMConfiguration, session: session)
                let outcome = await lastFM.scrobbleOutcome(
                    artist: event.artist,
                    track: event.title,
                    timestamp: event.timestamp,
                    album: event.album,
                    durationSeconds: event.durationSeconds
                )
                switch outcome {
                case .sent:
                    await queue.flush(
                        lastFM: lastFM,
                        canSendLastFM: state.lastFMScrobble,
                        lastFMGeneration: state.lastFMGeneration,
                        listenBrainz: listenBrainz,
                        listenBrainzToken: state.listenBrainzToken,
                        canSendListenBrainz: state.listenBrainzScrobble,
                        listenBrainzGeneration: state.listenBrainzGeneration
                    )
                case .retryLater, .rejectedPermanent:
                    await queue.enqueue(
                        PendingScrobble(
                            service: .lastFM,
                            artist: event.artist,
                            title: event.title,
                            album: event.album,
                            durationSeconds: event.durationSeconds,
                            timestamp: event.timestamp
                        ),
                        generation: state.lastFMGeneration
                    )
                }
            }
        )

        accountTracker = ChangeTracker.track({ [settings] in
            [settings.lastfmSessionKey, settings.listenBrainzToken]
        }, initial: false) { _ in
            Task { _ = await gate.snapshot() }
        }
        Task {
            await Self.flushPending(queue: queue, gate: gate, session: session, listenBrainz: listenBrainz)
        }
        if let network {
            networkTask = Task {
                for await status in network.statusUpdates() where status.isOnline {
                    await Self.flushPending(queue: queue, gate: gate, session: session, listenBrainz: listenBrainz)
                }
            }
        }
    }

    deinit {
        networkTask?.cancel()
    }

    private static func flushPending(
        queue: ScrobbleQueue,
        gate: ScrobbleGate,
        session: URLSession,
        listenBrainz: ListenBrainzClient
    ) async {
        let state = await gate.snapshot()
        let count = await queue.pendingCount()
        guard count > 0 else { return }
        let lastFM = LastFMClient(configuration: state.lastFMConfiguration, session: session)
        _ = await queue.flush(
            lastFM: lastFM,
            canSendLastFM: state.lastFMScrobble,
            lastFMGeneration: state.lastFMGeneration,
            listenBrainz: listenBrainz,
            listenBrainzToken: state.listenBrainzToken,
            canSendListenBrainz: state.listenBrainzScrobble,
            listenBrainzGeneration: state.listenBrainzGeneration
        )
    }

    private static func configuration(_ settings: AppSettings) -> ScrobbleTracker.Configuration {
        ScrobbleTracker.Configuration(
            minDurationSeconds: settings.scrobbleMinDuration,
            delayPercent: Double(settings.scrobbleDelayPercent),
            maxDelaySeconds: settings.scrobbleDelaySeconds,
            useNowPlaying: settings.lastfmNowPlaying,
            usePrimaryArtistOnly: settings.lastfmPrimaryArtistOnly
        )
    }

    private var anyEnabled: Bool {
        (settings.lastfmEnabled && !settings.lastfmSessionKey.isEmpty) || (settings.listenBrainzEnabled && !settings.listenBrainzToken.isEmpty)
    }

    func playback(didStart song: Song, durationMs: Int64, isPlaying: Bool, previous: Song?, previousListened: Bool, previousPositionMs: Int64) {
        let tracker = self.tracker
        let configuration = Self.configuration(settings)
        // A finished listen only when the track was listened to the end (an advance, a repeat, a
        // crossfade at its end): a skip is not a listen (Android `if (prevSong != null && ended …)`).
        if let previous, previousListened, anyEnabled, settings.listenBrainzEnabled {
            submitListenBrainzFinished(previous, endMs: previousPositionMs)
        }
        pendingStart = nil
        guard anyEnabled else { return }
        startedAtMs = Int64(Date().timeIntervalSince1970 * 1_000)
        Task { await tracker.updateConfiguration(configuration) }
        let session = self.session
        if network?.status.isOnline != false {
            let queue = self.queue
            let gate = self.gate
            let listenBrainz = self.listenBrainz
            Task { await Self.flushPending(queue: queue, gate: gate, session: session, listenBrainz: listenBrainz) }
        }
        if isPlaying {
            Task { await tracker.noteStarted(song: song, durationMs: durationMs > 0 ? durationMs : nil) }
            submitListenBrainzPlayingNow(song)
        } else {
            pendingStart = (song, durationMs)
        }
    }

    func playback(didChangePlaying isPlaying: Bool, song: Song, positionMs: Int64, durationMs: Int64) {
        guard anyEnabled else { return }
        let tracker = self.tracker
        if isPlaying, let pending = pendingStart, pending.song.videoId == song.videoId {
            pendingStart = nil
            // The listen starts when it's heard, not when the row was restored paused (Android
            // stamps listenBrainzStartMs on the first play too).
            startedAtMs = Int64(Date().timeIntervalSince1970 * 1_000)
            Task { await tracker.noteStarted(song: song, durationMs: durationMs > 0 ? durationMs : nil) }
            submitListenBrainzPlayingNow(song)
            return
        }
        Task { await tracker.notePlayingChanged(isPlaying: isPlaying, song: song, durationMs: durationMs > 0 ? durationMs : nil) }
    }

    func playbackDidStop() {
        let tracker = self.tracker
        Task { await tracker.noteStopped() }
    }

    private func submitListenBrainzPlayingNow(_ song: Song) {
        guard settings.listenBrainzEnabled, !settings.listenBrainzToken.isEmpty else { return }
        let token = settings.listenBrainzToken
        let primary = settings.listenBrainzPrimaryArtistOnly
        let client = listenBrainz
        Task { await client.submitPlayingNow(token: token, song: song, positionMs: 0, primaryArtistOnly: primary) }
    }

    private func submitListenBrainzFinished(_ song: Song, endMs: Int64) {
        guard !settings.listenBrainzToken.isEmpty, !song.title.isEmpty else { return }
        let token = settings.listenBrainzToken
        let primary = settings.listenBrainzPrimaryArtistOnly
        let client = listenBrainz
        let queue = self.queue
        let gate = self.gate
        let session = self.session
        let start = startedAtMs
        let end = start + max(endMs, 0)
        let parsedDuration = ScrobbleTiming.parseDurationSeconds(song.durationText)
        let durationSeconds = parsedDuration > 0 ? parsedDuration : nil
        let timestamp = start / 1_000
        Task {
            let state = await gate.snapshot()
            guard state.listenBrainzToken == token else { return }
            let outcome = await client.submitFinishedOutcome(
                token: token, song: song, startMs: start, endMs: end, primaryArtistOnly: primary
            )
            switch outcome {
            case .sent:
                await Self.flushPending(queue: queue, gate: gate, session: session, listenBrainz: client)
            case .retryLater, .rejectedPermanent:
                await queue.enqueue(
                    PendingScrobble(
                        service: .listenBrainz,
                        artist: primary ? ArtistCredit.primary(of: song.artist) : song.artist,
                        title: song.title,
                        album: song.albumName,
                        durationSeconds: durationSeconds,
                        timestamp: timestamp
                    ),
                    generation: state.listenBrainzGeneration
                )
            }
        }
    }
}

/// The scrobbling switches, read on the main actor from the submitters' background closures.
@MainActor
private final class ScrobbleGate {
    struct State: Sendable {
        var lastFMNowPlaying: Bool
        var lastFMScrobble: Bool
        var lastFMConfiguration: LastFMConfiguration
        var listenBrainzScrobble: Bool
        var listenBrainzToken: String
        var lastFMGeneration: Int
        var listenBrainzGeneration: Int
    }

    private let settings: AppSettings
    private let queue: ScrobbleQueue
    private var lastFMAccount: String
    private var listenBrainzAccount: String
    private var lastFMGeneration = 0
    private var listenBrainzGeneration = 0

    init(settings: AppSettings, queue: ScrobbleQueue) {
        self.settings = settings
        self.queue = queue
        lastFMAccount = settings.lastfmSessionKey
        listenBrainzAccount = settings.listenBrainzToken
    }

    func snapshot() async -> State {
        if lastFMAccount != settings.lastfmSessionKey {
            lastFMAccount = settings.lastfmSessionKey
            lastFMGeneration += 1
        }
        if listenBrainzAccount != settings.listenBrainzToken {
            listenBrainzAccount = settings.listenBrainzToken
            listenBrainzGeneration += 1
        }
        let signedIn = settings.lastfmEnabled && !settings.lastfmSessionKey.isEmpty
        let state = State(
            lastFMNowPlaying: signedIn && settings.lastfmNowPlaying,
            lastFMScrobble: signedIn && settings.lastfmScrobbleEnabled,
            lastFMConfiguration: LastFMConfiguration.resolved(settings: settings),
            listenBrainzScrobble: settings.listenBrainzEnabled && !settings.listenBrainzToken.isEmpty,
            listenBrainzToken: settings.listenBrainzToken,
            lastFMGeneration: lastFMGeneration,
            listenBrainzGeneration: listenBrainzGeneration
        )
        await queue.synchronizeAccount(.lastFM, generation: state.lastFMGeneration)
        await queue.synchronizeAccount(.listenBrainz, generation: state.listenBrainzGeneration)
        return state
    }
}

/// Discord Rich Presence while playing (only while audio keeps the app alive: iOS suspends the
/// gateway socket otherwise, PORTING.md §4).
@MainActor
final class DiscordPresenceObserver: PlaybackEventObserver {
    private let settings: AppSettings
    private var client: DiscordPresenceClient?
    private var clientToken: String?
    private let speed: () -> Float
    /// What the decoder measured for a track, once it has; nil while the figures on hand would be
    /// another track's (Android's `NerdStats.current`).
    private let stats: (Song) -> PlaybackStats?
    /// Builds the client a token publishes through; a test stands one in that it can read.
    var makeClient: (_ token: String) -> DiscordPresenceClient = { DiscordPresenceClient(token: $0) }

    init(settings: AppSettings, speed: @escaping () -> Float, stats: @escaping (Song) -> PlaybackStats?) {
        self.settings = settings
        self.speed = speed
        self.stats = stats
    }

    private func activeClient() -> DiscordPresenceClient? {
        guard settings.discordRpcEnabled, !settings.discordToken.isEmpty else {
            if let client {
                Task { await client.clear(); await client.close() }
                self.client = nil
                clientToken = nil
            }
            return nil
        }
        if client == nil || clientToken != settings.discordToken {
            client = makeClient(settings.discordToken)
            clientToken = settings.discordToken
        }
        return client
    }

    /// The sleeve's hover line: a premium format, when "Show audio quality" is on (Android
    /// `discordAudioQualityLine(NerdStats.current.value)` behind the same switch).
    private func qualityLine(for song: Song) -> String? {
        DiscordCard.audioQualityLine(stats(song), enabled: settings.discordShowAudioQuality)
    }

    private func options(for song: Song) -> DiscordPresenceOptions {
        DiscordPresenceOptions(
            useDetails: settings.discordUseDetails,
            status: settings.discordStatus,
            button1Text: settings.discordButton1Text,
            button1Visible: settings.discordButton1Visible,
            button2Text: settings.discordButton2Text,
            button2Visible: settings.discordButton2Visible,
            activityType: settings.discordActivityType,
            activityName: settings.discordActivityName,
            audioQuality: qualityLine(for: song)
        )
    }

    /// The track (under which token) the card was last set for, so a progress tick can tell that
    /// Discord was switched on, or signed into, mid-song and publish then rather than at the next
    /// track change.
    private var publishedKey: String?
    /// The quality line that card carried, so a stats sample arriving after the track started (or
    /// the switch being flipped) can send it again — but only when the line actually differs, since
    /// Discord rate-limits presence updates (Android re-pushes on a changed line alone).
    private var publishedLine: String?
    /// Where the card that went out put the playhead, when, and at what rate. Discord counts the
    /// bar down on its own clock from two absolute instants, so a seek or a speed change — the two
    /// changes to a playing track no other callback reports — leaves it describing a playhead the
    /// listener is no longer at (Android re-pushes on `DISCONTINUITY_REASON_SEEK` and on a rate
    /// change).
    private var publishedPositionMs: Int64 = 0
    private var publishedAt: Date?
    private var publishedSpeed: Double = 1

    private func publish(_ song: Song, positionMs: Int64, durationMs: Int64, isPlaying: Bool) {
        guard let client = activeClient() else {
            publishedKey = nil
            publishedLine = nil
            return
        }
        let options = self.options(for: song)
        publishedKey = isPlaying ? "\(clientToken ?? "")\u{1F}\(song.videoId)" : nil
        publishedLine = isPlaying ? options.audioQuality : nil
        publishedPositionMs = positionMs
        publishedAt = isPlaying ? Date() : nil
        let rate = Double(speed())
        publishedSpeed = rate
        Task {
            if isPlaying {
                await client.updateSong(song, currentPositionMs: positionMs, durationMs: durationMs, playbackSpeed: rate, options: options)
            } else {
                await client.clear()
            }
        }
    }

    func playback(didStart song: Song, durationMs: Int64, isPlaying: Bool, previous: Song?, previousListened: Bool, previousPositionMs: Int64) {
        publish(song, positionMs: 0, durationMs: durationMs, isPlaying: isPlaying)
    }

    func playback(didChangePlaying isPlaying: Bool, song: Song, positionMs: Int64, durationMs: Int64) {
        publish(song, positionMs: positionMs, durationMs: durationMs, isPlaying: isPlaying)
    }

    func playback(progress song: Song, positionMs: Int64, durationMs: Int64, isPlaying: Bool) {
        // Cheap on every tick: only a card that isn't up for this track under this token, whose
        // quality line has changed since it went out, or whose playhead has moved somewhere the
        // card doesn't put it, is sent.
        guard isPlaying, settings.discordRpcEnabled, !settings.discordToken.isEmpty,
              publishedKey != "\(settings.discordToken)\u{1F}\(song.videoId)"
                || publishedLine != qualityLine(for: song)
                || playheadLeftTheCard(positionMs: positionMs) else { return }
        publish(song, positionMs: positionMs, durationMs: durationMs, isPlaying: true)
    }

    /// Whether the playhead is somewhere the card out doesn't put it by now: a seek, a swap that
    /// reloaded elsewhere, or a speed change (the timestamps divide the rate out).
    private func playheadLeftTheCard(positionMs: Int64) -> Bool {
        let rate = Double(speed())
        if rate != publishedSpeed { return true }
        guard let publishedAt else { return false }
        let expectedMs = publishedPositionMs + Int64(Date().timeIntervalSince(publishedAt) * 1_000 * publishedSpeed)
        return abs(expectedMs - positionMs) > 2_000
    }

    func playbackDidStop() {
        publishedKey = nil
        publishedLine = nil
        guard let client else { return }
        Task { await client.clear() }
    }
}

/// The device's own listening record behind Replay.
@MainActor
final class ReplayObserver: PlaybackEventObserver {
    private let recorder: ReplayListeningRecorder
    private let enrichment: ReplayEnrichment

    init(recorder: ReplayListeningRecorder, enrichment: ReplayEnrichment) {
        self.recorder = recorder
        self.enrichment = enrichment
    }

    /// One tick, with whatever the lookups have found about the track, and the artists it
    /// queued looked up in the background.
    private func sample(_ song: Song, durationMs: Int64) {
        guard !PrivateListeningSession.shared.isCurrentlyActive else {
            recorder.onStopped()
            return
        }
        recorder.onSample(enrichment.enriched(song), durationMs: durationMs)
        enrichment.drainArtistsIfNeeded()
    }

    func playback(didStart song: Song, durationMs: Int64, isPlaying: Bool, previous: Song?, previousListened: Bool, previousPositionMs: Int64) {
        // Anchors the new track; the next sample starts counting it.
        if isPlaying { sample(song, durationMs: durationMs) } else { recorder.onStopped() }
    }

    func playback(progress song: Song, positionMs: Int64, durationMs: Int64, isPlaying: Bool) {
        if isPlaying { sample(song, durationMs: durationMs) }
    }

    func playback(didChangePlaying isPlaying: Bool, song: Song, positionMs: Int64, durationMs: Int64) {
        if isPlaying { sample(song, durationMs: durationMs) } else { recorder.onStopped() }
    }

    func playbackDidStop() { recorder.onStopped() }
}

/// Registers plays with YouTube Music so they show up in the account's history (Android's
/// PlaybackTracker). The tracker does nothing while signed out.
@MainActor
final class YouTubeHistoryObserver: PlaybackEventObserver {
    private let tracker: PlaybackHistoryTracker
    private var current: String?
    /// The cut a version swap put on the row whose play is open: the row carries on at that cut's
    /// position and closes where the listening ends, rather than where the swap happened.
    private var swappedVideoId: String?
    private var lastPositionSeconds = 0

    init(tracker: PlaybackHistoryTracker) {
        self.tracker = tracker
    }

    private static func isCatalogue(_ song: Song) -> Bool {
        YouTubeVideoIdShape.isValid(song.videoId) && song.localUri == nil
    }

    func playback(didStart song: Song, durationMs: Int64, isPlaying: Bool, previous: Song?, previousListened: Bool, previousPositionMs: Int64) {
        let tracker = self.tracker
        let seconds = Int(previousPositionMs / 1_000)
        let hadPrevious = current != nil
        current = Self.isCatalogue(song) ? song.videoId : nil
        swappedVideoId = nil
        lastPositionSeconds = 0
        let videoId = current
        Task {
            if hadPrevious {
                if previousListened {
                    await tracker.onPlaybackFinished(positionSeconds: seconds)
                } else {
                    await tracker.onTrackChanged(positionSeconds: seconds)
                }
            }
            if isPlaying, let videoId { await tracker.onPlaying(videoId) }
        }
    }

    func playback(didChangePlaying isPlaying: Bool, song: Song, positionMs: Int64, durationMs: Int64) {
        guard isPlaying, let videoId = current, videoId == song.videoId else { return }
        let tracker = self.tracker
        Task { await tracker.onPlaying(videoId) }
    }

    func playback(didSwapTo song: Song) {
        swappedVideoId = Self.isCatalogue(song) ? song.videoId : nil
    }

    func playback(progress song: Song, positionMs: Int64, durationMs: Int64, isPlaying: Bool) {
        guard let videoId = current, videoId == song.videoId || song.videoId == swappedVideoId else { return }
        lastPositionSeconds = Int(positionMs / 1_000)
        guard isPlaying else { return }
        let tracker = self.tracker
        let seconds = lastPositionSeconds
        Task { await tracker.onProgress(videoId: videoId, positionSeconds: seconds) }
    }

    /// The queue was cleared: no transition will close the last play out (Android's `onDestroy`).
    func playbackDidStop() {
        guard current != nil else { return }
        current = nil
        swappedVideoId = nil
        let tracker = self.tracker
        let seconds = lastPositionSeconds
        Task { await tracker.onPlaybackFinished(positionSeconds: seconds) }
    }
}

/// YouTube's 11-character video id shape, so device files and source tracks are never pinged.
enum YouTubeVideoIdShape {
    static func isValid(_ id: String) -> Bool {
        id.count == 11 && id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }
}

/// Writes ``NowPlayingSnapshot`` for the widget and asks WidgetKit to redraw.
@MainActor
final class WidgetSnapshotObserver: PlaybackEventObserver {
    private weak var player: PlayerController?
    private let defaults: UserDefaults?
    private let reloadsWidgets: Bool
    private var lastArtworkURL: String?
    private var lastColors: WidgetPaletteColors?
    private var recentItems: [WidgetRecentItem] = []
    private(set) var lastWritten: NowPlayingSnapshot?
    private var queueShapeTracker: ChangeTracker?
    private var backgroundObserver: NSObjectProtocol?
    private var terminationObserver: NSObjectProtocol?
    nonisolated(unsafe) private var reloadTask: Task<Void, Never>?
    private let playbackOwner: WidgetPlaybackOwner?

    init(player: PlayerController, defaults: UserDefaults? = NowPlayingSnapshot.sharedDefaults, reloadsWidgets: Bool = true) {
        self.player = player
        self.defaults = defaults
        self.reloadsWidgets = reloadsWidgets
        playbackOwner = reloadsWidgets ? WidgetPlaybackOwner(container: NowPlayingSnapshot.containerURL) : nil
        if var existing = NowPlayingSnapshot.load(from: defaults) {
            if defaults === NowPlayingSnapshot.sharedDefaults,
               let fileURL = existing.artworkFileURL,
               let data = try? Data(contentsOf: fileURL),
               let image = UIImage(data: data) {
                let refreshed = Self.extractColors(from: image)
                if existing.backgroundColors != refreshed {
                    existing.backgroundColors = refreshed
                    existing.save(to: defaults)
                }
            }
            lastWritten = existing
            lastArtworkURL = existing.artworkURL
            lastColors = existing.backgroundColors
            recentItems = existing.recentItems ?? []
        }
        if reloadsWidgets {
            // Silent otherwise: an install whose group the widget can't reach shows "Nothing played yet".
            let reachable = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedConstants.appGroup) != nil
            DebugLog.i("Widget", "app group \(SharedConstants.appGroup) \(reachable ? "reachable" : "NOT reachable: the widget gets no data")")
        }
        // Shuffle, repeat and the ends of the queue change the widget's face (the 4x1's Shuffle,
        // which buttons are dimmed) but aren't playback events, so they are watched here.
        queueShapeTracker = ChangeTracker.track({ [weak player] in QueueShape(player) }, initial: false) { [weak self] _ in
            guard let self, self.player?.currentSong != nil else { return }
            self.write()
        }
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.write()
                // A widget already drawn on the Home Screen should request a fresh entry.
                self?.reload(immediate: true)
            }
        }
        terminationObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.write(playing: false) }
        }
        if player.currentSong != nil {
            write()
        } else if var existing = lastWritten, existing.isPlaying {
            existing.isPlaying = false
            existing.updatedAt = Date()
            existing.save(to: defaults)
            lastWritten = existing
            reload()
        }
    }

    deinit {
        if let backgroundObserver {
            NotificationCenter.default.removeObserver(backgroundObserver)
        }
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
    }

    /// The parts of the queue the widget draws besides the song.
    private struct QueueShape: Equatable {
        var videoId: String?
        var shuffle = false
        var repeatMode = ""
        var hasNext = false
        var hasPrevious = false

        @MainActor
        init(_ player: PlayerController?) {
            guard let player else { return }
            videoId = player.currentSong?.videoId
            shuffle = player.shuffleEnabled
            repeatMode = "\(player.repeatMode)"
            hasNext = player.hasNext
            hasPrevious = player.hasPrevious
        }
    }

    /// The snapshot for what `player` is doing now; nil with nothing current.
    static func snapshot(of player: PlayerController, playing: Bool? = nil, now: Date = Date()) -> NowPlayingSnapshot? {
        guard let song = player.currentSong else { return nil }
        let repeatMode: String = switch player.repeatMode {
        case .off: "OFF"
        case .all: "ALL"
        case .one: "ONE"
        }
        return NowPlayingSnapshot(
            videoId: song.videoId,
            title: song.title,
            artist: song.artist,
            albumName: song.albumName,
            artworkURL: song.artworkAt(ArtworkSize.card),
            artworkFileName: nil,
            isPlaying: playing ?? player.isPlaying,
            isLiked: player.likeStatus(of: song) == .like,
            shuffleEnabled: player.shuffleEnabled,
            repeatMode: repeatMode,
            hasNext: player.hasNext,
            hasPrevious: player.hasPrevious,
            positionMs: Int64(player.position * 1_000),
            durationMs: Int64(player.duration * 1_000),
            updatedAt: now
        )
    }

    func write(playing: Bool? = nil) {
        guard let player else { return }
        guard var snapshot = Self.snapshot(of: player, playing: playing) else {
            // Preserve the last played track as paused rather than reverting to "Nothing played yet".
            if var preserved = lastWritten ?? NowPlayingSnapshot.load(from: defaults) {
                preserved.isPlaying = false
                preserved.updatedAt = Date()
                preserved.save(to: defaults)
                lastWritten = preserved
                reload()
            }
            return
        }
        updateRecentItems(with: snapshot)
        snapshot.recentItems = recentItems
        if snapshot.artworkURL == lastArtworkURL {
            snapshot.artworkFileName = lastWritten?.artworkFileName
            snapshot.backgroundColors = lastColors
        } else {
            saveArtwork(snapshot.artworkURL, videoId: snapshot.videoId)
        }
        snapshot.save(to: defaults)
        let changedVisibly = lastWritten.map { !$0.sameFace(as: snapshot) } ?? true
        lastWritten = snapshot
        if changedVisibly { reload(immediate: true) }
    }

    /// Seeds the widget from genuine `ReplayListeningStats` track history when the shared widget
    /// snapshot is still empty (e.g. upgrading from an earlier build) or when filling recent tiles.
    func seedFromHistory(_ entries: [ReplayTrackEntry]) {
        var latestById: [String: ReplayTrackEntry] = [:]
        for entry in entries where !entry.id.isEmpty && !entry.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let existing = latestById[entry.id] {
                if entry.last > existing.last { latestById[entry.id] = entry }
            } else {
                latestById[entry.id] = entry
            }
        }
        let sorted = latestById.values.sorted { $0.last > $1.last }
        guard !sorted.isEmpty else { return }

        var merged = recentItems
        var seenIds = Set(merged.map(\.id))
        for entry in sorted {
            if merged.count >= 4 { break }
            guard seenIds.insert(entry.id).inserted else { continue }
            merged.append(WidgetRecentItem(
                id: entry.id,
                title: entry.title,
                subtitle: entry.artist.isEmpty ? nil : entry.artist,
                artworkURL: entry.art,
                artworkFileName: nil,
                deepLinkURL: "bitchord://play?v=\(entry.id)"
            ))
        }
        recentItems = Array(merged.prefix(4))

        if player?.currentSong == nil, (lastWritten ?? NowPlayingSnapshot.load(from: defaults)) == nil, let top = sorted.first {
            let timestamp = top.last > 0 ? Date(timeIntervalSince1970: Double(top.last) / 1_000.0) : Date()
            var seeded = NowPlayingSnapshot(
                videoId: top.id,
                title: top.title,
                artist: top.artist,
                albumName: top.album,
                artworkURL: top.art,
                artworkFileName: nil,
                isPlaying: false,
                isLiked: false,
                shuffleEnabled: player?.shuffleEnabled ?? false,
                repeatMode: "OFF",
                hasNext: false,
                hasPrevious: false,
                positionMs: 0,
                durationMs: 0,
                updatedAt: timestamp,
                backgroundColors: nil,
                recentItems: recentItems
            )
            seeded.save(to: defaults)
            lastWritten = seeded
            saveArtwork(top.art, videoId: top.id)
            prefetchRecentArtwork()
            reload()
        } else if var current = lastWritten, current.recentItems != recentItems {
            current.recentItems = recentItems
            current.save(to: defaults)
            lastWritten = current
            prefetchRecentArtwork()
            reload()
        } else {
            prefetchRecentArtwork()
        }
    }

    private func prefetchRecentArtwork() {
        guard let container = NowPlayingSnapshot.containerURL else { return }
        let itemsToFetch = recentItems.prefix(4).filter { item in
            guard item.artworkURL != nil else { return false }
            if let existing = item.artworkFileName,
               FileManager.default.fileExists(atPath: container.appending(path: existing).path) {
                return false
            }
            return true
        }
        guard !itemsToFetch.isEmpty else { return }
        Task { [weak self] in
            var anyUpdated = false
            for item in itemsToFetch {
                guard let raw = item.artworkURL, let url = URL(string: raw),
                      let image = await ArtworkImageCache.shared.image(for: url),
                      let data = image.jpegData(compressionQuality: 0.85) else { continue }
                let fileName = "recent_art_\(item.id).jpg"
                let dest = container.appending(path: fileName)
                guard (try? data.write(to: dest, options: .atomic)) != nil else { continue }
                await MainActor.run {
                    guard let self,
                          let idx = self.recentItems.firstIndex(where: { $0.id == item.id }) else { return }
                    self.recentItems[idx].artworkFileName = fileName
                    anyUpdated = true
                }
            }
            await MainActor.run {
                guard let self, anyUpdated, var snapshot = self.lastWritten else { return }
                snapshot.recentItems = self.recentItems
                snapshot.save(to: self.defaults)
                self.lastWritten = snapshot
                self.reload()
            }
        }
    }

    private func reload(immediate: Bool = false) {
        guard reloadsWidgets else { return }
        reloadTask?.cancel()
        reloadTask = nil
        if immediate {
            WidgetCenter.shared.reloadAllTimelines()
            return
        }
        let delay = PowerProfile.shared.widgetReloadDebounce
        reloadTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard let self, self.reloadsWidgets else { return }
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func updateRecentItems(with snapshot: NowPlayingSnapshot) {
        let existingFile = recentItems.first(where: { $0.id == snapshot.videoId })?.artworkFileName
        let item = WidgetRecentItem(
            id: snapshot.videoId,
            title: snapshot.title,
            subtitle: snapshot.artist.isEmpty ? nil : snapshot.artist,
            artworkURL: snapshot.artworkURL,
            artworkFileName: existingFile,
            deepLinkURL: "bitchord://play?v=\(snapshot.videoId)"
        )
        recentItems.removeAll { $0.id == snapshot.videoId }
        recentItems.insert(item, at: 0)
        if recentItems.count > 4 {
            recentItems = Array(recentItems.prefix(4))
        }
    }

    /// Copies the cover and extracted dominant colors into the App Group, then updates the snapshot.
    private func saveArtwork(_ raw: String?, videoId: String) {
        lastArtworkURL = raw
        lastColors = nil
        guard let raw, let url = URL(string: raw), let container = NowPlayingSnapshot.containerURL else { return }
        Task { [weak self] in
            guard let image = await ArtworkImageCache.shared.image(for: url),
                  let data = image.jpegData(compressionQuality: 0.85) else { return }
            let colors = Self.extractColors(from: image)
            let recentName = "recent_art_\(videoId).jpg"
            let recentFile = container.appending(path: recentName)
            _ = try? data.write(to: recentFile, options: .atomic)
            // Checked before the primary file is touched: after a quick skip an older cover can arrive
            // after the newer one, and must not overwrite the single shared file under it.
            guard let self, self.lastArtworkURL == raw, var snapshot = self.lastWritten else { return }
            if let idx = self.recentItems.firstIndex(where: { $0.id == videoId }) {
                self.recentItems[idx].artworkFileName = recentName
            }
            let file = container.appending(path: NowPlayingSnapshot.artworkFileName)
            guard (try? data.write(to: file, options: .atomic)) != nil else { return }
            snapshot.artworkFileName = NowPlayingSnapshot.artworkFileName
            snapshot.backgroundColors = colors
            snapshot.recentItems = self.recentItems
            snapshot.save(to: self.defaults)
            self.lastColors = colors
            self.lastWritten = snapshot
            self.reload()
        }
    }

    /// Extracts rich, vibrant, contrast-safe dominant colors from `image` (matching Spotify's
    /// adaptive widget cards) by isolating chromatic hue clusters and clamping luminance for
    /// white-text legibility while keeping truly grayscale covers neutral.
    nonisolated static func extractColors(from image: UIImage) -> WidgetPaletteColors {
        let side = 32
        let cgSource: CGImage
        if let direct = image.cgImage {
            cgSource = direct
        } else {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            let rendered = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
                image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
            }
            guard let fallbackCG = rendered.cgImage else { return .fallback }
            cgSource = fallbackCG
        }
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: side,
                  height: side,
                  bitsPerComponent: 8,
                  bytesPerRow: side * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
              )
        else { return .fallback }

        ctx.interpolationQuality = .medium
        ctx.draw(cgSource, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let rawBytes = ctx.data else { return .fallback }
        let pixels = rawBytes.bindMemory(to: UInt8.self, capacity: side * side * 4)

        struct Bucket {
            var weight = 0.0
            var r = 0.0
            var g = 0.0
            var b = 0.0
        }
        let bucketCount = 36
        var buckets = Array(repeating: Bucket(), count: bucketCount)
        var allR = 0.0, allG = 0.0, allB = 0.0, allCount = 0.0
        var chromaticCount = 0

        for i in 0..<(side * side) {
            let off = i * 4
            let a = Double(pixels[off + 3]) / 255.0
            guard a > 0.2 else { continue }
            let r = min(1.0, Double(pixels[off]) / 255.0 / a)
            let g = min(1.0, Double(pixels[off + 1]) / 255.0 / a)
            let b = min(1.0, Double(pixels[off + 2]) / 255.0 / a)

            allR += r; allG += g; allB += b; allCount += 1

            let maxC = max(r, g, b)
            let minC = min(r, g, b)
            let delta = maxC - minC
            let v = maxC
            let s = maxC > 0 ? (delta / maxC) : 0
            // Ignore crushed blacks, washed-out white highlights, and near-grey pixels while preserving
            // full-brightness saturated colors (bright reds, yellows, cyans) before luminance clamping.
            guard v >= 0.14, minC <= 0.88, s >= 0.18, delta >= 0.05 else { continue }

            var hue = 0.0
            if delta > 0.0001 {
                if maxC == r { hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6.0) }
                else if maxC == g { hue = (b - r) / delta + 2.0 }
                else { hue = (r - g) / delta + 4.0 }
                hue /= 6.0
                if hue < 0 { hue += 1.0 }
            }
            let idx = min(bucketCount - 1, max(0, Int(hue * Double(bucketCount))))
            let weight = pow(s, 1.5) * (0.40 + 0.60 * delta) * (1.0 - abs(v - 0.56) * 0.35)
            buckets[idx].weight += weight
            buckets[idx].r += r * weight
            buckets[idx].g += g * weight
            buckets[idx].b += b * weight
            chromaticCount += 1
        }

        let minimumChromaticPixels = max(6, Int(allCount * 0.02))
        var bestBucketIndex: Int?
        if chromaticCount >= minimumChromaticPixels {
            var bestNeighborhoodScore = 0.0
            for idx in 0..<bucketCount where buckets[idx].weight > 0 {
                let prev = (idx - 1 + bucketCount) % bucketCount
                let next = (idx + 1) % bucketCount
                let score = buckets[idx].weight + 0.5 * (buckets[prev].weight + buckets[next].weight)
                if score > bestNeighborhoodScore {
                    bestNeighborhoodScore = score
                    bestBucketIndex = idx
                }
            }
        }

        if let winnerIdx = bestBucketIndex, buckets[winnerIdx].weight > 0 {
            let best = buckets[winnerIdx]
            let baseR = best.r / best.weight
            let baseG = best.g / best.weight
            let baseB = best.b / best.weight

            var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, alpha: CGFloat = 0
            UIColor(red: baseR, green: baseG, blue: baseB, alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: &alpha)
            let richSat = min(0.94, max(Double(s) * 1.15, 0.64))
            let primaryBright = min(0.64, max(Double(v) * 0.92, 0.42))
            var pr: CGFloat = 0, pg: CGFloat = 0, pb: CGFloat = 0
            UIColor(hue: h, saturation: richSat, brightness: primaryBright, alpha: 1).getRed(&pr, green: &pg, blue: &pb, alpha: &alpha)

            let lum = 0.2126 * Double(pr) + 0.7152 * Double(pg) + 0.0722 * Double(pb)
            let maxLum = 0.35
            let clampScale = lum > maxLum ? (maxLum / lum) : 1.0
            let finalPR = Double(pr) * clampScale
            let finalPG = Double(pg) * clampScale
            let finalPB = Double(pb) * clampScale

            return WidgetPaletteColors(
                primaryRed: finalPR,
                primaryGreen: finalPG,
                primaryBlue: finalPB,
                secondaryRed: max(0.03, finalPR * 0.80),
                secondaryGreen: max(0.03, finalPG * 0.80),
                secondaryBlue: max(0.04, finalPB * 0.80)
            )
        }

        guard allCount > 0 else { return .fallback }
        let avgLum = (0.2126 * allR + 0.7152 * allG + 0.0722 * allB) / allCount
        let neutral = min(0.28, max(0.16, avgLum * 0.65))
        let secondaryNeutral = max(0.08, neutral * 0.78)
        return WidgetPaletteColors(
            primaryRed: neutral,
            primaryGreen: neutral,
            primaryBlue: neutral,
            secondaryRed: secondaryNeutral,
            secondaryGreen: secondaryNeutral,
            secondaryBlue: secondaryNeutral
        )
    }

    func playback(didStart song: Song, durationMs: Int64, isPlaying: Bool, previous: Song?, previousListened: Bool, previousPositionMs: Int64) {
        write(playing: isPlaying)
    }

    func playback(didSwapTo song: Song) {
        write()
    }

    func playback(didChangePlaying isPlaying: Bool, song: Song, positionMs: Int64, durationMs: Int64) {
        write(playing: isPlaying)
    }

    func playback(progress song: Song, positionMs: Int64, durationMs: Int64, isPlaying: Bool) {
        guard let player, var snapshot = Self.snapshot(of: player, playing: isPlaying) else { return }
        // A progress checkpoint can be the first actual playing/paused state after buffering.
        // Do not silently update lastWritten without invalidating the widget in that case.
        guard let previous = lastWritten, previous.videoId == snapshot.videoId,
              previous.isPlaying == snapshot.isPlaying else {
            write(playing: isPlaying)
            return
        }
        // The widget extrapolates between checkpoints. Avoid repeated synchronous file writes
        // on the UI thread, but never throttle a seek or a playback-state transition.
        let elapsed = snapshot.updatedAt.timeIntervalSince(previous.updatedAt)
        let expected = Double(previous.positionMs) + (previous.isPlaying ? elapsed * 1_000 : 0)
        if elapsed < 2, abs(Double(snapshot.positionMs) - expected) < 1_500 { return }
        snapshot.artworkFileName = lastWritten?.artworkFileName
        snapshot.backgroundColors = lastColors
        snapshot.recentItems = recentItems
        snapshot.save(to: defaults)
        lastWritten = snapshot
    }

    func playback(didChangeLike status: LikeStatus, song: Song) {
        write()
    }

    func playbackDidStop() {
        write()
    }
}

private extension NowPlayingSnapshot {
    /// Whether two snapshots draw the same widget (position aside).
    func sameFace(as other: NowPlayingSnapshot) -> Bool {
        videoId == other.videoId && isPlaying == other.isPlaying && isLiked == other.isLiked
            && artworkFileName == other.artworkFileName && shuffleEnabled == other.shuffleEnabled
            && repeatMode == other.repeatMode && hasNext == other.hasNext && hasPrevious == other.hasPrevious
    }
}
