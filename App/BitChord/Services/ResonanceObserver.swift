import BitChordCore
import Foundation
import Integrations

/// Optional side effect of real playback, with no calls into the player or audio engine.
@MainActor
final class ResonanceObserver: PlaybackEventObserver {
    private let settings: ResonanceSettings
    private let client: ResonanceClient
    private var active: ResonanceAccount?
    private var listen: ResonanceListen?
    private var videoID: String?
    private var elapsedMs: Double = 0
    private var lastSample: (time: TimeInterval, position: Int64)?
    private var submitted = false

    init(settings: ResonanceSettings, client: ResonanceClient = ResonanceClient()) {
        self.settings = settings
        self.client = client
    }

    func playback(didStart song: Song, durationMs: Int64, isPlaying: Bool, previous: Song?,
                  previousListened: Bool, previousPositionMs: Int64) {
        if previousListened, let previous, videoID == previous.videoId,
           let listen, listen.durationMs <= 0, elapsedMs >= 15_000 {
            submitOnce()
        }
        reset()
        if isPlaying { begin(song, durationMs: durationMs, positionMs: 0) }
    }

    func playback(didChangePlaying isPlaying: Bool, song: Song, positionMs: Int64, durationMs: Int64) {
        lastSample = nil
        if isPlaying, listen == nil || active?.id != settings.account?.id {
            begin(song, durationMs: durationMs, positionMs: positionMs)
        }
    }

    func playback(progress song: Song, positionMs: Int64, durationMs: Int64, isPlaying: Bool) {
        guard isPlaying, settings.enabled, let account = settings.account else {
            lastSample = nil
            if !settings.enabled { reset() }
            return
        }
        let time = ProcessInfo.processInfo.systemUptime
        if active?.id != account.id || videoID != song.videoId || listen == nil {
            begin(song, durationMs: durationMs, positionMs: positionMs)
        }
        if let previous = lastSample {
            let delta = (time - previous.time) * 1000
            let movement = Double(positionMs) - Double(previous.position)
            // Count actual playback samples, not seeks, stalled audio or elapsed suspension time.
            if delta > 0, delta <= 10_000, movement > 0, movement <= delta * 3 + 1_000 {
                elapsedMs += min(delta, movement)
            }
        }
        lastSample = (time, positionMs)
        let duration = durationMs > 0 ? durationMs : (listen?.durationMs ?? 0)
        if duration > 0, elapsedMs >= Double(duration) * Double(settings.threshold) / 100 {
            submitOnce(durationMs: duration)
        }
    }

    func playbackDidStop() { reset() }

    private func reset() {
        active = nil
        listen = nil
        videoID = nil
        elapsedMs = 0
        lastSample = nil
        submitted = false
    }

    private func begin(_ song: Song, durationMs: Int64, positionMs: Int64) {
        reset()
        guard settings.enabled, let account = settings.account else { return }
        let duration = durationMs > 0 ? durationMs : ScrobbleTiming.parseDurationMs(song.durationText)
        let event = ResonanceListen(song: song, durationMs: duration,
                                    timestampSeconds: Int64(Date().timeIntervalSince1970),
                                    primaryArtistOnly: settings.primaryArtistOnly)
        active = account
        listen = event
        videoID = song.videoId
        let client = self.client
        let settings = self.settings
        Task {
            guard settings.isCurrent(account) else { return }
            if settings.nowPlaying { await client.nowPlaying(event, positionMs: positionMs, to: account) }
            await flush(account)
        }
    }

    private func submitOnce(durationMs: Int64? = nil) {
        guard !submitted, let account = active, settings.isCurrent(account), var listen else { return }
        if let durationMs, durationMs > 0 { listen.durationMs = durationMs }
        submitted = true
        let event = listen
        // Preserve the original listen timestamp; duration is optional when not known at start.
        // Do not manufacture a new track or feed a seek into the scrobble counter.
        let settings = self.settings
        Task {
            guard settings.isCurrent(account) else { return }
            await settings.outbox.enqueue(event, owner: account.id)
            await flush(account)
        }
    }

    private func flush(_ account: ResonanceAccount) async {
        let settings = self.settings
        let client = self.client
        await settings.outbox.flush(owner: account.id) { listen in
            guard await settings.isCurrent(account) else { return 0 }
            return await client.submit(listen, to: account)
        }
    }
}
