import BitChordCore
import Foundation

/// Fetches public Spotify playlist metadata and track lists without requiring Spotify OAuth.
public enum SpotifyPlaylistImporter {
    public struct Track: Equatable, Sendable {
        public let title: String
        public let artist: String

        public init(title: String, artist: String) {
            self.title = title
            self.artist = artist
        }

        public var searchQuery: String {
            artist.isEmpty ? title : "\(title) \(artist)"
        }
    }

    public struct Playlist: Equatable, Sendable {
        public let name: String
        public let tracks: [Track]

        public init(name: String, tracks: [Track]) {
            self.name = name
            self.tracks = tracks
        }
    }

    public enum ImportError: Error, LocalizedError, Equatable {
        case invalidLink
        case emptyPlaylist
        case networkFailed

        public var errorDescription: String? {
            switch self {
            case .invalidLink: return "Invalid Spotify playlist link"
            case .emptyPlaylist: return "No songs in this playlist"
            case .networkFailed: return "Failed to load Spotify playlist"
            }
        }
    }

    /// Extracts a Spotify playlist ID from `https://open.spotify.com/playlist/<id>` or `spotify:playlist:<id>`.
    public static func parsePlaylistID(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("spotify:playlist:") {
            let id = String(trimmed.dropFirst("spotify:playlist:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return isValidID(id) ? id : nil
        }
        guard let url = URL(string: trimmed),
              let host = url.host?.lowercased(),
              url.scheme?.lowercased() == "https",
              host == "open.spotify.com"
        else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard let idx = parts.firstIndex(of: "playlist"), idx + 1 < parts.count else { return nil }
        let id = parts[idx + 1]
        return isValidID(id) ? id : nil
    }

    private static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    /// Fetches a public Spotify playlist via Spotify's public embed page (`__NEXT_DATA__`).
    public static func fetchPlaylist(id: String, session: URLSession = BitChordHTTP.session) async throws -> Playlist {
        guard isValidID(id), let url = URL(string: "https://open.spotify.com/embed/playlist/\(id)") else {
            throw ImportError.invalidLink
        }
        var request = URLRequest(url: url)
        request.setValue(BitChordHTTP.UserAgent.chromeDesktop, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let html = String(data: data, encoding: .utf8)
        else { throw ImportError.networkFailed }
        return try parseEmbedHTML(html)
    }

    /// Parses Spotify's `__NEXT_DATA__` JSON embedded in `/embed/playlist/<id>`.
    public static func parseEmbedHTML(_ html: String) throws -> Playlist {
        let marker = #"<script id="__NEXT_DATA__" type="application/json">"#
        guard let startRange = html.range(of: marker),
              let endRange = html[startRange.upperBound...].range(of: "</script>")
        else { throw ImportError.networkFailed }

        let jsonSlice = html[startRange.upperBound..<endRange.lowerBound]
        guard let jsonData = String(jsonSlice).data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let props = root["props"] as? [String: Any],
              let pageProps = props["pageProps"] as? [String: Any],
              let state = pageProps["state"] as? [String: Any],
              let data = state["data"] as? [String: Any],
              let entity = data["entity"] as? [String: Any]
        else { throw ImportError.networkFailed }

        let name = (entity["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Spotify Playlist"
        let rawTracks = entity["trackList"] as? [[String: Any]] ?? []
        let tracks: [Track] = rawTracks.compactMap { item in
            guard let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty
            else { return nil }
            let artist = (item["subtitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return Track(title: title, artist: artist)
        }
        guard !tracks.isEmpty else { throw ImportError.emptyPlaylist }
        return Playlist(name: name, tracks: tracks)
    }
}
