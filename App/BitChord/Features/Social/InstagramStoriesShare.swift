import BitChordCore
import Foundation
import UIKit

/// Canonical track links attached to Story shares and system Share Sheets.
enum ShareDeepLink {
    static func url(for song: Song) -> URL? {
        if song.localUri == nil, !song.videoId.contains(":"), !song.videoId.isEmpty {
            var components = URLComponents(string: "https://music.youtube.com/watch")
            components?.queryItems = [URLQueryItem(name: "v", value: song.videoId)]
            return components?.url
        }
        var components = URLComponents()
        components.scheme = "bitchord"
        components.host = "play"
        components.queryItems = [URLQueryItem(name: "v", value: song.videoId)]
        return components.url
    }
}

enum InstagramAppStatus: Equatable, Sendable {
    case installed
    case notInstalled
}

enum InstagramStoriesReadiness: Equatable, Sendable {
    case ready
    case missingAppID
    case notInstalled
}

struct InstagramStoriesConfiguration: Equatable, Sendable {
    let appID: String?

    var isConfigured: Bool {
        guard let appID else { return false }
        return !appID.isEmpty
    }

    static func resolved(bundle: Bundle = .main, appIDOverride: String? = nil) -> InstagramStoriesConfiguration {
        let raw = appIDOverride ?? (bundle.object(forInfoDictionaryKey: "FacebookAppID") as? String)
        return InstagramStoriesConfiguration(appID: sanitize(raw))
    }

    private static func sanitize(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              !trimmed.hasPrefix("$("),
              !trimmed.hasPrefix("[") else {
            return nil
        }
        return trimmed
    }
}

enum InstagramStoriesError: LocalizedError, Equatable, Sendable {
    case instagramNotInstalled
    case missingAppID
    case unreadableMedia
    case mediaExceedsLimit(maxBytes: Int)
    case invalidDeepLink
    case handoffRejected

    var errorDescription: String? {
        switch self {
        case .instagramNotInstalled:
            return "Instagram is not installed."
        case .missingAppID:
            return "Meta FacebookAppID is not configured."
        case .unreadableMedia:
            return "Could not prepare media for Instagram Stories."
        case .mediaExceedsLimit(let maxBytes):
            return "Media exceeds Instagram Stories' \(maxBytes / (1024 * 1024)) MB limit."
        case .invalidDeepLink:
            return "Invalid Instagram Stories URL."
        case .handoffRejected:
            return "Instagram rejected or cancelled the handoff."
        }
    }
}

enum InstagramStoriesDispatchResult: Equatable, Sendable {
    case openedInstagramStories
    case failed(InstagramStoriesError)
}

enum InstagramStoriesPayloadMedia: Sendable {
    case image(Data)
    case video(Data)
}

enum InstagramStoriesKeys {
    static let backgroundImage = "com.instagram.sharedSticker.backgroundImage"
    static let backgroundVideo = "com.instagram.sharedSticker.backgroundVideo"
    static let contentURL = "com.instagram.sharedSticker.contentURL"
    static let backgroundTopColor = "com.instagram.sharedSticker.backgroundTopColor"
    static let backgroundBottomColor = "com.instagram.sharedSticker.backgroundBottomColor"
}

/// Official Meta Instagram Stories sharing dispatcher (`instagram-stories://share?source_application=...`).
@MainActor
enum InstagramStoriesSharer {
    static let schemeURL = URL(string: "instagram-stories://share")!
    /// Meta documented 50 MB cap for background story video payloads.
    static let maxVideoBytes = 50 * 1024 * 1024
    static let pasteboardLifetimeSeconds: TimeInterval = 5 * 60

    static func appStatus(canOpenURL: ((URL) -> Bool)? = nil) -> InstagramAppStatus {
        let check = canOpenURL ?? { UIApplication.shared.canOpenURL($0) }
        return check(schemeURL) ? .installed : .notInstalled
    }

    static func readiness(
        configuration: InstagramStoriesConfiguration = .resolved(),
        canOpenURL: ((URL) -> Bool)? = nil
    ) -> InstagramStoriesReadiness {
        guard appStatus(canOpenURL: canOpenURL) == .installed else {
            return .notInstalled
        }
        return configuration.isConfigured ? .ready : .missingAppID
    }

    static func prepareRequest(
        media: InstagramStoriesPayloadMedia,
        contentURL: URL?,
        topColorHex: String? = nil,
        bottomColorHex: String? = nil,
        configuration: InstagramStoriesConfiguration = .resolved(),
        now: Date = Date(),
        pasteboard: any SnapchatPasteboardWriting = SystemSnapchatPasteboardWriter()
    ) throws -> (pasteboardPayload: [String: Any], destinationURL: URL) {
        guard let appID = configuration.appID, !appID.isEmpty else {
            throw InstagramStoriesError.missingAppID
        }
        var payload: [String: Any] = [:]
        switch media {
        case .image(let data):
            guard !data.isEmpty else { throw InstagramStoriesError.unreadableMedia }
            payload[InstagramStoriesKeys.backgroundImage] = data
        case .video(let data):
            guard !data.isEmpty else { throw InstagramStoriesError.unreadableMedia }
            guard data.count <= maxVideoBytes else {
                throw InstagramStoriesError.mediaExceedsLimit(maxBytes: maxVideoBytes)
            }
            payload[InstagramStoriesKeys.backgroundVideo] = data
        }
        if let contentURL {
            payload[InstagramStoriesKeys.contentURL] = contentURL.absoluteString
        }
        if let topColorHex {
            payload[InstagramStoriesKeys.backgroundTopColor] = topColorHex
        }
        if let bottomColorHex {
            payload[InstagramStoriesKeys.backgroundBottomColor] = bottomColorHex
        }

        let expiration = now.addingTimeInterval(pasteboardLifetimeSeconds)
        _ = pasteboard.setItems([payload], expirationDate: expiration)

        guard var components = URLComponents(string: schemeURL.absoluteString) else {
            throw InstagramStoriesError.invalidDeepLink
        }
        components.queryItems = [URLQueryItem(name: "source_application", value: appID)]
        guard let destination = components.url else {
            throw InstagramStoriesError.invalidDeepLink
        }
        return (payload, destination)
    }

    static func share(
        media: InstagramStoriesPayloadMedia,
        contentURL: URL?,
        topColorHex: String? = nil,
        bottomColorHex: String? = nil,
        configuration: InstagramStoriesConfiguration = .resolved(),
        canOpenURL: ((URL) -> Bool)? = nil,
        openURL: ((URL) async -> Bool)? = nil,
        pasteboard: any SnapchatPasteboardWriting = SystemSnapchatPasteboardWriter()
    ) async -> InstagramStoriesDispatchResult {
        let canOpen = canOpenURL ?? { UIApplication.shared.canOpenURL($0) }
        guard canOpen(schemeURL) else {
            return .failed(.instagramNotInstalled)
        }
        let prepared: (pasteboardPayload: [String: Any], destinationURL: URL)
        do {
            prepared = try prepareRequest(
                media: media,
                contentURL: contentURL,
                topColorHex: topColorHex,
                bottomColorHex: bottomColorHex,
                configuration: configuration,
                pasteboard: pasteboard
            )
        } catch let error as InstagramStoriesError {
            return .failed(error)
        } catch {
            return .failed(.unreadableMedia)
        }

        let opener = openURL ?? { url in
            await withCheckedContinuation { continuation in
                UIApplication.shared.open(url, options: [:]) { success in
                    continuation.resume(returning: success)
                }
            }
        }
        let opened = await opener(prepared.destinationURL)
        return opened ? .openedInstagramStories : .failed(.handoffRejected)
    }
}
