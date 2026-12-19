import Foundation
import UIKit
import XCTest
import BitChordCore
@testable import BitChord

@MainActor
final class AppUpdateNoticeTests: XCTestCase {
    /// The transport and parsing are exercised by AppUpdateTests. Here a deterministic
    /// source isolates the notice's launch and presentation rules from URLProtocol routing.
    @MainActor
    private final class UpdateSource {
        private(set) var requests = 0

        func fetch(version: String, build: String, session: URLSession) async throws -> AppUpdate? {
            requests += 1
            let data = Data(#"{"apps":[{"bundleIdentifier":"com.music.bitchord","versions":[{"version":"999.0","buildVersion":"9","localizedDescription":"Fixes"}]}]}"#.utf8)
            return try AppUpdate.available(in: data, currentVersion: version, currentBuild: build)
        }
    }

    /// A launch whose one check has found a newer release.
    private func launch() async -> (notice: AppUpdateNotice, checks: UpdateSource) {
        let source = UpdateSource()
        let notice = AppUpdateNotice(fetchUpdate: source.fetch)
        let task = notice.checkOnce(after: .zero, launch: AppLaunchOptions())
        XCTAssertNotNil(task)
        XCTAssertNil(notice.checkOnce(after: .zero, launch: AppLaunchOptions()))
        await task?.value
        XCTAssertNotNil(notice.available, "the release is found")
        return (notice, source)
    }

    private func makeScreen() -> UIViewController {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let screen = UIViewController()
        window.rootViewController = screen
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in window.isHidden = true }
        return screen
    }

    func testItShowsItselfOnceALaunchAndReopensByHand() async throws {
        let (notice, checks) = await launch()
        let update = try XCTUnwrap(notice.available)
        let router = AppRouter(), screen = makeScreen()
        await notice.showOnce(in: router, over: { screen })
        XCTAssertEqual(router.sheet, .update(update))

        router.dismissSheet()
        XCTAssertFalse(notice.isWaitingToShow)
        await notice.showOnce(in: router, over: { screen })
        XCTAssertNil(router.sheet, "closed, it stays closed")

        notice.present(in: router)
        XCTAssertEqual(router.sheet, .update(update))
        XCTAssertEqual(checks.requests, 1, "one check a launch")

        let next = await launch().notice
        XCTAssertTrue(next.isWaitingToShow, "the next launch offers it again")
    }

    func testOpenedByHandFirstItDoesNotComeUpAgain() async {
        let (notice, _) = await launch()
        let router = AppRouter(), screen = makeScreen()
        notice.present(in: router)
        router.dismissSheet()
        await notice.showOnce(in: router, over: { screen })
        XCTAssertNil(router.sheet)
    }

    /// A UI test launch checks nothing, so a release can't cover what the test drives.
    func testAUITestLaunchChecksNothing() async {
        let source = UpdateSource()
        let notice = AppUpdateNotice(fetchUpdate: source.fetch)
        XCTAssertNil(notice.checkOnce(after: .zero, launch: AppLaunchOptions(isUITest: true)))
        XCTAssertEqual(source.requests, 0, "a UI test launch asks the update source nothing")
        let normal = notice.checkOnce(after: .zero, launch: AppLaunchOptions())
        XCTAssertNotNil(normal)
        await normal?.value
        XCTAssertEqual(source.requests, 1)
        XCTAssertNotNil(notice.available)
    }

    /// 1.0.2's alert saved the build on Later and on Download, and hid it from then on.
    func testABuildSavedByAnOlderVersionsLaterIsStillOffered() async {
        let key = "dismissed_update_builds"
        let saved = UserDefaults.standard.object(forKey: key)
        addTeardownBlock { UserDefaults.standard.set(saved, forKey: key) }
        UserDefaults.standard.set(["9"], forKey: key)
        let (notice, _) = await launch()
        XCTAssertTrue(notice.isWaitingToShow)
    }

    func testDownloadPrefersSideStoreAndLeavesTheReleaseOnOffer() async throws {
        let (notice, _) = await launch()
        let update = try XCTUnwrap(notice.available)
        let router = AppRouter()
        var attempted: [URL] = []
        var fallback: [URL] = []
        router.openExternalURL = { fallback.append($0) }
        notice.present(in: router)
        await AppUpdateNotice.download(update, in: router) { url in
            attempted.append(url)
            return true
        }
        XCTAssertEqual(attempted, Array(update.sideloaderInstallURLs.prefix(1)))
        XCTAssertEqual(attempted.first?.scheme, "sidestore")
        XCTAssertTrue(fallback.isEmpty)
        XCTAssertNil(router.sheet)
        XCTAssertNotNil(notice.available)
    }

    func testDownloadTriesAltStoreClassicWhenSideStoreCannotOpen() async throws {
        let (notice, _) = await launch()
        let update = try XCTUnwrap(notice.available)
        let router = AppRouter()
        var schemes: [String] = []
        router.openExternalURL = { _ in XCTFail("AltStore opened, no browser needed") }
        await AppUpdateNotice.download(update, in: router) { url in
            schemes.append(url.scheme ?? "")
            return url.scheme == "altstore-classic"
        }
        XCTAssertEqual(schemes, ["sidestore", "altstore-classic"])
    }

    func testDownloadUsesWebFallbackWhenNoSideloaderOpens() async throws {
        let (notice, _) = await launch()
        let update = try XCTUnwrap(notice.available)
        let router = AppRouter()
        var attempted: [URL] = []
        var fallback: [URL] = []
        router.openExternalURL = { fallback.append($0) }
        notice.present(in: router)
        await AppUpdateNotice.download(update, in: router) { url in
            attempted.append(url)
            return false
        }
        XCTAssertEqual(attempted, update.sideloaderInstallURLs)
        XCTAssertEqual(fallback, [AppUpdate.downloadURL])
        XCTAssertNil(router.sheet)
        XCTAssertNotNil(notice.available)
    }

    func testItWaitsForAScreensOwnSheetAndStopsWhenCancelled() async {
        let (notice, _) = await launch()
        let router = AppRouter(), screen = makeScreen()
        screen.present(UIViewController(), animated: false)

        let cancelled = Task { await notice.showOnce(in: router, over: { screen }, checkingEvery: .milliseconds(20)) }
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(router.sheet)
        cancelled.cancel()
        await cancelled.value
        XCTAssertTrue(notice.isWaitingToShow, "a wait cut short doesn't use up the launch's showing")

        let waiting = Task { await notice.showOnce(in: router, over: { screen }, checkingEvery: .milliseconds(20)) }
        await withCheckedContinuation { done in screen.dismiss(animated: false) { done.resume() } }
        await waiting.value
        XCTAssertNotNil(router.sheet)
    }
}
