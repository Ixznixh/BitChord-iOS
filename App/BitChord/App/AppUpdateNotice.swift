import BitChordCore
import Foundation
import Observation
import UIKit

/// This launch's news of a newer release. It comes up by itself once, and Home's arrow reopens it
/// for as long as the app runs. Nothing is remembered between launches: closing the sheet, however
/// it is closed, only means "not now".
@MainActor @Observable
final class AppUpdateNotice {
    static let shared = AppUpdateNotice()

    private(set) var available: AppUpdate?
    private var wasShown = false
    private var started = false
    private let fetchUpdate: @MainActor (String, String, URLSession) async throws -> AppUpdate?

    init(fetchUpdate: @escaping @MainActor (String, String, URLSession) async throws -> AppUpdate? = { version, build, session in
        try await AppUpdate.fetch(currentVersion: version, currentBuild: build, session: session)
    }) {
        self.fetchUpdate = fetchUpdate
    }

    var isWaitingToShow: Bool { available != nil && !wasShown }

    /// The delay lets the shell render and queue restoration start before optional network work.
    @discardableResult
    func checkOnce(after delay: Duration = .seconds(3), session: URLSession = BitChordHTTP.session,
                   launch: AppLaunchOptions = .current) -> Task<Void, Never>? {
        // A UI test launch checks nothing, so a release can't cover what the test drives.
        guard !started, !launch.isUITest else { return nil }
        started = true
        // The process owns this task so replacing the shell cannot cancel the launch's check.
        return Task(priority: .background) { await check(after: delay, session: session) }
    }

    private func check(after delay: Duration, session: URLSession) async {
        do {
            try await Task.sleep(for: delay)
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
            available = try await fetchUpdate(version, build, session)
        } catch {
            DiagnosticLog.shared.record(.warning, category: "AppUpdate", track: nil,
                                        message: "Update check failed (\(type(of: error)))")
        }
    }

    /// Opens the sheet by itself, once nothing else is on screen: a screen's own sheet or alert is
    /// known only to UIKit.
    func showOnce(in router: AppRouter, over screen: @MainActor () -> UIViewController? = CrashReports.screen,
                  checkingEvery interval: Duration = .seconds(1)) async {
        while isWaitingToShow, !Task.isCancelled {
            if router.sheet == nil, let screen = screen(), screen.presentedViewController == nil {
                return present(in: router)
            }
            try? await Task.sleep(for: interval)
        }
    }

    func present(in router: AppRouter) {
        guard let available else { return }
        wasShown = true
        router.present(.update(available))
    }

    /// Hands a direct IPA URL to SideStore or AltStore Classic when installed, falling back
    /// safely to this fork's GitHub Releases page if no sideloader scheme can open it.
    static func preferredDownloadURLs(for directIPAURL: URL?) -> [URL] {
        guard let directIPAURL, directIPAURL.scheme == "https",
              directIPAURL.host == "github.com",
              directIPAURL.pathExtension.lowercased() == "ipa" else {
            return [AppUpdate.downloadURL]
        }
        let encoded = directIPAURL.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? directIPAURL.absoluteString
        var urls: [URL] = []
        if let sidestore = URL(string: "sidestore://install?url=\(encoded)") { urls.append(sidestore) }
        if let altstore = URL(string: "altstore://install?url=\(encoded)") { urls.append(altstore) }
        urls.append(AppUpdate.downloadURL)
        return urls
    }

    /// Android's Download without an APK to fetch: tries SideStore/AltStore handoff when an exact
    /// release asset URL is present, otherwise opens GitHub Releases outside the app.
    static func download(in router: AppRouter, directIPAURL: URL? = nil) {
        let candidates = preferredDownloadURLs(for: directIPAURL)
        for url in candidates {
            if url.scheme == "https" || UIApplication.shared.canOpenURL(url) {
                router.openExternalURL(url)
                router.dismissSheet()
                return
            }
        }
        router.openExternalURL(AppUpdate.downloadURL)
        router.dismissSheet()
    }
}
