import XCTest
@testable import BitChord

@MainActor
final class SpotifyImportWriterTests: XCTestCase {
    func testBatchesAreBoundedAndKeepOrderIncludingDuplicates() {
        let ids = (0..<123).map { "id\($0)" } + ["id0"]
        let batches = SpotifyImportWriter.batches(ids)
        XCTAssertEqual(batches.map(\.count), [50, 50, 24])
        XCTAssertEqual(batches.flatMap { $0 }, ids)
        XCTAssertTrue(SpotifyImportWriter.batches([]).isEmpty)
    }

    func testWritesOneNewPlaylistAndAddsRemainingChunksInOrder() async throws {
        let service = FakeCollectionsService()
        let ids = (0..<123).map { "id\($0)" }
        let result = try await SpotifyImportWriter.write(title: "Import", ids: ids, service: service,
                                                        listener: service.listenerKey)
        XCTAssertTrue(result.complete)
        XCTAssertEqual(result.confirmedCount, 123)
        XCTAssertEqual(service.createdPlaylists.count, 1)
        XCTAssertEqual(service.createdPlaylists.first?.videoIds, Array(ids.prefix(50)))
        XCTAssertEqual(service.added.flatMap { $0.videoIds }, Array(ids.dropFirst(50)))
        XCTAssertEqual(service.added.map { $0.playlistId }, ["PLnew1", "PLnew1"])
    }

    func testFailedSecondBatchReportsPartialWithoutRecreatingPlaylist() async throws {
        let service = FakeCollectionsService()
        service.addFailures = ["PLnew1"]
        let result = try await SpotifyImportWriter.write(title: "Import", ids: (0..<120).map { String($0) },
                                                        service: service, listener: service.listenerKey)
        XCTAssertFalse(result.complete)
        XCTAssertEqual(result.confirmedCount, 50)
        XCTAssertEqual(result.requestedCount, 120)
        XCTAssertEqual(service.createdPlaylists.count, 1)
        XCTAssertEqual(service.calls, ["create:Import", "add:PLnew1"])
    }

    func testAccountSwitchBeforeWriteRefusesImport() async {
        let service = FakeCollectionsService()
        do {
            _ = try await SpotifyImportWriter.write(title: "Import", ids: ["id"], service: service,
                                                    listener: "old-listener")
            XCTFail("Must not write to another account")
        } catch {
            XCTAssertTrue(service.createdPlaylists.isEmpty)
        }
    }
}
