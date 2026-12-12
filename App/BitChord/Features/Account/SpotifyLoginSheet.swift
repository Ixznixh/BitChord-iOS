import BitChordCore
import SwiftUI
import WebKit

/// Clears only Spotify cookies and web storage so disconnecting forgets the Spotify session
/// without disturbing YouTube Music's Google sign-in cookies.
enum SpotifySessionCleaner {
    private static let spotifyDomains = ["spotify.com", "open.spotify.com", "accounts.spotify.com", "www.spotify.com"]
    private static let loginHostSuffixes = ["spotify.com", "scdn.co", "google.com", "gstatic.com", "facebook.com", "apple.com"]

    static func isAllowedLoginHost(_ url: URL?) -> Bool {
        guard url?.scheme?.lowercased() == "https",
              let host = url?.host?.lowercased(), !host.isEmpty else { return false }
        return loginHostSuffixes.contains { host == $0 || host.hasSuffix(".\($0)") }
    }

    static func extractSpDcCookie(from cookies: [HTTPCookie]) -> String? {
        cookies.first {
            $0.name == "sp_dc"
                && $0.domain.lowercased().contains("spotify.com")
                && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }?.value
    }

    @MainActor
    static func clearWebSession() async {
        let store = WKWebsiteDataStore.default()
        let cookies = await store.httpCookieStore.allCookies()
        for cookie in cookies where spotifyDomains.contains(where: { cookie.domain.lowercased().contains($0) }) {
            await store.httpCookieStore.deleteCookie(cookie)
        }
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        let spotifyRecords = records.filter { record in
            spotifyDomains.contains { record.displayName.lowercased().contains($0) }
        }
        if !spotifyRecords.isEmpty {
            await store.removeData(ofTypes: types, for: spotifyRecords)
        }
    }
}

/// In-app Spotify sign-in sheet (`accounts.spotify.com` → `open.spotify.com`), capturing the `sp_dc` cookie.
struct SpotifyLoginSheet: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var onConnected: ((String) -> Void)?

    var body: some View {
        NavigationStack {
            SpotifyLoginWebView { token in
                settings.spotifySpdcToken = token
                onConnected?(token)
                dismiss()
            }
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(L10n.spotifySignIn)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.cancel) { dismiss() }
                }
            }
        }
    }
}

private struct SpotifyLoginWebView: UIViewRepresentable {
    static let loginURL = URL(string: "https://accounts.spotify.com/login?continue=https%3A%2F%2Fopen.spotify.com%2F")!
    let onConnected: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onConnected: onConnected)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 18 / 255, green: 18 / 255, blue: 18 / 255, alpha: 1)
        webView.load(URLRequest(url: Self.loginURL))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        private let onConnected: (String) -> Void
        private var delivered = false

        init(onConnected: @escaping (String) -> Void) {
            self.onConnected = onConnected
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            let allowed = SpotifySessionCleaner.isAllowedLoginHost(navigationAction.request.url)
            decisionHandler(allowed ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !delivered,
                  let url = webView.url,
                  url.host?.lowercased() == "open.spotify.com" else { return }
            Task { @MainActor in
                let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
                guard !delivered, let token = SpotifySessionCleaner.extractSpDcCookie(from: cookies) else { return }
                delivered = true
                onConnected(token)
            }
        }
    }
}
