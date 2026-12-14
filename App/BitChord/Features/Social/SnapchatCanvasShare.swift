import AVFoundation
import BitChordCore
import Canvas
import CoreGraphics
import CoreImage
import CoreMedia
import CoreText
import CoreVideo
import Downloads
import ImageIO
import Observation
import Photos
import SwiftUI
import Theming
import UIKit

// MARK: - Snapchat Brand & Availability

/// Ghost silhouette matching Snapchat's mark for row badges and share headers.
struct SnapchatGhostShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var path = Path()
        path.move(to: CGPoint(x: w * 0.50, y: h * 0.14))
        path.addCurve(
            to: CGPoint(x: w * 0.75, y: h * 0.39),
            control1: CGPoint(x: w * 0.67, y: h * 0.14),
            control2: CGPoint(x: w * 0.75, y: h * 0.25)
        )
        path.addLine(to: CGPoint(x: w * 0.75, y: h * 0.50))
        path.addQuadCurve(
            to: CGPoint(x: w * 0.84, y: h * 0.54),
            control: CGPoint(x: w * 0.81, y: h * 0.49)
        )
        path.addQuadCurve(
            to: CGPoint(x: w * 0.76, y: h * 0.61),
            control: CGPoint(x: w * 0.84, y: h * 0.59)
        )
        path.addCurve(
            to: CGPoint(x: w * 0.88, y: h * 0.75),
            control1: CGPoint(x: w * 0.76, y: h * 0.68),
            control2: CGPoint(x: w * 0.84, y: h * 0.72)
        )
        path.addQuadCurve(
            to: CGPoint(x: w * 0.70, y: h * 0.80),
            control: CGPoint(x: w * 0.80, y: h * 0.79)
        )
        path.addQuadCurve(
            to: CGPoint(x: w * 0.50, y: h * 0.86),
            control: CGPoint(x: w * 0.61, y: h * 0.86)
        )
        path.addQuadCurve(
            to: CGPoint(x: w * 0.30, y: h * 0.80),
            control: CGPoint(x: w * 0.39, y: h * 0.86)
        )
        path.addQuadCurve(
            to: CGPoint(x: w * 0.12, y: h * 0.75),
            control: CGPoint(x: w * 0.20, y: h * 0.79)
        )
        path.addCurve(
            to: CGPoint(x: w * 0.24, y: h * 0.61),
            control1: CGPoint(x: w * 0.16, y: h * 0.72),
            control2: CGPoint(x: w * 0.24, y: h * 0.68)
        )
        path.addQuadCurve(
            to: CGPoint(x: w * 0.16, y: h * 0.54),
            control: CGPoint(x: w * 0.16, y: h * 0.59)
        )
        path.addQuadCurve(
            to: CGPoint(x: w * 0.25, y: h * 0.50),
            control: CGPoint(x: w * 0.19, y: h * 0.49)
        )
        path.addLine(to: CGPoint(x: w * 0.25, y: h * 0.39))
        path.addCurve(
            to: CGPoint(x: w * 0.50, y: h * 0.14),
            control1: CGPoint(x: w * 0.25, y: h * 0.25),
            control2: CGPoint(x: w * 0.33, y: h * 0.14)
        )
        path.closeSubpath()
        return path
    }
}

/// Signature Snapchat yellow rounded tile with crisp white/black outlined ghost.
struct SnapchatLogoMark: View {
    var size: CGFloat = 22

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .fill(Color(red: 1.0, green: 252.0 / 255.0, blue: 0.0))
            SnapchatGhostShape()
                .fill(Color.white)
                .padding(size * 0.08)
            SnapchatGhostShape()
                .stroke(Color.black, style: StrokeStyle(lineWidth: max(1.2, size * 0.075), lineJoin: .round))
                .padding(size * 0.08)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

enum SnapchatAppStatus: Equatable, Sendable {
    case installed
    case notInstalled
}

enum SnapchatCreativeKitReadiness: Equatable, Sendable {
    case ready
    case missingClientID
    case notInstalled
}

struct SnapchatCreativeKitConfiguration: Equatable, Sendable {
    let clientID: String?
    let appDisplayName: String

    var isConfigured: Bool {
        guard let clientID else { return false }
        return !clientID.isEmpty
    }

    static func resolved(bundle: Bundle = .main, clientIDOverride: String? = nil) -> SnapchatCreativeKitConfiguration {
        let rawClientID = clientIDOverride ?? (bundle.object(forInfoDictionaryKey: "SCSDKClientId") as? String)
        let sanitizedClientID = sanitizeClientID(rawClientID)
        let displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? "BitChord"
        return SnapchatCreativeKitConfiguration(clientID: sanitizedClientID, appDisplayName: displayName)
    }

    private static func sanitizeClientID(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              !trimmed.hasPrefix("$("),
              !trimmed.hasPrefix("[") else {
            return nil
        }
        return trimmed
    }
}

@MainActor
enum SnapchatAvailability {
    static let schemeURL = URL(string: "snapchat://")!
    static let creativeKitPreviewBaseURL = URL(string: "snapchat://creativekit/preview/1")!
    static let creativeKitCameraBaseURL = URL(string: "snapchat://creativekit/camera/1")!

    /// Checks `LSApplicationQueriesSchemes` (`snapchat`).
    static func currentStatus(canOpenURL: ((URL) -> Bool)? = nil) -> SnapchatAppStatus {
        let check = canOpenURL ?? { UIApplication.shared.canOpenURL($0) }
        return check(schemeURL) ? .installed : .notInstalled
    }

    /// Evaluates whether native Creative Kit Lite handoff can run without fabricating credentials.
    static func creativeKitReadiness(
        configuration: SnapchatCreativeKitConfiguration = .resolved(),
        canOpenURL: ((URL) -> Bool)? = nil
    ) -> SnapchatCreativeKitReadiness {
        guard currentStatus(canOpenURL: canOpenURL) == .installed else {
            return .notInstalled
        }
        return configuration.isConfigured ? .ready : .missingClientID
    }
}

/// Official Snapchat Creative Kit Lite keys documented at `github.com/Snapchat/creative-kit`.
enum SnapchatCreativeKitKeys {
    static let clientID = "com.snapchat.creativekit.clientID"
    static let backgroundImage = "com.snapchat.creativekit.backgroundImage"
    static let backgroundVideo = "com.snapchat.creativekit.backgroundVideo"
    static let stickerImage = "com.snapchat.creativekit.stickerImage"
    static let payloadMetadata = "com.snapchat.creativekit.payloadMetadata"
    static let appName = "com.snapchat.creativekit.appName"
    static let captionText = "com.snapchat.creativekit.captionText"
}

enum SnapchatShareDestination: String, Sendable {
    case preview = "snapchat://creativekit/preview/1"
    case camera = "snapchat://creativekit/camera/1"
}

enum SnapchatNativeShareError: LocalizedError, Equatable, Sendable {
    case snapchatNotInstalled
    case missingClientID
    case unreadableArtifact
    case mediaExceedsLimit(maxBytes: Int)
    case invalidDeepLink
    case handoffRejected

    var errorDescription: String? {
        switch self {
        case .snapchatNotInstalled:
            return "Snapchat is not installed."
        case .missingClientID:
            return "Snap Kit Client ID (SCSDKClientId) is not configured."
        case .unreadableArtifact:
            return "Could not read exported Canvas media."
        case .mediaExceedsLimit(let maxBytes):
            return "Exported Canvas media exceeds Snapchat's \(maxBytes / (1024 * 1024)) MB limit."
        case .invalidDeepLink:
            return "Invalid Snapchat Creative Kit URL."
        case .handoffRejected:
            return "Snapchat rejected or cancelled the handoff."
        }
    }
}

enum SnapchatShareDispatchResult: Equatable, Sendable {
    case openedSnapchatPreview
    case failed(SnapchatNativeShareError)
}

protocol SnapchatPasteboardWriting {
    func setItems(_ items: [[String: Any]], expirationDate: Date) -> Int
}

struct SystemSnapchatPasteboardWriter: SnapchatPasteboardWriting {
    func setItems(_ items: [[String: Any]], expirationDate: Date) -> Int {
        UIPasteboard.general.setItems(items, options: [.expirationDate: expirationDate])
        return UIPasteboard.general.changeCount
    }
}

struct SnapchatCreativeKitRequest {
    let pasteboardPayload: [String: Any]
    let expirationDate: Date
    let destinationURL: URL
}

/// Official code-only Creative Kit Lite dispatcher (`UIPasteboard` + `snapchat://creativekit/preview/1`).
@MainActor
enum SnapchatCreativeKitSharer {
    /// Creative Kit documented 300 MB media payload cap.
    static let maxMediaBytes = 300 * 1024 * 1024
    static let maxCaptionLength = 250
    static let pasteboardLifetimeSeconds: TimeInterval = 5 * 60

    static func buildCaption(title: String, artist: String) -> String {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw: String
        if !trimmedTitle.isEmpty, !trimmedArtist.isEmpty {
            raw = "\(trimmedTitle) — \(trimmedArtist)"
        } else if !trimmedTitle.isEmpty {
            raw = trimmedTitle
        } else {
            raw = "BitChord"
        }
        return String(raw.prefix(maxCaptionLength))
    }

    static func prepareRequest(
        artifact: SnapchatShareArtifact,
        caption: String?,
        configuration: SnapchatCreativeKitConfiguration = .resolved(),
        destination: SnapchatShareDestination = .preview,
        now: Date = Date(),
        pasteboard: any SnapchatPasteboardWriting = SystemSnapchatPasteboardWriter()
    ) throws -> SnapchatCreativeKitRequest {
        guard let clientID = configuration.clientID, !clientID.isEmpty else {
            throw SnapchatNativeShareError.missingClientID
        }
        guard let mediaData = try? Data(contentsOf: artifact.fileURL, options: .uncached),
              !mediaData.isEmpty else {
            throw SnapchatNativeShareError.unreadableArtifact
        }
        guard mediaData.count <= maxMediaBytes else {
            throw SnapchatNativeShareError.mediaExceedsLimit(maxBytes: maxMediaBytes)
        }

        var payload: [String: Any] = [
            SnapchatCreativeKitKeys.clientID: clientID,
            SnapchatCreativeKitKeys.appName: configuration.appDisplayName,
        ]
        if artifact.isAnimatedCanvas {
            payload[SnapchatCreativeKitKeys.backgroundVideo] = mediaData
        } else {
            payload[SnapchatCreativeKitKeys.backgroundImage] = mediaData
        }
        if let caption {
            let trimmed = String(caption.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxCaptionLength))
            if !trimmed.isEmpty {
                payload[SnapchatCreativeKitKeys.captionText] = trimmed
            }
        }

        let expiration = now.addingTimeInterval(pasteboardLifetimeSeconds)
        let changeCount = pasteboard.setItems([payload], expirationDate: expiration)

        guard var components = URLComponents(string: destination.rawValue) else {
            throw SnapchatNativeShareError.invalidDeepLink
        }
        components.queryItems = [
            URLQueryItem(name: "checkcount", value: String(changeCount)),
            URLQueryItem(name: "clientId", value: clientID),
            URLQueryItem(name: "appDisplayName", value: configuration.appDisplayName),
        ]
        guard let finalURL = components.url else {
            throw SnapchatNativeShareError.invalidDeepLink
        }
        return SnapchatCreativeKitRequest(
            pasteboardPayload: payload,
            expirationDate: expiration,
            destinationURL: finalURL
        )
    }

    static func share(
        artifact: SnapchatShareArtifact,
        caption: String?,
        configuration: SnapchatCreativeKitConfiguration = .resolved(),
        destination: SnapchatShareDestination = .preview,
        canOpenURL: ((URL) -> Bool)? = nil,
        openURL: ((URL) async -> Bool)? = nil,
        pasteboard: any SnapchatPasteboardWriting = SystemSnapchatPasteboardWriter()
    ) async -> SnapchatShareDispatchResult {
        let canOpen = canOpenURL ?? { UIApplication.shared.canOpenURL($0) }
        guard let baseURL = URL(string: destination.rawValue),
              canOpen(SnapchatAvailability.schemeURL),
              canOpen(baseURL) else {
            return .failed(.snapchatNotInstalled)
        }

        let request: SnapchatCreativeKitRequest
        do {
            request = try prepareRequest(
                artifact: artifact,
                caption: caption,
                configuration: configuration,
                destination: destination,
                pasteboard: pasteboard
            )
        } catch let error as SnapchatNativeShareError {
            return .failed(error)
        } catch {
            return .failed(.unreadableArtifact)
        }

        let opener = openURL ?? { url in
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                UIApplication.shared.open(url, options: [:]) { success in
                    continuation.resume(returning: success)
                }
            }
        }
        let opened = await opener(request.destinationURL)
        return opened ? .openedSnapchatPreview : .failed(.handoffRejected)
    }
}

/// Custom action row matching ``SheetActionRowLabel`` geometry with ``SnapchatLogoMark``.
struct SnapchatShareRow: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 18) {
                SnapchatLogoMark(size: 22)
                    .frame(width: 24)
                Text(label)
                    .font(CollectionsType.body)
                    .foregroundStyle(Color.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(SheetRowButtonStyle())
        .accessibilityIdentifier("songActions.snapchat")
    }
}

// MARK: - Audio Export Policy & 9:16 Composition

enum SnapchatAudioExportRestrictionReason: Equatable, Sendable {
    case streamingSourceNotExportable
    case drmProtected
    case unreadableOrMissingAudio
}

enum SnapchatAudioExportAuthorization: Equatable, Sendable {
    case permitted(audioURL: URL, startTimeSeconds: Double)
    case restricted(SnapchatAudioExportRestrictionReason)
}

struct SnapchatAudioSource: Equatable, Sendable {
    let url: URL
    let startTimeSeconds: Double
    let exportPermitted: Bool

    init(url: URL, startTimeSeconds: Double = 0, exportPermitted: Bool) {
        self.url = url
        self.startTimeSeconds = startTimeSeconds
        self.exportPermitted = exportPermitted
    }
}

enum SnapchatCanvasAudioStatus: Equatable, Sendable {
    case includedAAC(durationSeconds: Double)
    case silentFallback(SnapchatAudioExportRestrictionReason)
    case staticCard
}

/// Evaluates whether a track's audio source explicitly permits export & redistribution
/// without capturing system audio, bypassing DRM, or extracting restricted streams.
enum SnapchatAudioExportPolicy {
    @MainActor
    static func evaluate(
        song: Song,
        localOrigin: LocalTrackOrigin?,
        preferredStartSeconds: Double = 0,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    ) -> SnapchatAudioExportAuthorization {
        let isUserImported = localOrigin == .imported || (localOrigin == nil && LocalMusicImporter.isImportedID(song.videoId))
        guard isUserImported else {
            return .restricted(.streamingSourceNotExportable)
        }
        guard let localURL = PlaybackSourceFactory.localFileURL(of: song), fileExists(localURL) else {
            return .restricted(.unreadableOrMissingAudio)
        }
        return .permitted(audioURL: localURL, startTimeSeconds: max(0, preferredStartSeconds))
    }
}

struct SnapchatShareArtifact: Sendable {
    let fileURL: URL
    let previewImage: UIImage
    let isAnimatedCanvas: Bool
    let durationSeconds: Double?
    let audioStatus: SnapchatCanvasAudioStatus

    var hasAudioTrack: Bool {
        if case .includedAAC = audioStatus { return true }
        return false
    }
}

enum SnapchatCanvasExportError: Error, Equatable {
    case unreadableVideoTrack
    case unreadableAudioTrack
    case drmProtected
    case writerFailed
    case pixelBufferUnavailable
    case encodingFailed
    case audioCompositionFailed
}

/// Exports 1080 × 1920 (9:16) Spotify-style song cards and muted looping Canvas MP4 clips.
enum SnapchatCanvasExporter {
    static let targetSize = CGSize(width: 1080, height: 1920)
    static let defaultMaxDurationSeconds: Double = 8.0
    static let defaultFPS: Int32 = 30

    private nonisolated static func makeColorSpace() -> CGColorSpace {
        CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    }

    /// Removes any temporary `.mp4` or `.png` file created by this exporter.
    nonisolated static func cleanup(url: URL?) {
        guard let url, url.isFileURL else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Renders a static 1080 × 1920 adaptive-gradient song card for tracks without animated Canvas.
    nonisolated static func renderStaticCard(
        title: String,
        artist: String,
        artwork: UIImage?,
        colors: WidgetPaletteColors,
        size: CGSize = targetSize
    ) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        return renderer.image { context in
            let cg = context.cgContext
            let rect = CGRect(origin: .zero, size: size)
            let sRGBSpace = makeColorSpace()

            let topColor = UIColor(
                red: colors.primaryRed,
                green: colors.primaryGreen,
                blue: colors.primaryBlue,
                alpha: 1.0
            ).cgColor
            let midColor = UIColor(
                red: colors.secondaryRed * 0.85,
                green: colors.secondaryGreen * 0.85,
                blue: colors.secondaryBlue * 0.85,
                alpha: 1.0
            ).cgColor
            let bottomColor = UIColor(red: 0.04, green: 0.04, blue: 0.05, alpha: 1.0).cgColor

            if let gradient = CGGradient(
                colorsSpace: sRGBSpace,
                colors: [topColor, midColor, bottomColor] as CFArray,
                locations: [0.0, 0.55, 1.0]
            ) {
                cg.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: size.width * 0.2, y: size.height),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            } else {
                UIColor(red: 0.09, green: 0.09, blue: 0.11, alpha: 1.0).setFill()
                cg.fill(rect)
            }

            // Artwork hero card inside top/bottom Snapchat safe margins (top ~240, bottom ~280 at 1080×1920).
            let scaleX = size.width / targetSize.width
            let artSize = 680 * scaleX
            let artOriginX = (size.width - artSize) / 2.0
            let artOriginY = size.height * 0.225
            let artRect = CGRect(x: artOriginX, y: artOriginY, width: artSize, height: artSize)
            let cornerRadius = 36 * scaleX

            cg.saveGState()
            cg.setShadow(
                offset: CGSize(width: 0, height: 26 * scaleX),
                blur: 56 * scaleX,
                color: UIColor.black.withAlphaComponent(0.50).cgColor
            )
            let artPath = UIBezierPath(roundedRect: artRect, cornerRadius: cornerRadius)
            UIColor(white: 0.12, alpha: 1).setFill()
            artPath.fill()
            cg.restoreGState()

            cg.saveGState()
            artPath.addClip()
            if let artwork {
                drawAspectFill(image: artwork, in: artRect)
            } else {
                UIColor(white: 0.15, alpha: 1.0).setFill()
                cg.fill(artRect)
            }
            cg.restoreGState()

            // Crisp border highlight around artwork.
            UIColor.white.withAlphaComponent(0.14).setStroke()
            artPath.lineWidth = max(1, 2 * scaleX)
            artPath.stroke()

            // Track title & artist centered cleanly below the artwork.
            let textWidth = artSize
            let titleTop = artRect.maxY + 48 * scaleX
            let titleFont = UIFont.systemFont(ofSize: 52 * scaleX, weight: .bold)
            let artistFont = UIFont.systemFont(ofSize: 36 * scaleX, weight: .medium)

            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .left
            paragraph.lineBreakMode = .byTruncatingTail

            let displayTitle = title.isEmpty ? "BitChord" : title
            let titleRect = CGRect(x: artOriginX, y: titleTop, width: textWidth, height: 136 * scaleX)
            (displayTitle as NSString).draw(
                with: titleRect,
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                attributes: [
                    .font: titleFont,
                    .foregroundColor: UIColor.white,
                    .paragraphStyle: paragraph,
                ],
                context: nil
            )

            if !artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let artistRect = CGRect(x: artOriginX, y: titleTop + 140 * scaleX, width: textWidth, height: 52 * scaleX)
                (artist as NSString).draw(
                    with: artistRect,
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                    attributes: [
                        .font: artistFont,
                        .foregroundColor: UIColor.white.withAlphaComponent(0.80),
                        .paragraphStyle: paragraph,
                    ],
                    context: nil
                )
            }

            // Subtle BitChord branding badge inside safe bottom zone (clear of Story reply UI).
            drawBrandingPill(
                in: cg,
                centerX: size.width / 2.0,
                bottomY: size.height - 290 * scaleX,
                scale: scaleX
            )
        }
    }

    /// Exports a static card to a temporary PNG file and returns a ``SnapchatShareArtifact``.
    nonisolated static func exportStaticArtifact(
        title: String,
        artist: String,
        artwork: UIImage?,
        colors: WidgetPaletteColors,
        size: CGSize = targetSize
    ) throws -> SnapchatShareArtifact {
        let card = renderStaticCard(title: title, artist: artist, artwork: artwork, colors: colors, size: size)
        guard let data = card.pngData() else {
            throw SnapchatCanvasExportError.encodingFailed
        }
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("bitchord-snapchat-\(UUID().uuidString)")
            .appendingPathExtension("png")
        try data.write(to: outputURL, options: .atomic)
        return SnapchatShareArtifact(
            fileURL: outputURL,
            previewImage: card,
            isAnimatedCanvas: false,
            durationSeconds: nil,
            audioStatus: .staticCard
        )
    }

    /// Composites a portrait 9:16 H.264 `.mp4` over a local Canvas clip, optionally muxing a
    /// synchronized AAC audio excerpt when the source explicitly permits audio export.
    nonisolated static func exportCanvasVideo(
        clipURL: URL,
        title: String,
        artist: String,
        artwork: UIImage?,
        colors: WidgetPaletteColors,
        audioSource: SnapchatAudioSource? = nil,
        silentFallbackReason: SnapchatAudioExportRestrictionReason = .streamingSourceNotExportable,
        size: CGSize = targetSize,
        maxDurationSeconds: Double = defaultMaxDurationSeconds,
        fps: Int32 = defaultFPS
    ) async throws -> SnapchatShareArtifact {
        try Task.checkCancellation()

        let normalizedSize = CGSize(
            width: max(2, Int(size.width) & ~1),
            height: max(2, Int(size.height) & ~1)
        )
        let asset = AVURLAsset(url: clipURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let sourceTrack = videoTracks.first else {
            throw SnapchatCanvasExportError.unreadableVideoTrack
        }

        let preferredTransform = try await sourceTrack.load(.preferredTransform)
        let orientation = cgOrientation(from: preferredTransform)
        let rawDuration = try await asset.load(.duration).seconds
        let sourceDuration = rawDuration.isFinite && rawDuration > 0.1 ? rawDuration : maxDurationSeconds
        let targetDuration = maxDurationSeconds > 0 ? maxDurationSeconds : sourceDuration
        let totalFrames = max(1, Int((targetDuration * Double(fps)).rounded()))

        let preparedAudio: PreparedAudioPipeline?
        let audioStatus: SnapchatCanvasAudioStatus
        if let audioSource, audioSource.exportPermitted {
            let pipeline = try await prepareAudioPipeline(
                audioSource: audioSource,
                targetDuration: targetDuration
            )
            preparedAudio = pipeline
            audioStatus = .includedAAC(durationSeconds: pipeline.excerptDuration)
        } else {
            preparedAudio = nil
            audioStatus = .silentFallback(silentFallbackReason)
        }

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("bitchord-snapchat-\(UUID().uuidString)")
            .appendingPathExtension("mp4")

        do {
            let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
            let videoSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: Int(normalizedSize.width),
                AVVideoHeightKey: Int(normalizedSize.height),
            ]
            let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            videoInput.expectsMediaDataInRealTime = false

            let pixelAttrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
                kCVPixelBufferWidthKey as String: Int(normalizedSize.width),
                kCVPixelBufferHeightKey as String: Int(normalizedSize.height),
            ]
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: videoInput,
                sourcePixelBufferAttributes: pixelAttrs
            )
            guard writer.canAdd(videoInput) else {
                throw SnapchatCanvasExportError.writerFailed
            }
            writer.add(videoInput)

            var audioPump: CanvasAudioPump?
            if let preparedAudio {
                let aacSettings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: Double(PreparedAudioPipeline.sampleRate),
                    AVNumberOfChannelsKey: PreparedAudioPipeline.channelCount,
                    AVEncoderBitRateKey: 192_000,
                ]
                let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: aacSettings)
                audioInput.expectsMediaDataInRealTime = false
                guard writer.canAdd(audioInput) else {
                    throw SnapchatCanvasExportError.audioCompositionFailed
                }
                writer.add(audioInput)
                audioPump = CanvasAudioPump(
                    reader: preparedAudio.reader,
                    output: preparedAudio.output,
                    input: audioInput,
                    sampleRate: PreparedAudioPipeline.sampleRate
                )
            }

            guard writer.startWriting() else {
                throw writer.error ?? SnapchatCanvasExportError.writerFailed
            }
            writer.startSession(atSourceTime: .zero)

            let overlayImage = renderVideoOverlay(
                title: title,
                artist: artist,
                artwork: artwork,
                colors: colors,
                size: normalizedSize
            )
            guard let overlayCG = overlayImage.cgImage else {
                throw SnapchatCanvasExportError.encodingFailed
            }

            let videoPump = CanvasVideoPump(
                asset: asset,
                sourceTrack: sourceTrack,
                orientation: orientation,
                sourceDuration: sourceDuration,
                totalFrames: totalFrames,
                fps: fps,
                normalizedSize: normalizedSize,
                overlayCG: overlayCG,
                videoInput: videoInput,
                adaptor: adaptor
            )

            let previewImage: UIImage?
            if let audioPump {
                async let videoResult = videoPump.run(on: DispatchQueue(label: "com.music.bitchord.snapchat.video"))
                async let audioResult: Void = audioPump.run(on: DispatchQueue(label: "com.music.bitchord.snapchat.audio"))
                let (renderedPreview, _) = try await (videoResult, audioResult)
                previewImage = renderedPreview
            } else {
                previewImage = try await videoPump.run(on: DispatchQueue(label: "com.music.bitchord.snapchat.video"))
            }

            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                writer.finishWriting { continuation.resume() }
            }
            if writer.status == .failed, let error = writer.error {
                throw error
            }
            try Task.checkCancellation()

            try await verifyExportedVideo(
                at: outputURL,
                expectedSize: normalizedSize,
                expectsAudio: preparedAudio != nil
            )

            let finalPreview = previewImage ?? renderStaticCard(
                title: title,
                artist: artist,
                artwork: artwork,
                colors: colors,
                size: normalizedSize
            )
            return SnapchatShareArtifact(
                fileURL: outputURL,
                previewImage: finalPreview,
                isAnimatedCanvas: true,
                durationSeconds: targetDuration,
                audioStatus: audioStatus
            )
        } catch {
            preparedAudio?.reader.cancelReading()
            cleanup(url: outputURL)
            throw error
        }
    }

    // MARK: - Audio Composition & Validation

    private struct PreparedAudioPipeline {
        static let sampleRate: Int32 = 44_100
        static let channelCount: Int = 2

        let reader: AVAssetReader
        let output: AVAssetReaderAudioMixOutput
        let excerptDuration: Double
    }

    private nonisolated static func prepareAudioPipeline(
        audioSource: SnapchatAudioSource,
        targetDuration: Double
    ) async throws -> PreparedAudioPipeline {
        let audioAsset = AVURLAsset(url: audioSource.url)
        let isProtected = try await audioAsset.load(.hasProtectedContent)
        guard !isProtected else {
            throw SnapchatCanvasExportError.drmProtected
        }

        let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)
        guard let audioTrack = audioTracks.first else {
            throw SnapchatCanvasExportError.unreadableAudioTrack
        }

        let rawDuration = try await audioAsset.load(.duration).seconds
        guard rawDuration.isFinite, rawDuration > 0.05 else {
            throw SnapchatCanvasExportError.unreadableAudioTrack
        }

        let excerptDuration = min(targetDuration, rawDuration)
        let maxStart = max(0.0, rawDuration - excerptDuration)
        let clampedStart = min(max(0.0, audioSource.startTimeSeconds), maxStart)
        let timescale = PreparedAudioPipeline.sampleRate
        let startTime = CMTime(seconds: clampedStart, preferredTimescale: timescale)
        let durationTime = CMTime(seconds: excerptDuration, preferredTimescale: timescale)
        let timeRange = CMTimeRange(start: startTime, duration: durationTime)

        let reader = try AVAssetReader(asset: audioAsset)
        reader.timeRange = timeRange

        let pcmSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: Double(PreparedAudioPipeline.sampleRate),
            AVNumberOfChannelsKey: PreparedAudioPipeline.channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let output = AVAssetReaderAudioMixOutput(audioTracks: [audioTrack], audioSettings: pcmSettings)
        output.alwaysCopiesSampleData = false

        let mix = AVMutableAudioMix()
        let params = AVMutableAudioMixInputParameters(track: audioTrack)
        if excerptDuration > 0.6 {
            let fadeInEnd = CMTimeAdd(timeRange.start, CMTime(seconds: 0.25, preferredTimescale: timescale))
            params.setVolumeRamp(fromStartVolume: 0.0, toEndVolume: 1.0, timeRange: CMTimeRange(start: timeRange.start, end: fadeInEnd))
        }
        if excerptDuration > 1.0 {
            let fadeOutDur = CMTime(seconds: 0.40, preferredTimescale: timescale)
            let fadeOutStart = CMTimeSubtract(timeRange.end, fadeOutDur)
            params.setVolumeRamp(fromStartVolume: 1.0, toEndVolume: 0.0, timeRange: CMTimeRange(start: fadeOutStart, end: timeRange.end))
        }
        mix.inputParameters = [params]
        output.audioMix = mix

        guard reader.canAdd(output) else {
            throw SnapchatCanvasExportError.audioCompositionFailed
        }
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? SnapchatCanvasExportError.unreadableAudioTrack
        }

        return PreparedAudioPipeline(reader: reader, output: output, excerptDuration: excerptDuration)
    }

    private nonisolated static func verifyExportedVideo(
        at url: URL,
        expectedSize: CGSize,
        expectsAudio: Bool
    ) async throws {
        let exportedAsset = AVURLAsset(url: url)
        let videoTracks = try await exportedAsset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first else {
            throw SnapchatCanvasExportError.encodingFailed
        }
        let naturalSize = try await videoTrack.load(.naturalSize)
        guard abs(naturalSize.width - expectedSize.width) < 1,
              abs(naturalSize.height - expectedSize.height) < 1 else {
            throw SnapchatCanvasExportError.encodingFailed
        }
        let duration = try await exportedAsset.load(.duration).seconds
        guard duration.isFinite, duration > 0.1 else {
            throw SnapchatCanvasExportError.encodingFailed
        }

        if expectsAudio {
            let audioTracks = try await exportedAsset.loadTracks(withMediaType: .audio)
            guard let audioTrack = audioTracks.first else {
                throw SnapchatCanvasExportError.audioCompositionFailed
            }
            let audioTimeRange = try await audioTrack.load(.timeRange)
            let sampleBytes = try await audioTrack.load(.totalSampleDataLength)
            guard audioTimeRange.duration.seconds > 0.05, sampleBytes > 0 else {
                throw SnapchatCanvasExportError.audioCompositionFailed
            }
        }
    }

    private final class CanvasVideoPump: @unchecked Sendable {
        private let asset: AVURLAsset
        private let sourceTrack: AVAssetTrack
        private let orientation: CGImagePropertyOrientation
        private let sourceDuration: Double
        private let totalFrames: Int
        private let fps: Int32
        private let normalizedSize: CGSize
        private let overlayCG: CGImage
        private let videoInput: AVAssetWriterInput
        private let adaptor: AVAssetWriterInputPixelBufferAdaptor

        private let lock = NSLock()
        private var cancelled = false
        private var finished = false
        private var reader: (reader: AVAssetReader, output: AVAssetReaderTrackOutput)?

        init(
            asset: AVURLAsset,
            sourceTrack: AVAssetTrack,
            orientation: CGImagePropertyOrientation,
            sourceDuration: Double,
            totalFrames: Int,
            fps: Int32,
            normalizedSize: CGSize,
            overlayCG: CGImage,
            videoInput: AVAssetWriterInput,
            adaptor: AVAssetWriterInputPixelBufferAdaptor
        ) {
            self.asset = asset
            self.sourceTrack = sourceTrack
            self.orientation = orientation
            self.sourceDuration = sourceDuration
            self.totalFrames = totalFrames
            self.fps = fps
            self.normalizedSize = normalizedSize
            self.overlayCG = overlayCG
            self.videoInput = videoInput
            self.adaptor = adaptor
        }

        func cancel() {
            lock.withLock {
                cancelled = true
                reader?.reader.cancelReading()
            }
        }

        func run(on queue: DispatchQueue) async throws -> UIImage? {
            try Task.checkCancellation()
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UIImage?, Error>) in
                    start(on: queue) { result in
                        continuation.resume(with: result)
                    }
                }
            } onCancel: {
                self.cancel()
            }
        }

        private func start(on queue: DispatchQueue, completion: @escaping @Sendable (Result<UIImage?, Error>) -> Void) {
            let initialReader: (reader: AVAssetReader, output: AVAssetReaderTrackOutput)
            do {
                initialReader = try SnapchatCanvasExporter.makeVideoReader(asset: asset, track: sourceTrack)
            } catch {
                videoInput.markAsFinished()
                completion(.failure(error))
                return
            }

            lock.withLock { self.reader = initialReader }
            let overlayCI = CIImage(cgImage: overlayCG)
            let ciContext = CIContext(options: [.useSoftwareRenderer: false])
            let sRGBSpace = SnapchatCanvasExporter.makeColorSpace()

            var activeReader = initialReader
            var currentFrameImage: CIImage?
            var nextSampleBuffer = activeReader.output.copyNextSampleBuffer()
            var nextSampleImage: CIImage? = nextSampleBuffer.flatMap(SnapchatCanvasExporter.imageFromSample).map { $0.oriented(orientation) }
            var nextSampleTime: Double = nextSampleBuffer.map { CMSampleBufferGetPresentationTimeStamp($0).seconds } ?? .infinity
            var previewImage: UIImage?
            var previousLoopCycle = 0
            var frameIndex = 0

            let finish: @Sendable (Result<UIImage?, Error>) -> Void = { result in
                let shouldComplete = self.lock.withLock { () -> Bool in
                    guard !self.finished else { return false }
                    self.finished = true
                    self.reader?.reader.cancelReading()
                    self.reader = nil
                    return true
                }
                guard shouldComplete else { return }
                self.videoInput.markAsFinished()
                completion(result)
            }

            videoInput.requestMediaDataWhenReady(on: queue) {
                while self.videoInput.isReadyForMoreMediaData {
                    if self.lock.withLock({ self.cancelled }) {
                        finish(.failure(CancellationError()))
                        return
                    }
                    if frameIndex >= self.totalFrames {
                        finish(.success(previewImage))
                        return
                    }

                    let targetTime = Double(frameIndex) / Double(self.fps)
                    let loopCycle = Int(floor(targetTime / self.sourceDuration))
                    let cycleTime = targetTime - Double(loopCycle) * self.sourceDuration

                    if loopCycle != previousLoopCycle {
                        previousLoopCycle = loopCycle
                        activeReader.reader.cancelReading()
                        do {
                            activeReader = try SnapchatCanvasExporter.makeVideoReader(asset: self.asset, track: self.sourceTrack)
                        } catch {
                            finish(.failure(error))
                            return
                        }
                        self.lock.withLock { self.reader = activeReader }
                        currentFrameImage = nil
                        nextSampleBuffer = activeReader.output.copyNextSampleBuffer()
                        nextSampleImage = nextSampleBuffer.flatMap(SnapchatCanvasExporter.imageFromSample).map { $0.oriented(self.orientation) }
                        nextSampleTime = nextSampleBuffer.map { CMSampleBufferGetPresentationTimeStamp($0).seconds } ?? .infinity
                    }

                    while nextSampleTime <= cycleTime + 0.002 {
                        if let nextImg = nextSampleImage {
                            currentFrameImage = nextImg
                        }
                        nextSampleBuffer = activeReader.output.copyNextSampleBuffer()
                        if let buf = nextSampleBuffer {
                            nextSampleImage = SnapchatCanvasExporter.imageFromSample(buf)?.oriented(self.orientation)
                            nextSampleTime = CMSampleBufferGetPresentationTimeStamp(buf).seconds
                        } else {
                            nextSampleImage = nil
                            nextSampleTime = .infinity
                            break
                        }
                    }
                    if currentFrameImage == nil, let nextImg = nextSampleImage {
                        currentFrameImage = nextImg
                    }

                    guard let pool = self.adaptor.pixelBufferPool else {
                        finish(.failure(SnapchatCanvasExportError.pixelBufferUnavailable))
                        return
                    }
                    var maybeBuffer: CVPixelBuffer?
                    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &maybeBuffer)
                    guard let destBuffer = maybeBuffer else {
                        finish(.failure(SnapchatCanvasExportError.pixelBufferUnavailable))
                        return
                    }

                    let currentIdx = frameIndex
                    let frameSaved: UIImage? = autoreleasepool {
                        let composite: CIImage
                        if let videoFrame = currentFrameImage {
                            let bg = SnapchatCanvasExporter.aspectFill(videoFrame, into: self.normalizedSize)
                            composite = overlayCI.composited(over: bg)
                        } else {
                            composite = overlayCI
                        }
                        ciContext.render(
                            composite,
                            to: destBuffer,
                            bounds: CGRect(origin: .zero, size: self.normalizedSize),
                            colorSpace: sRGBSpace
                        )
                        if currentIdx == 0, let cg = ciContext.createCGImage(composite, from: CGRect(origin: .zero, size: self.normalizedSize)) {
                            return UIImage(cgImage: cg)
                        }
                        return nil
                    }
                    if previewImage == nil { previewImage = frameSaved }

                    let pts = CMTime(value: CMTimeValue(frameIndex), timescale: self.fps)
                    if !self.adaptor.append(destBuffer, withPresentationTime: pts) {
                        finish(.failure(SnapchatCanvasExportError.encodingFailed))
                        return
                    }
                    frameIndex += 1
                }
            }
        }
    }

    private final class CanvasAudioPump: @unchecked Sendable {
        private let reader: AVAssetReader
        private let output: AVAssetReaderAudioMixOutput
        private let input: AVAssetWriterInput
        private let sampleRate: Int32

        private let lock = NSLock()
        private var cancelled = false
        private var finished = false

        init(
            reader: AVAssetReader,
            output: AVAssetReaderAudioMixOutput,
            input: AVAssetWriterInput,
            sampleRate: Int32
        ) {
            self.reader = reader
            self.output = output
            self.input = input
            self.sampleRate = sampleRate
        }

        func cancel() {
            lock.withLock {
                cancelled = true
                reader.cancelReading()
            }
        }

        func run(on queue: DispatchQueue) async throws {
            try Task.checkCancellation()
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    start(on: queue) { result in
                        continuation.resume(with: result)
                    }
                }
            } onCancel: {
                self.cancel()
            }
        }

        private func start(on queue: DispatchQueue, completion: @escaping @Sendable (Result<Void, Error>) -> Void) {
            var writtenSamples: Int64 = 0

            let finish: @Sendable (Result<Void, Error>) -> Void = { result in
                let shouldComplete = self.lock.withLock { () -> Bool in
                    guard !self.finished else { return false }
                    self.finished = true
                    self.reader.cancelReading()
                    return true
                }
                guard shouldComplete else { return }
                self.input.markAsFinished()
                completion(result)
            }

            input.requestMediaDataWhenReady(on: queue) {
                while self.input.isReadyForMoreMediaData {
                    if self.lock.withLock({ self.cancelled }) {
                        finish(.failure(CancellationError()))
                        return
                    }

                    guard let sample = self.output.copyNextSampleBuffer() else {
                        if self.reader.status == .failed {
                            finish(.failure(self.reader.error ?? SnapchatCanvasExportError.audioCompositionFailed))
                        } else if writtenSamples == 0 {
                            finish(.failure(SnapchatCanvasExportError.audioCompositionFailed))
                        } else {
                            finish(.success(()))
                        }
                        return
                    }

                    let sampleCount = Int64(CMSampleBufferGetNumSamples(sample))
                    guard sampleCount > 0 else { continue }

                    let rebasedPTS = CMTime(value: writtenSamples, timescale: self.sampleRate)
                    guard let rebased = Self.rebaseSampleBuffer(sample, presentationTime: rebasedPTS, sampleRate: self.sampleRate) else {
                        finish(.failure(SnapchatCanvasExportError.audioCompositionFailed))
                        return
                    }

                    if !self.input.append(rebased) {
                        finish(.failure(SnapchatCanvasExportError.audioCompositionFailed))
                        return
                    }
                    writtenSamples += sampleCount
                }
            }
        }

        private static func rebaseSampleBuffer(
            _ sampleBuffer: CMSampleBuffer,
            presentationTime: CMTime,
            sampleRate: Int32
        ) -> CMSampleBuffer? {
            var duration = CMTime(value: 1, timescale: sampleRate)
            var existing = CMSampleTimingInfo()
            if CMSampleBufferGetSampleTimingInfo(sampleBuffer, at: 0, timingInfoOut: &existing) == noErr,
               existing.duration.isValid {
                duration = existing.duration
            }
            var timing = CMSampleTimingInfo(
                duration: duration,
                presentationTimeStamp: presentationTime,
                decodeTimeStamp: .invalid
            )
            var rebased: CMSampleBuffer?
            let status = CMSampleBufferCreateCopyWithNewTiming(
                allocator: kCFAllocatorDefault,
                sampleBuffer: sampleBuffer,
                sampleTimingEntryCount: 1,
                sampleTimingArray: &timing,
                sampleBufferOut: &rebased
            )
            return status == noErr ? rebased : nil
        }
    }

    // MARK: - Private Rendering & Reader Helpers

    private nonisolated static func renderVideoOverlay(
        title: String,
        artist: String,
        artwork: UIImage?,
        colors: WidgetPaletteColors,
        size: CGSize
    ) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        return renderer.image { context in
            let cg = context.cgContext
            let scaleX = size.width / targetSize.width
            let sRGBSpace = makeColorSpace()

            // Top & bottom subtle gradient scrims so safe-area track card reads over any Canvas motion.
            let topScrim = [
                UIColor.black.withAlphaComponent(0.45).cgColor,
                UIColor.clear.cgColor,
            ] as CFArray
            if let g = CGGradient(colorsSpace: sRGBSpace, colors: topScrim, locations: [0.0, 1.0]) {
                cg.drawLinearGradient(
                    g,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: 0, y: size.height * 0.22),
                    options: []
                )
            }

            let tintBottom = UIColor(
                red: colors.secondaryRed * 0.35,
                green: colors.secondaryGreen * 0.35,
                blue: colors.secondaryBlue * 0.35,
                alpha: 0.90
            ).cgColor
            let bottomScrim = [
                UIColor.clear.cgColor,
                UIColor.black.withAlphaComponent(0.68).cgColor,
                tintBottom,
            ] as CFArray
            if let g = CGGradient(colorsSpace: sRGBSpace, colors: bottomScrim, locations: [0.0, 0.55, 1.0]) {
                cg.drawLinearGradient(
                    g,
                    start: CGPoint(x: 0, y: size.height * 0.54),
                    end: CGPoint(x: 0, y: size.height),
                    options: []
                )
            }

            // Frosted-style info bar positioned cleanly above Snapchat's bottom reply chrome (~280px).
            let horizontalPad = 72 * scaleX
            let barHeight = 176 * scaleX
            let barBottom = size.height - 300 * scaleX
            let barRect = CGRect(
                x: horizontalPad,
                y: barBottom - barHeight,
                width: size.width - horizontalPad * 2,
                height: barHeight
            )
            let barPath = UIBezierPath(roundedRect: barRect, cornerRadius: 30 * scaleX)
            UIColor.black.withAlphaComponent(0.56).setFill()
            barPath.fill()
            UIColor.white.withAlphaComponent(0.18).setStroke()
            barPath.lineWidth = max(1, 2 * scaleX)
            barPath.stroke()

            let thumbPad = 24 * scaleX
            let thumbSize = barHeight - thumbPad * 2
            let thumbRect = CGRect(x: barRect.minX + thumbPad, y: barRect.minY + thumbPad, width: thumbSize, height: thumbSize)
            let thumbPath = UIBezierPath(roundedRect: thumbRect, cornerRadius: 18 * scaleX)
            cg.saveGState()
            thumbPath.addClip()
            if let artwork {
                drawAspectFill(image: artwork, in: thumbRect)
            } else {
                UIColor(white: 0.2, alpha: 1).setFill()
                cg.fill(thumbRect)
            }
            cg.restoreGState()

            let textX = thumbRect.maxX + 24 * scaleX
            let textW = max(80, barRect.maxX - textX - thumbPad)
            let titleFont = UIFont.systemFont(ofSize: 38 * scaleX, weight: .bold)
            let artistFont = UIFont.systemFont(ofSize: 28 * scaleX, weight: .medium)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail

            let displayTitle = title.isEmpty ? "BitChord" : title
            (displayTitle as NSString).draw(
                with: CGRect(x: textX, y: thumbRect.minY + 10 * scaleX, width: textW, height: 54 * scaleX),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                attributes: [
                    .font: titleFont,
                    .foregroundColor: UIColor.white,
                    .paragraphStyle: paragraph,
                ],
                context: nil
            )

            if !artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                (artist as NSString).draw(
                    with: CGRect(x: textX, y: thumbRect.minY + 70 * scaleX, width: textW, height: 42 * scaleX),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                    attributes: [
                        .font: artistFont,
                        .foregroundColor: UIColor.white.withAlphaComponent(0.82),
                        .paragraphStyle: paragraph,
                    ],
                    context: nil
                )
            }

            drawBrandingPill(
                in: cg,
                centerX: size.width / 2.0,
                bottomY: size.height - 200 * scaleX,
                scale: scaleX
            )
        }
    }

    private nonisolated static func drawBrandingPill(
        in cg: CGContext,
        centerX: CGFloat,
        bottomY: CGFloat,
        scale: CGFloat
    ) {
        let pillW = 240 * scale
        let pillH = 56 * scale
        let pillRect = CGRect(x: centerX - pillW / 2.0, y: bottomY - pillH, width: pillW, height: pillH)
        let pillPath = UIBezierPath(roundedRect: pillRect, cornerRadius: pillH / 2.0)

        UIColor.black.withAlphaComponent(0.45).setFill()
        pillPath.fill()
        UIColor.white.withAlphaComponent(0.16).setStroke()
        pillPath.lineWidth = max(1, 1.5 * scale)
        pillPath.stroke()

        // Three curved BitChord waves on the left side of the pill.
        let glyphRect = CGRect(
            x: pillRect.minX + 26 * scale,
            y: pillRect.minY + 14 * scale,
            width: 30 * scale,
            height: 28 * scale
        )
        cg.saveGState()
        UIColor.white.setStroke()
        let lineW = max(1.5, 3.2 * scale)
        let fractions: [CGFloat] = [0.22, 0.52, 0.82]
        for (idx, frac) in fractions.enumerated() {
            let y = glyphRect.minY + glyphRect.height * frac
            let inset = CGFloat(idx) * glyphRect.width * 0.08
            let wave = UIBezierPath()
            wave.move(to: CGPoint(x: glyphRect.minX + inset, y: y))
            wave.addQuadCurve(
                to: CGPoint(x: glyphRect.maxX - inset, y: y),
                controlPoint: CGPoint(x: glyphRect.midX, y: y + glyphRect.height * 0.24)
            )
            wave.lineWidth = lineW
            wave.lineCapStyle = .round
            wave.stroke()
        }
        cg.restoreGState()

        let wordmark = "BitChord"
        let font = UIFont.systemFont(ofSize: 28 * scale, weight: .semibold)
        let labelRect = CGRect(
            x: glyphRect.maxX + 14 * scale,
            y: pillRect.minY + (pillH - 34 * scale) / 2.0,
            width: pillRect.maxX - (glyphRect.maxX + 18 * scale),
            height: 36 * scale
        )
        (wordmark as NSString).draw(
            in: labelRect,
            withAttributes: [
                .font: font,
                .foregroundColor: UIColor.white.withAlphaComponent(0.92),
            ]
        )
    }

    private nonisolated static func drawAspectFill(image: UIImage, in rect: CGRect) {
        let imgSize = image.size
        guard imgSize.width > 0, imgSize.height > 0 else { return }
        let scale = max(rect.width / imgSize.width, rect.height / imgSize.height)
        let w = imgSize.width * scale
        let h = imgSize.height * scale
        let drawRect = CGRect(
            x: rect.midX - w / 2.0,
            y: rect.midY - h / 2.0,
            width: w,
            height: h
        )
        image.draw(in: drawRect)
    }

    private nonisolated static func makeVideoReader(
        asset: AVURLAsset,
        track: AVAssetTrack
    ) throws -> (reader: AVAssetReader, output: AVAssetReaderTrackOutput) {
        let reader = try AVAssetReader(asset: asset)
        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw SnapchatCanvasExportError.unreadableVideoTrack
        }
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? SnapchatCanvasExportError.unreadableVideoTrack
        }
        return (reader, output)
    }

    private nonisolated static func imageFromSample(_ buffer: CMSampleBuffer) -> CIImage? {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(buffer) else { return nil }
        return CIImage(cvPixelBuffer: pixelBuffer)
    }

    private nonisolated static func aspectFill(_ image: CIImage, into size: CGSize) -> CIImage {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return image }
        let scale = max(size.width / extent.width, size.height / extent.height)
        let scaledW = extent.width * scale
        let scaledH = extent.height * scale
        let toOrigin = CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y)
        let scaled = CGAffineTransform(scaleX: scale, y: scale)
        let centered = CGAffineTransform(
            translationX: (size.width - scaledW) / 2.0,
            y: (size.height - scaledH) / 2.0
        )
        return image
            .transformed(by: toOrigin.concatenating(scaled).concatenating(centered))
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    private nonisolated static func cgOrientation(from t: CGAffineTransform) -> CGImagePropertyOrientation {
        if abs(t.a) < 0.1 && t.b > 0.5 && t.c < -0.5 && abs(t.d) < 0.1 { return .right }
        if abs(t.a) < 0.1 && t.b < -0.5 && t.c > 0.5 && abs(t.d) < 0.1 { return .left }
        if t.a < -0.5 && abs(t.b) < 0.1 && abs(t.c) < 0.1 && t.d < -0.5 { return .down }
        return .up
    }
}

// MARK: - Photos Saving Helper

enum SnapchatPhotos {
    static let saveArtifact: @Sendable (SnapchatShareArtifact) async -> Bool = { artifact in
        if artifact.isAnimatedCanvas {
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else { return false }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: artifact.fileURL)
                }
                return true
            } catch {
                DebugLog.w("SnapchatShare", "video not saved: \(error.localizedDescription)")
                return false
            }
        } else {
            return await ReplayPhotos.live(artifact.previewImage)
        }
    }
}

// MARK: - Share Sheet Model & UI

@MainActor
@Observable
final class SnapchatShareModel {
    typealias NativeShareDispatcher = @MainActor (SnapchatShareArtifact, String?, SnapchatCreativeKitConfiguration) async -> SnapchatShareDispatchResult

    private(set) var artifact: SnapchatShareArtifact?
    private(set) var isPreparing = false
    private(set) var failed = false
    private(set) var saved = false
    private(set) var saving = false
    private(set) var sharingToSnapchat = false
    private(set) var nativeShareError: SnapchatNativeShareError?
    private(set) var didOpenSnapchat = false
    var snapchatStatus: SnapchatAppStatus
    let configuration: SnapchatCreativeKitConfiguration

    @ObservationIgnored private let prepareClosure: @Sendable () async throws -> SnapchatShareArtifact
    @ObservationIgnored private let saver: @Sendable (SnapchatShareArtifact) async -> Bool
    @ObservationIgnored private let nativeDispatcher: NativeShareDispatcher
    @ObservationIgnored private var prepareTask: Task<Void, Never>?

    init(
        snapchatStatus: SnapchatAppStatus? = nil,
        configuration: SnapchatCreativeKitConfiguration = .resolved(),
        prepare: @escaping @Sendable () async throws -> SnapchatShareArtifact,
        saver: @escaping @Sendable (SnapchatShareArtifact) async -> Bool = SnapchatPhotos.saveArtifact,
        nativeDispatcher: NativeShareDispatcher? = nil
    ) {
        self.snapchatStatus = snapchatStatus ?? SnapchatAvailability.currentStatus()
        self.configuration = configuration
        self.prepareClosure = prepare
        self.saver = saver
        self.nativeDispatcher = nativeDispatcher ?? { artifact, caption, config in
            await SnapchatCreativeKitSharer.share(
                artifact: artifact,
                caption: caption,
                configuration: config
            )
        }
    }

    var readiness: SnapchatCreativeKitReadiness {
        guard snapchatStatus == .installed else { return .notInstalled }
        return configuration.isConfigured ? .ready : .missingClientID
    }

    var canShare: Bool { artifact != nil && !isPreparing }
    var canShareNatively: Bool { artifact != nil && !isPreparing && !sharingToSnapchat }
    var canSave: Bool { artifact != nil && !isPreparing && !saved && !saving }
    var saveLabel: String { saved ? L10n.savedBang : L10n.save }

    func startPreparing() {
        guard prepareTask == nil else { return }
        isPreparing = true
        failed = false
        saved = false
        nativeShareError = nil
        didOpenSnapchat = false
        let closure = prepareClosure
        prepareTask = Task {
            let detached = Task.detached(priority: .userInitiated) {
                try await closure()
            }
            do {
                let produced = try await withTaskCancellationHandler {
                    try await detached.value
                } onCancel: {
                    detached.cancel()
                }
                guard !Task.isCancelled else {
                    SnapchatCanvasExporter.cleanup(url: produced.fileURL)
                    return
                }
                self.artifact = produced
            } catch is CancellationError {
                // Cleanup happens cleanly below.
            } catch {
                self.failed = true
            }
            self.isPreparing = false
            self.prepareTask = nil
        }
    }

    func save() async {
        guard let artifact, canSave else { return }
        saving = true
        if await saver(artifact) { saved = true }
        saving = false
    }

    @discardableResult
    func shareNativelyToSnapchat(caption: String?) async -> SnapchatShareDispatchResult {
        guard let artifact, canShareNatively else {
            let error: SnapchatNativeShareError = .unreadableArtifact
            nativeShareError = error
            return .failed(error)
        }
        switch readiness {
        case .notInstalled:
            nativeShareError = .snapchatNotInstalled
            return .failed(.snapchatNotInstalled)
        case .missingClientID:
            nativeShareError = .missingClientID
            return .failed(.missingClientID)
        case .ready:
            break
        }
        sharingToSnapchat = true
        nativeShareError = nil
        didOpenSnapchat = false
        defer { sharingToSnapchat = false }

        let result = await nativeDispatcher(artifact, caption, configuration)
        switch result {
        case .openedSnapchatPreview:
            didOpenSnapchat = true
            nativeShareError = nil
        case .failed(let error):
            didOpenSnapchat = false
            nativeShareError = error
        }
        return result
    }

    func cancelAndCleanUp() {
        prepareTask?.cancel()
        prepareTask = nil
        isPreparing = false
        sharingToSnapchat = false
        if let url = artifact?.fileURL {
            SnapchatCanvasExporter.cleanup(url: url)
        }
        artifact = nil
    }
}

struct SnapchatShareSheet: View {
    let song: Song
    var allowCanvasLookup = true

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var model: SnapchatShareModel?
    @State private var showingActivitySheet = false
    @State private var instagramMessage: String?

    var body: some View {
        ArtworkPaletteReader(artwork: song.thumbnailUrl, artPixels: ArtworkSize.player) { palette in
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    SnapchatLogoMark(size: 24)
                    Text(L10n.shareToSnapchat)
                        .font(.headline)
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 28)
                            .background(Color(.tertiarySystemFill), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.cancel)
                }

                previewBox

                statusLine

                if let model {
                    VStack(spacing: 10) {
                        Button {
                            Haptics.shared.play(.tap)
                            let caption = SnapchatCreativeKitSharer.buildCaption(title: song.title, artist: song.artist)
                            Task { await model.shareNativelyToSnapchat(caption: caption) }
                        } label: {
                            HStack(spacing: 10) {
                                SnapchatLogoMark(size: 20)
                                Text(L10n.shareToSnapchat)
                                    .font(.callout.weight(.semibold))
                            }
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(
                                Color(red: 1.0, green: 252.0 / 255.0, blue: 0.0)
                                    .opacity(model.canShareNatively ? 1.0 : 0.42),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(!model.canShareNatively)
                        .accessibilityIdentifier("snapchatShare.nativeSnapchat")

                        HStack(spacing: 12) {
                            ShareActionButton(
                                title: model.saveLabel,
                                symbol: model.saved ? "checkmark" : "square.and.arrow.down",
                                accent: false,
                                enabled: model.canSave
                            ) {
                                Haptics.shared.play(.tap)
                                Task { await model.save() }
                            }
                            .accessibilityIdentifier("snapchatShare.save")

                            ShareActionButton(
                                title: L10n.openShareSheet,
                                symbol: "square.and.arrow.up",
                                accent: false,
                                enabled: model.canShare
                            ) {
                                Haptics.shared.play(.tap)
                                showingActivitySheet = true
                            }
                            .accessibilityIdentifier("snapchatShare.systemShare")
                        }

                        ShareActionButton(
                            title: L10n.shareInstagramStories,
                            symbol: "camera.aperture",
                            accent: false,
                            enabled: model.canShare
                        ) {
                            Haptics.shared.play(.tap)
                            Task { await shareArtifactToInstagram(model.artifact) }
                        }
                        .accessibilityIdentifier("snapchatShare.instagram")
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 20)
            .tint(palette.accentColor)
            .fittedSheet()
            .liquidGlassSheet()
            .sheet(isPresented: $showingActivitySheet) {
                if let url = model?.artifact?.fileURL {
                    let shareItems: [Any] = [url, ShareDeepLink.url(for: song)?.absoluteString].compactMap { $0 }
                    SnapchatActivityShareView(activityItems: shareItems)
                        .presentationDetents([.medium, .large])
                }
            }
        }
        .task(id: song.videoId) {
            let created = SnapchatShareModel(prepare: makePrepareTask())
            model = created
            created.startPreparing()
        }
        .onDisappear {
            model?.cancelAndCleanUp()
        }
    }

    @ViewBuilder
    private var previewBox: some View {
        Color.clear
            .aspectRatio(9.0 / 16.0, contentMode: .fit)
            .containerRelativeFrame(.horizontal) { length, _ in length * 0.44 }
            .overlay {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color(.secondarySystemFill))
                    if let artifact = model?.artifact {
                        if artifact.isAnimatedCanvas {
                            SnapchatLoopingVideoPreview(url: artifact.fileURL)
                        } else {
                            Image(uiImage: artifact.previewImage)
                                .resizable()
                                .scaledToFill()
                        }
                    } else if model?.failed == true {
                        Text(L10n.couldntDrawPicture)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding()
                    } else {
                        VStack(spacing: 10) {
                            ProgressView()
                            Text(L10n.snapchatPreparingCanvas)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding()
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var statusLine: some View {
        if let model {
            VStack(spacing: 4) {
                if let artifact = model.artifact {
                    Text(artifactHeadline(for: artifact))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)

                    if case .silentFallback(let reason) = artifact.audioStatus,
                       reason == .streamingSourceNotExportable || reason == .drmProtected {
                        Text(L10n.snapchatAudioRestrictedNote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }

                if let instagramMessage {
                    Text(instagramMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                if let error = model.nativeShareError {
                    Text(errorMessage(for: error))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                } else {
                    Text(readinessNote(for: model.readiness))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 6)
        }
    }

    private func artifactHeadline(for artifact: SnapchatShareArtifact) -> String {
        guard artifact.isAnimatedCanvas else { return L10n.snapchatStaticFallback }
        switch artifact.audioStatus {
        case .includedAAC:
            return L10n.snapchatCanvasAudioReady
        case .silentFallback:
            return L10n.snapchatCanvasSilentFallback
        case .staticCard:
            return L10n.snapchatCanvasReady
        }
    }

    private func readinessNote(for readiness: SnapchatCreativeKitReadiness) -> String {
        switch readiness {
        case .ready:
            return L10n.snapchatNativeReadyNote
        case .missingClientID:
            return L10n.snapchatCreativeKitNote
        case .notInstalled:
            return L10n.snapchatNotInstalled
        }
    }

    private func shareArtifactToInstagram(_ artifact: SnapchatShareArtifact?) async {
        guard let artifact, let data = try? Data(contentsOf: artifact.fileURL), !data.isEmpty else { return }
        instagramMessage = nil
        let media: InstagramStoriesPayloadMedia = artifact.isAnimatedCanvas ? .video(data) : .image(data)
        let result = await InstagramStoriesSharer.share(
            media: media,
            contentURL: ShareDeepLink.url(for: song)
        )
        switch result {
        case .openedInstagramStories:
            instagramMessage = nil
        case .failed(.instagramNotInstalled):
            instagramMessage = L10n.instagramNotInstalled
        case .failed(.missingAppID):
            instagramMessage = L10n.instagramAppIdNote
        case .failed(let error):
            instagramMessage = error.localizedDescription
        }
    }

    private func errorMessage(for error: SnapchatNativeShareError) -> String {
        switch error {
        case .snapchatNotInstalled:
            return L10n.snapchatNotInstalled
        case .missingClientID:
            return L10n.snapchatCreativeKitNote
        case .handoffRejected, .invalidDeepLink:
            return L10n.snapchatHandoffFailed
        case .unreadableArtifact, .mediaExceedsLimit:
            return error.localizedDescription
        }
    }

    private func makePrepareTask() -> @Sendable () async throws -> SnapchatShareArtifact {
        let currentSong = song
        let canvasLookup = app.canvas
        let shouldLookup = allowCanvasLookup
        let spotifyFirst = app.settings.prioritizeSpotifyCanvas
        let localOrigin: LocalTrackOrigin? = currentSong.localUri != nil
            ? app.downloadLibrary.records[currentSong.videoId]?.origin
            : nil
        let preferredStart = app.player.currentSong?.videoId == currentSong.videoId ? app.player.position : 0
        let auth = SnapchatAudioExportPolicy.evaluate(
            song: currentSong,
            localOrigin: localOrigin,
            preferredStartSeconds: preferredStart
        )

        return {
            try Task.checkCancellation()
            let artwork: UIImage?
            if let thumb = currentSong.thumbnailUrl, let thumbURL = URL(string: thumb) {
                artwork = await ArtworkImageCache.shared.image(for: thumbURL, pixels: ArtworkSize.player)
            } else {
                artwork = nil
            }
            try Task.checkCancellation()

            let colors: WidgetPaletteColors
            if let artwork {
                colors = WidgetSnapshotObserver.extractColors(from: artwork)
            } else {
                colors = .fallback
            }

            if shouldLookup {
                let cached = await canvasLookup.cachedCanvas(for: currentSong, spotifyFirst: spotifyFirst)
                let canvas: CanvasArtwork?
                if let cached {
                    canvas = cached
                } else {
                    canvas = await canvasLookup.lookUpCanvas(for: currentSong, spotifyFirst: spotifyFirst)
                }
                try Task.checkCancellation()

                if let canvas {
                    let existing = PlayerCanvasClips.cache.cachedLocalClip(for: canvas)
                    let localURL: URL?
                    if let existing {
                        localURL = existing
                    } else {
                        localURL = await PlayerCanvasClips.cache.fetchLocalClip(for: canvas, session: BitChordHTTP.session)
                    }
                    try Task.checkCancellation()

                    if let localURL {
                        switch auth {
                        case .permitted(let audioURL, let startSeconds):
                            do {
                                return try await SnapchatCanvasExporter.exportCanvasVideo(
                                    clipURL: localURL,
                                    title: currentSong.title,
                                    artist: currentSong.artist,
                                    artwork: artwork,
                                    colors: colors,
                                    audioSource: SnapchatAudioSource(
                                        url: audioURL,
                                        startTimeSeconds: startSeconds,
                                        exportPermitted: true
                                    )
                                )
                            } catch SnapchatCanvasExportError.drmProtected {
                                if let silent = try? await SnapchatCanvasExporter.exportCanvasVideo(
                                    clipURL: localURL,
                                    title: currentSong.title,
                                    artist: currentSong.artist,
                                    artwork: artwork,
                                    colors: colors,
                                    silentFallbackReason: .drmProtected
                                ) {
                                    return silent
                                }
                            } catch {
                                if let silent = try? await SnapchatCanvasExporter.exportCanvasVideo(
                                    clipURL: localURL,
                                    title: currentSong.title,
                                    artist: currentSong.artist,
                                    artwork: artwork,
                                    colors: colors,
                                    silentFallbackReason: .unreadableOrMissingAudio
                                ) {
                                    return silent
                                }
                            }
                        case .restricted(let reason):
                            if let silent = try? await SnapchatCanvasExporter.exportCanvasVideo(
                                clipURL: localURL,
                                title: currentSong.title,
                                artist: currentSong.artist,
                                artwork: artwork,
                                colors: colors,
                                silentFallbackReason: reason
                            ) {
                                return silent
                            }
                        }
                    }
                }
            }

            try Task.checkCancellation()
            return try SnapchatCanvasExporter.exportStaticArtifact(
                title: currentSong.title,
                artist: currentSong.artist,
                artwork: artwork,
                colors: colors
            )
        }
    }
}

private struct SnapchatActivityShareView: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

private struct SnapchatLoopingVideoPreview: UIViewRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.videoGravity = .resizeAspectFill
        context.coordinator.load(url: url, into: view.playerLayer)
        return view
    }

    func updateUIView(_ uiView: PlayerLayerView, context: Context) {
        if context.coordinator.loadedURL != url {
            context.coordinator.load(url: url, into: uiView.playerLayer)
        }
    }

    static func dismantleUIView(_ uiView: PlayerLayerView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class PlayerLayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { (layer as? AVPlayerLayer) ?? AVPlayerLayer() }
    }

    final class Coordinator {
        var loadedURL: URL?
        private var queuePlayer: AVQueuePlayer?
        private var looper: AVPlayerLooper?

        func load(url: URL, into layer: AVPlayerLayer) {
            stop()
            loadedURL = url
            let item = AVPlayerItem(url: url)
            let player = AVQueuePlayer()
            player.isMuted = true
            player.preventsDisplaySleepDuringVideoPlayback = false
            looper = AVPlayerLooper(player: player, templateItem: item)
            queuePlayer = player
            layer.player = player
            player.play()
        }

        func stop() {
            queuePlayer?.pause()
            queuePlayer?.removeAllItems()
            looper = nil
            queuePlayer = nil
            loadedURL = nil
        }
    }
}
