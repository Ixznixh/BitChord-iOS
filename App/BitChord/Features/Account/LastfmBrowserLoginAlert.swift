import BitChordCore
import Integrations
import SwiftUI

/// Browser authorization avoids collecting Last.fm passwords in BitChord.
struct LastfmBrowserLoginAlert: View {
    let onDismiss: () -> Void
    @Environment(AppSettings.self) private var settings
    @Environment(\.openURL) private var openURL
    @State private var task: Task<Void, Never>?
    @State private var loading = false
    @State private var approvalURL: URL?
    @State private var error: String?

    var body: some View {
        FrostedAlertCard(onDismiss: cancel) {
            AlertBody {
                AlertHeader(title: L10n.lastfmLogin,
                            message: error ?? (loading
                                ? "Approve access in your browser, then return to BitChord."
                                : "Sign in on the Last.fm website to authorize BitChord."),
                            isError: error != nil)
                    .padding(.bottom, 14)
                if loading { ProgressView().frame(maxWidth: .infinity) }
            }
            AlertRule()
            AlertAction(label: approvalURL == nil ? L10n.signIn : "Open approval page",
                        emphasised: true, enabled: !loading || approvalURL != nil) {
                if let approvalURL { openURL(approvalURL) } else { start() }
            }
            AlertRule()
            AlertAction(label: L10n.cancel, action: cancel)
        }
        .onDisappear { task?.cancel() }
    }

    private func start() {
        guard !loading else { return }
        loading = true
        error = nil
        let config = LastFMConfiguration.resolved(settings: settings)
        let client = LastFMClient(configuration: config)
        task = Task {
            do {
                let token = try await client.requestToken()
                try Task.checkCancellation()
                guard let url = await client.authorizationURL(for: token) else {
                    throw LastFMError(code: -1, message: "Could not open approval page")
                }
                approvalURL = url
                openURL(url)
                let session = try await client.awaitSession(token: token)
                try Task.checkCancellation()
                // Don't save a session under an account configuration changed during approval.
                guard LastFMConfiguration.resolved(settings: settings) == config else {
                    throw LastFMError(code: -1, message: "Account configuration changed. Sign in again.")
                }
                AccountScrobbling.didSignInToLastfm(session, settings: settings)
                loading = false
                approvalURL = nil
                onDismiss()
            } catch {
                guard !Task.isCancelled else { return }
                self.error = AccountScrobbling.loginErrorMessage(error)
                loading = false
                approvalURL = nil
            }
        }
    }

    private func cancel() {
        task?.cancel()
        onDismiss()
    }
}
