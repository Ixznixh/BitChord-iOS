import Integrations
import SwiftUI

/// Native settings for the user's self-hosted Resonance server.
struct ResonanceSettingsScreen: View {
    @State private var connection = ResonanceSettings.shared
    @State private var server = ""
    @State private var username = ""
    @State private var apiKey = ""
    @State private var checking = false
    @State private var error: String?
    @State private var connectionTask: Task<Void, Never>?

    var body: some View {
        Form {
            if let account = connection.account {
                Section {
                    LabeledContent(ResonanceText.server, value: account.server.absoluteString)
                    LabeledContent(L10n.username, value: account.username)
                    Toggle(ResonanceText.enabled, isOn: Binding(get: { connection.enabled }, set: { value in
                        update { try connection.update(enabled: value) }
                    }))
                    Toggle(L10n.nowPlaying, isOn: Binding(get: { connection.nowPlaying }, set: { value in
                        update { try connection.update(nowPlaying: value) }
                    }))
                    Toggle(ResonanceText.primaryArtist, isOn: Binding(get: { connection.primaryArtistOnly }, set: { value in
                        update { try connection.update(primaryArtistOnly: value) }
                    }))
                    VStack(alignment: .leading) {
                        LabeledContent(ResonanceText.threshold, value: "\(connection.threshold)%")
                        Slider(value: Binding(get: { Double(connection.threshold) }, set: { value in
                            update { try connection.update(threshold: Int(value.rounded())) }
                        }), in: 10...100, step: 10)
                    }
                } footer: { Text(ResonanceText.thresholdDetail) }
                Section {
                    Button(L10n.disconnect, role: .destructive) {
                        update { try connection.disconnect() }
                        apiKey = ""
                    }
                }
            } else {
                Section {
                    TextField("https://", text: $server)
                        .keyboardType(.URL).textContentType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityLabel(ResonanceText.server)
                    TextField(L10n.username, text: $username)
                        .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField(ResonanceText.apiKey, text: $apiKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button {
                        connect()
                    } label: {
                        HStack {
                            Text(L10n.signIn)
                            Spacer()
                            if checking { ProgressView() }
                        }
                    }
                } footer: { Text(ResonanceText.loginDetail) }
                .disabled(checking)
            }
            if let error {
                Section { Text(error).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Resonance")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            connectionTask?.cancel()
            checking = false
            apiKey = ""
        }
    }

    private func update(_ action: () throws -> Void) {
        do { try action(); error = nil }
        catch { self.error = L10n.somethingWentWrong }
    }

    private func connect() {
        guard !checking else { return }
        guard let account = ResonanceAccount(server: server, username: username, apiKey: apiKey) else {
            error = ResonanceText.invalidAddress
            return
        }
        checking = true
        error = nil
        connectionTask = Task {
            let verified = await ResonanceClient().check(account)
            guard !Task.isCancelled else { return }
            checking = false
            if verified {
                update { try connection.connect(account) }
                if connection.account != nil { apiKey = "" }
            } else {
                error = ResonanceText.invalid
            }
        }
    }
}

/// Server-specific labels from the v1.11 resources, with explicit English fallbacks.
enum ResonanceText {
    static func tr(_ key: String, _ fallback: String) -> String {
        LanguageBundle.current.localizedString(forKey: key, value: fallback, table: "Resonance")
    }

    static var server: String { tr("resonance_server", "Server") }
    static var apiKey: String { tr("resonance_api_key", "API key") }
    static var threshold: String { tr("resonance_threshold", "Scrobble threshold") }
    static var thresholdDetail: String { tr("resonance_threshold_subtitle", "Scrobble once this much of the track has played") }
    static var invalid: String { tr("resonance_invalid", "Server, username or API key could not be verified.") }
    static var invalidAddress: String { tr("resonance_ios_https", "Enter a valid HTTPS server, username and API key.") }
    static var loginDetail: String { tr("resonance_ios_login", "Create an API key on your own HTTPS Resonance server. Connecting sends your listening history to that server.") }
    static var enabled: String { tr("resonance_ios_enabled", "Scrobble tracks") }
    static var primaryArtist: String { tr("resonance_ios_primary", "Primary artist only") }
}
