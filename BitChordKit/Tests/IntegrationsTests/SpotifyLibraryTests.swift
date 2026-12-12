import Foundation
import XCTest
@testable import Integrations

final class SpotifyLibraryTests: XCTestCase {

    func testParsesPlaylistPageAndSelectsWidestCover() throws {
        let json = """
        {
          "data": {
            "me": {
              "libraryV3": {
                "totalCount": 2,
                "items": [
                  {
                    "item": {
                      "__typename": "PlaylistResponseWrapper",
                      "_uri": "spotify:playlist:pl_1",
                      "data": {
                        "__typename": "Playlist",
                        "name": "Late Night Drive",
                        "ownerV2": { "data": { "name": "Maanya" } },
                        "images": {
                          "items": [
                            {
                              "sources": [
                                { "url": "https://img/300.jpg", "width": 300 },
                                { "url": "https://img/640.jpg", "width": 640 },
                                { "url": "https://img/60.jpg", "width": 60 }
                              ]
                            }
                          ]
                        }
                      }
                    }
                  },
                  {
                    "item": {
                      "__typename": "AlbumResponseWrapper",
                      "_uri": "spotify:album:al_1",
                      "data": { "__typename": "Album", "name": "Ignored Album" }
                    }
                  }
                ]
              }
            }
          }
        }
        """.data(using: .utf8)!

        let (items, total, rawCount) = try SpotifyLibrary.parsePlaylistPage(data: json)
        XCTAssertEqual(total, 2)
        XCTAssertEqual(rawCount, 2)
        XCTAssertEqual(items, [
            SpotifyLibraryPlaylist(
                id: "pl_1",
                name: "Late Night Drive",
                owner: "Maanya",
                imageUrl: "https://img/640.jpg"
            )
        ])
    }

    func testParsesTrackPageAndLikedPage() throws {
        let playlistJSON = """
        {
          "data": {
            "playlistV2": {
              "content": {
                "totalCount": 1,
                "items": [
                  {
                    "itemV2": {
                      "data": {
                        "name": "Midnight City",
                        "uri": "spotify:track:tr_1",
                        "artists": { "items": [ { "profile": { "name": "M83" } }, { "profile": { "name": "Guest" } } ] },
                        "albumOfTrack": {
                          "name": "Hurry Up",
                          "coverArt": { "sources": [ { "url": "https://img/small.jpg" }, { "url": "https://img/large.jpg" } ] }
                        },
                        "duration": { "totalMilliseconds": 243000 }
                      }
                    }
                  }
                ]
              }
            }
          }
        }
        """.data(using: .utf8)!

        let (playlistTracks, total, raw) = try SpotifyLibrary.parseTrackPage(data: playlistJSON)
        XCTAssertEqual(total, 1)
        XCTAssertEqual(raw, 1)
        XCTAssertEqual(playlistTracks.first?.searchQuery, "Midnight City M83, Guest")
        XCTAssertEqual(playlistTracks.first?.imageUrl, "https://img/large.jpg")
        XCTAssertEqual(playlistTracks.first?.durationMs, 243_000)

        let likedJSON = """
        {
          "data": {
            "me": {
              "library": {
                "tracks": {
                  "totalCount": 1,
                  "items": [
                    {
                      "track": {
                        "_uri": "spotify:track:lk_1",
                        "data": {
                          "name": "Starlight",
                          "artists": { "items": [ { "profile": { "name": "Muse" } } ] },
                          "albumOfTrack": {
                            "name": "Black Holes",
                            "coverArt": { "sources": [ { "url": "https://img/muse.jpg" } ] }
                          },
                          "trackDuration": { "totalMilliseconds": 240000 }
                        }
                      }
                    }
                  ]
                }
              }
            }
          }
        }
        """.data(using: .utf8)!

        let (likedTracks, likedTotal, likedRaw) = try SpotifyLibrary.parseLikedPage(data: likedJSON)
        XCTAssertEqual(likedTotal, 1)
        XCTAssertEqual(likedRaw, 1)
        XCTAssertEqual(likedTracks.first?.id, "lk_1")
        XCTAssertEqual(likedTracks.first?.title, "Starlight")
        XCTAssertEqual(likedTracks.first?.artist, "Muse")
    }

    func testPlaylistsPaginatesAndPrependsLikedSongs() async throws {
        let session = makeSession { request in
            let body = try XCTUnwrap(request.httpBodyStreamData())
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let vars = try XCTUnwrap(json["variables"] as? [String: Any])
            let offset = vars["offset"] as? Int ?? 0
            let pagePayload: String
            if offset == 0 {
                pagePayload = """
                {"data":{"me":{"libraryV3":{"totalCount":2,"items":[{"item":{"__typename":"PlaylistResponseWrapper","_uri":"spotify:playlist:p1","data":{"__typename":"Playlist","name":"First"}}}]}}}}
                """
            } else {
                pagePayload = """
                {"data":{"me":{"libraryV3":{"totalCount":2,"items":[{"item":{"__typename":"PlaylistResponseWrapper","_uri":"spotify:playlist:p2","data":{"__typename":"Playlist","name":"Second"}}}]}}}}
                """
            }
            return (200, pagePayload.data(using: .utf8)!)
        }
        let library = SpotifyLibrary(auth: StubAuth(tokensValue: SpotifyLibraryTokens(bearer: "b", clientToken: "c")), session: session)
        let result = try await library.playlists()
        XCTAssertEqual(result.map(\.id), [SpotifyLibrary.likedID, "p1", "p2"])
        XCTAssertEqual(result.first?.name, "Liked Songs")
    }

    func testSignedOutAndRateLimitErrors() async {
        let session = makeSession { _ in (429, Data()) }
        let signedOutLib = SpotifyLibrary(auth: StubAuth(tokensValue: nil), session: session)
        do {
            _ = try await signedOutLib.playlists()
            XCTFail("Expected signedOut")
        } catch let error as SpotifyLibraryError {
            XCTAssertEqual(error, .signedOut)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        let rateLimitedLib = SpotifyLibrary(auth: StubAuth(tokensValue: SpotifyLibraryTokens(bearer: "b")), session: session)
        do {
            _ = try await rateLimitedLib.playlists()
            XCTFail("Expected rateLimited")
        } catch let error as SpotifyLibraryError {
            XCTAssertEqual(error, .rateLimited)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    private func makeSession(handler: @escaping @Sendable (URLRequest) throws -> (Int, Data)) -> URLSession {
        StubProtocol.setHandler(handler)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: config)
    }
}

private struct StubAuth: SpotifyLibraryAuth {
    let tokensValue: SpotifyLibraryTokens?
    func tokens() async -> SpotifyLibraryTokens? { tokensValue }
}

private final class StubProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: (@Sendable (URLRequest) throws -> (Int, Data))?

    static func setHandler(_ newHandler: @escaping @Sendable (URLRequest) throws -> (Int, Data)) {
        lock.withLock { handler = newHandler }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let current = Self.lock.withLock { Self.handler }
        do {
            guard let current else {
                client?.urlProtocol(self, didFailWithError: URLError(.unknown))
                return
            }
            let (status, data) = try current(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private extension URLRequest {
    func httpBodyStreamData() -> Data? {
        if let httpBody { return httpBody }
        guard let stream = httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
