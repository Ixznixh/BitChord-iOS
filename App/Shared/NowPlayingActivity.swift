import Foundation

#if canImport(ActivityKit) && os(iOS)
import ActivityKit

/// Shared Live Activity / Dynamic Island attributes for Now Playing.
/// Kept as a clean data contract with zero polling timers or paid entitlements required.
@available(iOS 16.2, *)
public struct NowPlayingActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var videoId: String
        public var title: String
        public var artist: String
        public var isPlaying: Bool
        public var positionSeconds: Double
        public var durationSeconds: Double
        public var smartDJActive: Bool

        public init(
            videoId: String,
            title: String,
            artist: String,
            isPlaying: Bool,
            positionSeconds: Double,
            durationSeconds: Double,
            smartDJActive: Bool = false
        ) {
            self.videoId = videoId
            self.title = title
            self.artist = artist
            self.isPlaying = isPlaying
            self.positionSeconds = max(0, positionSeconds)
            self.durationSeconds = max(0, durationSeconds)
            self.smartDJActive = smartDJActive
        }

        public var progress: Double {
            guard durationSeconds > 0 else { return 0 }
            return min(max(positionSeconds / durationSeconds, 0), 1)
        }
    }

    public var sessionId: String

    public init(sessionId: String = "bitchord.nowplaying") {
        self.sessionId = sessionId
    }
}
#endif
