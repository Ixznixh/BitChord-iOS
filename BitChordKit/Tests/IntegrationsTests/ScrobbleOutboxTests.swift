import XCTest
@testable import Integrations

final class ScrobbleOutboxTests: XCTestCase {

    func testEnqueuePersistsAcrossInstancesAndFlushRemovesDelivered() async {
        let dir = FileManager.default.temporaryDirectory.appending(path: "scrobble-outbox-\(UUID().uuidString)", directoryHint: .isDirectory)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "outbox.json")

        let outbox = ScrobbleOutbox(fileURL: file)
        let ts1: Int64 = 1_765_432_100
        let ts2: Int64 = 1_765_432_200
        await outbox.enqueue(ScrobbleOutbox.Entry(service: .lastfm, artist: "A", track: "T1", timestampSeconds: ts1))
        await outbox.enqueue(ScrobbleOutbox.Entry(service: .listenBrainz, artist: "B", track: "T2", timestampSeconds: ts2))

        let reloaded = ScrobbleOutbox(fileURL: file)
        let pending = await reloaded.pendingCount
        XCTAssertEqual(pending, 2)

        let delivered = await reloaded.flush { entry in
            entry.service == .lastfm
        }
        XCTAssertEqual(delivered, 1)
        let after = await reloaded.allEntries()
        XCTAssertEqual(after.count, 1)
        XCTAssertEqual(after.first?.service, .listenBrainz)
        XCTAssertEqual(after.first?.attempts, 1)
    }
}
