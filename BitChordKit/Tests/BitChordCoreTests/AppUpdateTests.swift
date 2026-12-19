import XCTest
import BitChordTestSupport
@testable import BitChordCore

final class AppUpdateTests: XCTestCase {
    private func source(version: String = "1.0.2", build: String = "9") -> Data {
        Data("""
        {"apps":[{"bundleIdentifier":"com.music.bitchord","versions":[
          {"version":"\(version)","buildVersion":"\(build)","localizedDescription":"Playback fixes"},
          {"version":"99.0","buildVersion":"999","localizedDescription":"Ignore later entries"}
        ]}]}
        """.utf8)
    }

    func testAnOlderInstallGetsTheFirstReleaseAndItsNotes() throws {
        let update = try XCTUnwrap(AppUpdate.available(in: source(), currentVersion: "1.0.1",
                                                      currentBuild: "4"))
        XCTAssertEqual(update.version, "1.0.2")
        XCTAssertEqual(update.buildVersion, "9")
        XCTAssertEqual(update.localizedDescription, "Playback fixes")
    }

    func testVersionAndBuildAreComparedNumericallyWithVersionTakingPrecedence() throws {
        let cases: [(String, String, String, String, Bool)] = [
            ("1.0.2", "9", "1.0.2", "9", false),
            ("1.0.2", "9", "1.0.2", "10", false),
            ("1.0.2", "9", "1.1", "1", false),
            ("1.0.2", "10", "1.0.2", "9", true),
            ("1.10", "1", "1.9", "99", true),
            ("1.9", "99", "1.10", "1", false),
            ("1.0.0", "9", "1", "9", false),
            ("1", "9.1", "1.0", "9", true),
            ("1.0.2", "9", "1.0.2-beta2", "9", true),
            ("1.0.2-beta2", "10", "1.0.2", "9", false)
        ]
        for (latest, latestBuild, current, currentBuild, expected) in cases {
            let update = try AppUpdate.available(in: source(version: latest, build: latestBuild),
                                                 currentVersion: current, currentBuild: currentBuild)
            XCTAssertEqual(update != nil, expected, "\(latest) (\(latestBuild)) versus \(current) (\(currentBuild))")
        }
    }

    func testMalformedSourcesCannotProduceANotice() {
        let malformed = [
            "not JSON", "{}", #"{"apps":[]}"#, #"{"apps":[{"versions":[]}]}"#,
            #"{"apps":[{"bundleIdentifier":"com.example.other","versions":[]}]}"#,
            #"{"apps":[{"bundleIdentifier":"com.music.bitchord","versions":[{"version":"1.0.2","buildVersion":9,"localizedDescription":"notes"}]}]}"#,
            #"{"apps":[{"bundleIdentifier":"com.music.bitchord","versions":[{"version":"1.0.2","buildVersion":"9"}]}]}"#
        ]
        for json in malformed {
            XCTAssertThrowsError(try AppUpdate.available(in: Data(json.utf8), currentVersion: "1.0.1",
                                                         currentBuild: "4"))
        }
        for invalid in ["", "1..2", "v1.2", "1.2-", "-1", "1.a", "99999999999999999999999"] {
            XCTAssertThrowsError(try AppUpdate.available(in: source(version: invalid), currentVersion: "1.0.1",
                                                         currentBuild: "4"))
            XCTAssertThrowsError(try AppUpdate.available(in: source(build: invalid), currentVersion: "1.0.1",
                                                         currentBuild: "4"))
        }
    }

    func testAnEmptyIndependentChannelDoesNotOfferAnUpdate() throws {
        let data = Data(#"{"apps":[{"bundleIdentifier":"com.music.bitchord","versions":[]}]}"#.utf8)
        XCTAssertNil(try AppUpdate.available(in: data, currentVersion: "1.0.4", currentBuild: "22"))
    }

    func testAnUnrelatedAppsReleaseCannotOverrideThisChannel() throws {
        let data = Data(#"{"apps":[{"bundleIdentifier":"com.example.other","versions":[{"version":"99.0","buildVersion":"999","localizedDescription":"Wrong app"}]},{"bundleIdentifier":"com.music.bitchord","versions":[]}]}"#.utf8)
        XCTAssertNil(try AppUpdate.available(in: data, currentVersion: "1.0.4", currentBuild: "22"))
    }

    func testDownloadPageBelongsToThisFork() {
        XCTAssertEqual(AppUpdate.downloadURL.absoluteString, "https://github.com/Ixznixh/BitChord-iOS/releases")
    }

    func testInstallLinksPointToTheExactPublishedIPA() throws {
        let update = try XCTUnwrap(AppUpdate.available(in: source(version: "1.0.4", build: "24"),
                                                       currentVersion: "1.0.4", currentBuild: "23"))
        let expected = "https://github.com/Ixznixh/BitChord-iOS/releases/download/v1.0.4-build24/BitChord-1.0.4-24.ipa"
        XCTAssertEqual(update.releaseIPAURL?.absoluteString, expected)
        XCTAssertEqual(update.sideloaderInstallURLs.compactMap(\.scheme), ["sidestore", "altstore-classic", "altstore"])
        for url in update.sideloaderInstallURLs {
            XCTAssertEqual(url.host, "install")
            XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                           [URLQueryItem(name: "url", value: expected)])
        }
    }

    func testNonPublishedPrereleaseVersionUsesTheWebFallback() throws {
        let update = try XCTUnwrap(AppUpdate.available(in: source(version: "1.0.5-beta", build: "24"),
                                                       currentVersion: "1.0.4", currentBuild: "23"))
        XCTAssertNil(update.releaseIPAURL)
        XCTAssertTrue(update.sideloaderInstallURLs.isEmpty)
    }

    func testFetchUsesTheSourceWithoutSendingAppData() async throws {
        let stub = URLProtocolStub()
        stub.register(url: AppUpdate.sourceURL, response: .data(source()))
        let update = try await AppUpdate.fetch(currentVersion: "1.0.1", currentBuild: "4", session: stub.makeSession())
        XCTAssertEqual(update?.buildVersion, "9")
        let request = try XCTUnwrap(stub.requests.first)
        XCTAssertEqual(stub.requests.count, 1)
        XCTAssertEqual(request.url?.absoluteString, "https://raw.githubusercontent.com/Ixznixh/BitChord-iOS/independent-base/updates/channel.json")
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertNil(request.httpBody)
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }

    func testBadHTTPMalformedJSONAndOfflineAllFailWithoutAnUpdate() async {
        let responses: [URLProtocolStub.Response] = [
            .data(source(), status: 503), .text("not JSON"), .failure(.notConnectedToInternet)
        ]
        for response in responses {
            let stub = URLProtocolStub()
            stub.register(url: AppUpdate.sourceURL, response: response)
            do {
                _ = try await AppUpdate.fetch(currentVersion: "1.0.1", currentBuild: "4", session: stub.makeSession())
                XCTFail("An unsuccessful check must not offer an update")
            } catch {
                XCTAssertEqual(stub.requests.count, 1)
            }
        }
    }
}
