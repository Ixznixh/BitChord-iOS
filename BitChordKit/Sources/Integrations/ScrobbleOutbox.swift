import Foundation

/// Persistent offline retry queue for failed Last.fm and ListenBrainz scrobbles (ports `ScrobbleOutbox.kt`).
public actor ScrobbleOutbox {
    public enum Service: String, Codable, Sendable {
        case lastfm
        case listenBrainz
    }

    public struct Entry: Codable, Equatable, Sendable, Identifiable {
        public let id: UUID
        public let service: Service
        public let artist: String
        public let track: String
        public let album: String?
        public let timestampSeconds: Int64
        public let durationSeconds: Int?
        public var attempts: Int

        public init(
            id: UUID = UUID(),
            service: Service,
            artist: String,
            track: String,
            album: String? = nil,
            timestampSeconds: Int64,
            durationSeconds: Int? = nil,
            attempts: Int = 0
        ) {
            self.id = id
            self.service = service
            self.artist = artist
            self.track = track
            self.album = album
            self.timestampSeconds = timestampSeconds
            self.durationSeconds = durationSeconds
            self.attempts = attempts
        }
    }

    public static let maxEntries = 200
    public static let maxAttempts = 8

    private let fileURL: URL
    private var entries: [Entry]

    public init(fileURL: URL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = decoded
        } else {
            entries = []
        }
    }

    public var pendingCount: Int { entries.count }

    public func allEntries() -> [Entry] { entries }

    public func enqueue(_ entry: Entry) {
        entries.append(entry)
        if entries.count > Self.maxEntries {
            entries.removeFirst(entries.count - Self.maxEntries)
        }
        persist()
    }

    /// Attempts to deliver queued scrobbles in order, retaining only retryable failures under `maxAttempts`.
    @discardableResult
    public func flush(deliver: @Sendable (Entry) async -> Bool) async -> Int {
        guard !entries.isEmpty else { return 0 }
        var remaining: [Entry] = []
        var delivered = 0
        for var entry in entries {
            if await deliver(entry) {
                delivered += 1
            } else {
                entry.attempts += 1
                if entry.attempts < Self.maxAttempts {
                    remaining.append(entry)
                }
            }
        }
        entries = remaining
        persist()
        return delivered
    }

    private func persist() {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
