import BitChordCore
import InnerTube
import Integrations
import SwiftUI

/// Connected Spotify account's playlists (ports `SpotifyLibraryScreen.kt`).
struct SpotifyLibraryScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    @State private var playlists: [SpotifyLibraryPlaylist] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showingLogin = false
    @State private var showingTokenSetup = false
    @State private var selectedPlaylist: SpotifyLibraryPlaylist?

    var body: some View {
        List {
            Section {
                EmptyView()
            } header: {
                HStack(spacing: 12) {
                    SpotifyLogo(size: 34)
                    Text(L10n.spotify)
                        .font(AppTheme.Typeface.display)
                        .foregroundStyle(Color(.label))
                }
                .textCase(nil)
                .accessibilityAddTraits(.isHeader)
                .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 14, trailing: 4))
            }

            if settings.spotifySpdcToken.isEmpty {
                disconnectedSection
            } else if isLoading && playlists.isEmpty {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(L10n.spotifyLibrarySubtitle)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
            } else if let errorMessage, playlists.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button(L10n.retry) {
                            Task { await loadPlaylists() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(.vertical, 6)
                }
            } else if playlists.isEmpty {
                Section {
                    Text(L10n.spotifyEmptyPlaylists)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section(L10n.spotifyLibrarySubtitle) {
                    ForEach(playlists) { playlist in
                        Button {
                            selectedPlaylist = playlist
                        } label: {
                            SpotifyPlaylistRow(playlist: playlist)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .settingsGroupList()
        .contentMargins(.bottom, 24, for: .scrollContent)
        .navigationTitle(L10n.spotify)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !settings.spotifySpdcToken.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.disconnect, role: .destructive) {
                        Task { await disconnect() }
                    }
                }
            }
        }
        .task(id: settings.spotifySpdcToken) {
            await loadPlaylists()
        }
        .refreshable {
            await loadPlaylists()
        }
        .sheet(isPresented: $showingLogin) {
            SpotifyLoginSheet()
        }
        .sheet(isPresented: $showingTokenSetup) {
            NavigationStack {
                SpotifyCanvasSetupScreen()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(L10n.done) { showingTokenSetup = false }
                        }
                    }
            }
        }
        .sheet(item: $selectedPlaylist) { playlist in
            SpotifyPlaylistDetailSheet(playlist: playlist)
        }
    }

    @ViewBuilder
    private var disconnectedSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                Text(L10n.spotifyConnectSubtitle)
                    .font(.body)
                    .foregroundStyle(.secondary)
                Button {
                    showingLogin = true
                } label: {
                    Text(L10n.spotifySignIn)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(SpotifyLogo.brandGreen)
                .foregroundStyle(.black)

                Button {
                    showingTokenSetup = true
                } label: {
                    Text(L10n.spotifyUseSpdcToken)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .padding(.vertical, 6)
        }
    }

    @MainActor
    private func loadPlaylists() async {
        guard !settings.spotifySpdcToken.isEmpty else {
            playlists = []
            errorMessage = nil
            return
        }
        isLoading = true
        errorMessage = nil
        do {
            playlists = try await model.spotifyLibrary.playlists()
        } catch {
            if !Task.isCancelled {
                errorMessage = error.localizedDescription
            }
        }
        isLoading = false
    }

    @MainActor
    private func disconnect() async {
        await SpotifySessionCleaner.clearWebSession()
        settings.spotifySpdcToken = ""
        playlists = []
        errorMessage = nil
    }
}

private struct SpotifyPlaylistRow: View {
    let playlist: SpotifyLibraryPlaylist

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let urlString = playlist.imageUrl, let url = URL(string: urlString) {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color(.secondarySystemFill)
                    }
                } else {
                    ZStack {
                        Color(.secondarySystemFill)
                        SpotifyLogo(size: 22)
                    }
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let owner = playlist.owner, !owner.isEmpty {
                    Text(owner)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }
}

/// Shows tracks in a connected Spotify playlist and imports them into YouTube Music.
struct SpotifyPlaylistDetailSheet: View {
    let playlist: SpotifyLibraryPlaylist

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var tracks: [SpotifyLibraryTrack] = []
    @State private var isLoadingTracks = true
    @State private var tracksLoaded = false
    @State private var isImporting = false
    @State private var isWriting = false
    @State private var importWritten = false
    @State private var statusMessage: String?
    @State private var unmatchedCount = 0
    @State private var importTask: Task<Void, Never>?

    private var service: CollectionsService { CollectionsStore.shared(for: model).service }

    var body: some View {
        NavigationStack {
            List {
                if let statusMessage {
                    Section {
                        HStack(spacing: 10) {
                            if isImporting { ProgressView() }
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

                if isLoadingTracks && tracks.isEmpty {
                    Section {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text(L10n.spotifyImportFetching)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if tracks.isEmpty {
                    Section {
                        Text(L10n.spotifyEmptyTracks)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        ForEach(tracks) { track in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title)
                                    .font(.body)
                                    .lineLimit(1)
                                if !track.artist.isEmpty {
                                    Text(track.artist)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(playlist.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.cancel) {
                        importTask?.cancel()
                        dismiss()
                    }
                    .disabled(isWriting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.spotifyImportButton) {
                        importTask = Task { await runImport() }
                    }
                    .disabled(isImporting || !tracksLoaded || importWritten || tracks.isEmpty)
                }
            }
            .task {
                await loadTracks()
            }
        }
        .interactiveDismissDisabled(isWriting)
    }

    @MainActor
    private func loadTracks() async {
        isLoadingTracks = true
        tracksLoaded = false
        do {
            tracks = try await model.spotifyLibrary.tracks(playlistId: playlist.id) { partial in
                await MainActor.run { self.tracks = partial }
            }
            tracksLoaded = !Task.isCancelled
        } catch {
            if !Task.isCancelled {
                statusMessage = error.localizedDescription
            }
        }
        isLoadingTracks = false
    }

    @MainActor
    private func runImport() async {
        let listener = service.listenerKey
        isImporting = true
        unmatchedCount = 0
        var seenVideoIds = Set<String>()
        var matchedIds: [String] = []
        var missed = 0

        for (index, track) in tracks.enumerated() {
            if Task.isCancelled {
                isImporting = false
                return
            }
            statusMessage = L10n.spotifyImportMatching(index + 1, tracks.count)
            if let results = try? await model.repository.search(query: track.searchQuery, filter: .songs),
               let videoId = results.compactMap(\.song).first?.videoId {
                if seenVideoIds.insert(videoId).inserted {
                    matchedIds.append(videoId)
                }
            } else {
                missed += 1
            }
        }

        guard !matchedIds.isEmpty else {
            statusMessage = L10n.spotifyImportNone
            isImporting = false
            return
        }

        isWriting = true
        defer { isWriting = false }
        do {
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
        isImporting = false
    }
}
