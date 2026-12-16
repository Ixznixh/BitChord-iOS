import BitChordCore
import Foundation

/// Keep Spotify import writes bounded. Do not retry a write automatically: a network failure
/// can arrive after the server committed it. Report a partially created playlist instead.
@MainActor
enum SpotifyImportWriter {
    static let batchSize = 50

    struct Outcome {
        let playlistID: String
        let confirmedCount: Int
        let requestedCount: Int
        let interruption: String?
        var complete: Bool { interruption == nil && confirmedCount == requestedCount }
    }

    static func batches(_ ids: [String]) -> [[String]] {
        stride(from: 0, to: ids.count, by: batchSize).map {
            Array(ids[$0..<min($0 + batchSize, ids.count)])
        }
    }

    static func write(title: String, ids: [String], service: CollectionsService,
                      listener: String?) async throws -> Outcome {
        let chunks = batches(ids)
        guard let first = chunks.first else { throw ImportWriteError.empty }
        guard listener != nil, service.listenerKey == listener else { throw ImportWriteError.accountChanged }
        try Task.checkCancellation()
        let playlistID = try await service.createPlaylist(title: title, privacy: .private, videoIds: first)
        var confirmed = first.count
        do {
            for chunk in chunks.dropFirst() {
                try Task.checkCancellation()
                guard service.listenerKey == listener else { throw ImportWriteError.accountChanged }
                _ = try await service.addToPlaylist(playlistId: playlistID, videoIds: chunk)
                confirmed += chunk.count
            }
            return Outcome(playlistID: playlistID, confirmedCount: confirmed,
                           requestedCount: ids.count, interruption: nil)
        } catch {
            return Outcome(playlistID: playlistID, confirmedCount: confirmed,
                           requestedCount: ids.count, interruption: error.localizedDescription)
        }
    }

    private enum ImportWriteError: LocalizedError {
        case empty, accountChanged
        var errorDescription: String? {
            switch self {
            case .empty: return L10n.spotifyImportNone
            case .accountChanged: return L10n.spotifyImportAccountChanged
            }
        }
    }
}
