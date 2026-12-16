import BitChordCore
import Foundation

/// Resonance's v1 native API. There is no default server; the user chooses the destination.
public struct ResonanceAccount: Codable, Equatable, Sendable {
    public let id: UUID
    public let server: URL
    public let username: String
    public let apiKey: String

    public init?(server: String, username: String, apiKey: String, id: UUID = UUID()) {
        let raw = server.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, raw.count <= 500, !user.isEmpty, user != ".", user != "..",
              !key.isEmpty, key.rangeOfCharacter(from: .controlCharacters) == nil,
              var parts = URLComponents(string: raw.contains("://") ? raw : "https://" + raw),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.allSatisfy({ $0 == "/" }) else { return nil }
        parts.scheme = "https"
        parts.path = ""
        guard let normalized = parts.url else { return nil }
        self.id = id
        self.server = normalized
        self.username = user
        self.apiKey = key
    }
}

public struct ResonanceListen: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let artist: String
    public let track: String
    public let album: String?
    public var durationMs: Int64
    public let timestampSeconds: Int64

    public init(song: Song, durationMs: Int64, timestampSeconds: Int64, primaryArtistOnly: Bool = false) {
        id = UUID()
        artist = primaryArtistOnly ? ArtistCredit.primary(of: song.artist) : song.artist
        track = song.title
        album = song.albumName
        self.durationMs = durationMs
        self.timestampSeconds = timestampSeconds
    }
}

public struct ResonanceClient: Sendable {
    private let session: URLSession

    private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    public init(session: URLSession? = nil) { self.session = session ?? URLSession(configuration: .ephemeral) }

    public enum Endpoint: String, Sendable { case profile, listens, nowplaying }

    public static func request(account: ResonanceAccount, endpoint: Endpoint, body: Data? = nil) -> URLRequest? {
        guard var parts = URLComponents(url: account.server, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil,
              !account.username.isEmpty, account.username != ".", account.username != "..",
              account.apiKey.rangeOfCharacter(from: .controlCharacters) == nil,
              let user = account.username.addingPercentEncoding(withAllowedCharacters:
                  CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) else { return nil }
        parts.percentEncodedPath = "/api/v1/users/" + user + "/" + endpoint.rawValue
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpMethod = endpoint == .profile ? "GET" : "POST"
        request.setValue("Bearer " + account.apiKey, forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }

    public static func listenBody(_ listen: ResonanceListen) -> Data? {
        guard !listen.track.isEmpty, !listen.artist.isEmpty else { return nil }
        let timestamp = max(listen.timestampSeconds, 1_033_430_400)
        var body: [String: Any] = [
            "artist": listen.artist, "track": listen.track,
            "listened_at": ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
        ]
        if let album = listen.album, !album.isEmpty { body["album"] = album }
        if listen.durationMs > 0 { body["duration_ms"] = listen.durationMs }
        return try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    public static func nowPlayingBody(_ listen: ResonanceListen, positionMs: Int64) -> Data? {
        guard !listen.track.isEmpty, !listen.artist.isEmpty else { return nil }
        let expires = listen.durationMs > 0 ? max(1, min(86_400, (listen.durationMs - max(0, positionMs)) / 1000)) : 60
        var body: [String: Any] = ["artist": listen.artist, "track": listen.track, "expires_in": expires]
        if let album = listen.album, !album.isEmpty { body["album"] = album }
        return try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    public func check(_ account: ResonanceAccount) async -> Bool {
        (200...299).contains(await send(Self.request(account: account, endpoint: .profile)))
    }

    public func submit(_ listen: ResonanceListen, to account: ResonanceAccount) async -> Int {
        guard let body = Self.listenBody(listen) else { return 400 }
        return await send(Self.request(account: account, endpoint: .listens, body: body))
    }

    public func nowPlaying(_ listen: ResonanceListen, positionMs: Int64, to account: ResonanceAccount) async {
        guard let body = Self.nowPlayingBody(listen, positionMs: positionMs) else { return }
        _ = await send(Self.request(account: account, endpoint: .nowplaying, body: body))
    }

    private func send(_ request: URLRequest?) async -> Int {
        guard let request else { return 400 }
        do {
            let (_, response) = try await session.data(for: request, delegate: NoRedirect())
            return (response as? HTTPURLResponse)?.statusCode ?? -1
        } catch { return -1 }
    }

    public static func isRetryable(_ status: Int) -> Bool {
        status == -1 || status == 408 || status == 429 || (500...599).contains(status)
    }
}
