import BitChordCore
import InnerTube
import Integrations
import SwiftUI

/// Sheet for importing a public Spotify playlist into YouTube Music (ports `SpotifyImportAlert.kt`).
struct SpotifyImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var link = ""
    @State private var statusMessage: String?
    @State private var isWorking = false
    @State private var importWritten = false
    @State private var unmatchedCount = 0
    @State private var showingConnectedLibrary = false

    private var service: CollectionsService { CollectionsStore.shared(for: model).service }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L10n.spotifyImportHint, text: $link)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } footer: {
                    Text(L10n.spotifyImportDescription)
                }

                if !settings.spotifySpdcToken.isEmpty {
                    Section {
                        Button {
                            showingConnectedLibrary = true
                        } label: {
                            HStack(spacing: 12) {
                                SpotifyLogo(size: 22)
                                Text(L10n.spotifyLibrarySubtitle)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }

                if let statusMessage {
                    Section {
                        HStack(spacing: 10) {
                            if isWorking { ProgressView() }
                            Text(statusMessage)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        if unmatchedCount > 0 {
                            Text(L10n.spotifyImportUnmatched(unmatchedCount))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle(L10n.spotifyImportTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.cancel) { dismiss() }
                        .disabled(isWorking)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.spotifyImportButton) {
                        Task { await runImport() }
                    }
                    .disabled(isWorking || importWritten || link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationDestination(isPresented: $showingConnectedLibrary) {
                SpotifyLibraryScreen()
            }
        }
        .interactiveDismissDisabled(isWorking)
    }

    @MainActor
    private func runImport() async {
        guard let playlistId = SpotifyPlaylistImporter.parsePlaylistID(from: link) else {
            statusMessage = L10n.spotifyImportInvalid
            return
        }
        let listener = service.listenerKey
        isWorking = true
        unmatchedCount = 0
        statusMessage = L10n.spotifyImportFetching
        do {
            let playlist = try await SpotifyPlaylistImporter.fetchPlaylist(id: playlistId)
            var matchedIds: [String] = []
            var missed = 0
            for (index, track) in playlist.tracks.enumerated() {
                statusMessage = L10n.spotifyImportMatching(index + 1, playlist.tracks.count)
                if let results = try? await model.repository.search(query: track.searchQuery, filter: .songs),
                   let videoId = results.compactMap(\.song).first?.videoId {
                    matchedIds.append(videoId)
                } else {
                    missed += 1
                }
            }
            guard !matchedIds.isEmpty else {
                statusMessage = L10n.spotifyImportNone
                isWorking = false
                return
            }
            let outcome = try await SpotifyImportWriter.write(title: playlist.name, ids: matchedIds,
                                                               service: service, listener: listener)
            importWritten = true
            unmatchedCount = missed
            statusMessage = outcome.complete ? L10n.spotifyImportDone(playlist.name)
                : L10n.spotifyImportPartial(outcome.confirmedCount, outcome.requestedCount)
            await CollectionsStore.shared(for: model).refreshLibrary()
            if missed == 0 && outcome.complete { dismiss() }
        } catch {
            statusMessage = L10n.spotifyImportFailed(error.localizedDescription)
        }
        isWorking = false
    }
}
