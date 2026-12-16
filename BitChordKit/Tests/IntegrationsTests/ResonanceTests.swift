import BitChordCore
import Foundation
import XCTest
@testable import Integrations

final class ResonanceTests: XCTestCase {
    func testAccountRequiresExplicitSecureHostAndNoEmbeddedCredentials() throws {
        let account = try XCTUnwrap(ResonanceAccount(server: " music.example.test:8443/ ", username: "a/b ü", apiKey: "key"))
        XCTAssertEqual(account.server.absoluteString, "https://music.example.test:8443")
        XCTAssertNil(ResonanceAccount(server: "", username: "a", apiKey: "key"))
        XCTAssertNil(ResonanceAccount(server: "http://192.168.1.5", username: "a", apiKey: "key"))
        XCTAssertNil(ResonanceAccount(server: "https://a:b@music.example.test", username: "a", apiKey: "key"))
        XCTAssertNil(ResonanceAccount(server: "https://music.example.test/other", username: "a", apiKey: "key"))
        XCTAssertNil(ResonanceAccount(server: "https://music.example.test?a=b", username: "a", apiKey: "key"))
        let request = try XCTUnwrap(ResonanceClient.request(account: account, endpoint: .profile))
        XCTAssertEqual(request.url?.absoluteString, "https://music.example.test:8443/api/v1/users/a%2Fb%20%C3%BC/profile")
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer key")
    }

    func testListenAndNowPlayingBodies() throws {
        let song = Song(videoId: "x", title: "A \"quoted\" track", artist: "Artist", albumName: "Album")
        let listen = ResonanceListen(song: song, durationMs: 120_000, timestampSeconds: 1_765_432_100)
        let body = try XCTUnwrap(ResonanceClient.listenBody(listen))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["track"] as? String, song.title)
        XCTAssertEqual(json["duration_ms"] as? Int, 120_000)
        XCTAssertNotNil(ISO8601DateFormatter().date(from: json["listened_at"] as? String ?? ""))
        let nowBody = try XCTUnwrap(ResonanceClient.nowPlayingBody(listen, positionMs: 30_000))
        let nowJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: nowBody) as? [String: Any])
        XCTAssertEqual(nowJSON["expires_in"] as? Int, 90)
        XCTAssertNil(nowJSON["listened_at"])
    }

    func testRetryOnlyTransportAndRetryableStatuses() {
        for status in [-1, 408, 429, 500, 503] { XCTAssertTrue(ResonanceClient.isRetryable(status)) }
        for status in [200, 400, 401, 403, 404] { XCTAssertFalse(ResonanceClient.isRetryable(status)) }
    }

    func testOutboxPersistsOnlySameOwnerAndForgetsOnDisconnect() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "outbox.json")
        let owner = UUID()
        let different = UUID()
        let listen = ResonanceListen(song: Song(videoId: "x", title: "Track", artist: "Artist"),
                                     durationMs: 123_000, timestampSeconds: 1_765_432_100)
        let outbox = ResonanceOutbox(file: file)
        await outbox.enqueue(listen, owner: owner)
        await outbox.flush(owner: owner) { _ in 503 }
        let saved = try Data(contentsOf: file)
        let reopened = ResonanceOutbox(file: file)
        await reopened.flush(owner: different) { _ in 200 }
        XCTAssertEqual(try Data(contentsOf: file), saved)
        await reopened.forget(owner)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        await reopened.enqueue(listen, owner: owner)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
