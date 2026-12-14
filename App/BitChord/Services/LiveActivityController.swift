import BitChordCore
import Foundation
import UIKit

#if canImport(ActivityKit)
import ActivityKit
#endif

/// Synchronizes BitChord's Lock Screen & Dynamic Island Live Activity with active playback,
/// piggybacking on ``WidgetSnapshotObserver`` for cached artwork & adaptive accent colors and
/// throttling IPC updates so continuous progress relies on SpringBoard's native timer rather
/// than background wakeups.
@MainActor
final class LiveActivityController: PlaybackEventObserver {
    private weak var player: PlayerController?
    private var latestWidgetSnapshot: NowPlayingSnapshot?
    private(set) var lastPushed: NowPlayingActivityModel.ContentSnapshot?
    private var generation: UInt64 = 0

    /// Optional test hook receiving `(snapshot, isStarting)`. When `nil`, publishes via `ActivityKit`.
    var onPublishForTesting: ((NowPlayingActivityModel.ContentSnapshot, Bool) -> Void)?
    /// Optional test hook invoked when the Live Activity is dismissed.
    var onEndForTesting: (() -> Void)?

    #if canImport(ActivityKit)
    private var currentActivityID: String?
    #endif

    init(player: PlayerController, initialWidgetSnapshot: NowPlayingSnapshot? = nil) {
        self.player = player
        self.latestWidgetSnapshot = initialWidgetSnapshot
        if player.currentSong == nil {
            endAll(reconcileOnly: true)
        }
    }

    func applyWidgetSnapshot(_ snapshot: NowPlayingSnapshot) {
        latestWidgetSnapshot = snapshot
        guard let player, let song = player.currentSong, song.videoId == snapshot.videoId else { return }
        sync(
            song: song,
            isPlaying: player.playWhenReady,
            positionMs: Int64(max(0, player.position) * 1_000),
            durationMs: Int64(max(0, player.duration) * 1_000),
            force: false
        )
    }

    func playback(didStart song: Song, durationMs: Int64, isPlaying: Bool, previous: Song?, previousListened: Bool, previousPositionMs: Int64) {
        sync(
            song: song,
            isPlaying: isPlaying,
            positionMs: 0,
            durationMs: durationMs,
            force: true
        )
    }

    func playback(didChangePlaying isPlaying: Bool, song: Song, positionMs: Int64, durationMs: Int64) {
        sync(
            song: song,
            isPlaying: isPlaying,
            positionMs: positionMs,
            durationMs: durationMs,
            force: true
        )
    }

    func playback(progress song: Song, positionMs: Int64, durationMs: Int64, isPlaying: Bool) {
        sync(
            song: song,
            isPlaying: isPlaying,
            positionMs: positionMs,
            durationMs: durationMs,
            force: false
        )
    }

    func playback(didChangeLike status: LikeStatus, song: Song) {
        guard let player else { return }
        sync(
            song: song,
            isPlaying: player.playWhenReady,
            positionMs: Int64(max(0, player.position) * 1_000),
            durationMs: Int64(max(0, player.duration) * 1_000),
            force: true,
            likedOverride: status == .like
        )
    }

    func playbackDidStop() {
        lastPushed = nil
        endAll(reconcileOnly: false)
    }

    private func sync(
        song: Song,
        isPlaying: Bool,
        positionMs: Int64,
        durationMs: Int64,
        force: Bool,
        likedOverride: Bool? = nil,
        now: Date = Date()
    ) {
        guard let player else { return }
        let widget = latestWidgetSnapshot?.videoId == song.videoId ? latestWidgetSnapshot : nil
        let isAutomixing = player.settings.automixMode == .smart && (player.automixPair?.isRealMix == true)
        let candidate = NowPlayingActivityModel.ContentSnapshot(
            videoId: song.videoId,
            title: song.title,
            artist: song.artist,
            isPlaying: isPlaying,
            isLiked: likedOverride ?? (player.likeStatus(of: song) == .like),
            isAutomixing: isAutomixing,
            statusBadge: isAutomixing ? SharedStrings.liveActivityAutomix : nil,
            positionMs: max(0, positionMs),
            durationMs: max(0, durationMs),
            artworkFileName: widget?.artworkFileName,
            accent: NowPlayingActivityModel.accentRGB(from: widget?.backgroundColors),
            updatedAt: now
        )

        guard force || NowPlayingActivityModel.needsUpdate(previous: lastPushed, next: candidate) else {
            return
        }
        let isStarting = lastPushed == nil
        lastPushed = candidate

        if let onPublishForTesting {
            onPublishForTesting(candidate, isStarting)
            return
        }

        publishViaActivityKit(candidate)
    }

    private func publishViaActivityKit(_ snapshot: NowPlayingActivityModel.ContentSnapshot) {
        #if canImport(ActivityKit)
        if #available(iOS 16.2, *) {
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            let state = NowPlayingActivityAttributes.ContentState(from: snapshot)
            let content = ActivityContent(state: state, staleDate: nil)
            generation &+= 1
            let token = generation

            if let activeID = currentActivityID,
               let active = Activity<NowPlayingActivityAttributes>.activities.first(where: { $0.id == activeID }) {
                Task {
                    await active.update(content)
                }
                return
            }

            if let existing = Activity<NowPlayingActivityAttributes>.activities.first {
                currentActivityID = existing.id
                let extraIDs = Activity<NowPlayingActivityAttributes>.activities.dropFirst().map(\.id)
                Task {
                    await existing.update(content)
                    for duplicate in Activity<NowPlayingActivityAttributes>.activities where extraIDs.contains(duplicate.id) {
                        await duplicate.end(nil, dismissalPolicy: .immediate)
                    }
                }
                return
            }

            // Starting a brand-new Live Activity requires foreground execution on iOS; catch cleanly
            // if triggered from a background wake (CarPlay/widget) so audio is never affected.
            let attributes = NowPlayingActivityAttributes(sessionID: "bitchord-now-playing")
            if let requested = try? Activity<NowPlayingActivityAttributes>.request(
                attributes: attributes,
                content: content,
                pushType: nil
            ) {
                currentActivityID = requested.id
                _ = token
            }
        }
        #endif
    }

    private func endAll(reconcileOnly: Bool) {
        if !reconcileOnly, let onEndForTesting {
            onEndForTesting()
            return
        }
        #if canImport(ActivityKit)
        if #available(iOS 16.2, *) {
            currentActivityID = nil
            let activities = Activity<NowPlayingActivityAttributes>.activities
            guard !activities.isEmpty else { return }
            Task {
                for activity in activities {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
            }
        }
        #endif
    }
}
