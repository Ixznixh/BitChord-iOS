import AVFoundation
import BitChordCore
import Canvas
import CoreGraphics
import CoreImage
import CryptoKit
import Downloads
import Foundation
import ImageIO
import os
import Playback
import PlaybackQueue
import Theming
import UIKit

/// Motion cadence used when rendering an offline/generated 3:4 Lock Screen loop.
enum ImmersiveArtworkMotionMode: String, Sendable, Equatable {
    /// Smooth 6-second seamless breathing loop at 15 fps.
    case animated
    /// Static 2-second full-bleed 3:4 portrait composition for Reduce Motion and Low Power Mode.
    case reducedMotion
}

/// Result returned when an immersive 3:4 Lock Screen artwork video is generated or loaded from cache.
struct ImmersiveArtworkAsset: Sendable, Equatable {
    let fileURL: URL
    let pixels: CGSize
    let artworkID: String
}

/// On-disk LRU cache for generated 3:4 Lock Screen MP4 loops (`Caches/com.music.bitchord/immersive-artwork`).
actor ImmersiveArtworkCache {
    static let defaultDirectory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appending(path: "com.music.bitchord/immersive-artwork", directoryHint: .isDirectory)
    }()

    static let shared = ImmersiveArtworkCache(directory: defaultDirectory)

    /// Bounded LRU cache (~120 MB holds ~150-250 generated portrait loops without crowding device storage).
    static let defaultMaxBytes: Int64 = 120 * 1024 * 1024

    let directory: URL
    private let maxBytes: Int64
    private let fileManager = FileManager.default
    private var inFlight: [String: Task<URL?, Never>] = [:]

    init(directory: URL, maxBytes: Int64 = ImmersiveArtworkCache.defaultMaxBytes) {
        self.directory = directory
        self.maxBytes = maxBytes
    }

    static func cacheKey(
        artworkIdentifier: String,
        sourceVariant: String,
        motion: ImmersiveArtworkMotionMode
    ) -> String {
        let input = "v1|\(motion.rawValue)|\(sourceVariant)|\(artworkIdentifier)"
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func fileURL(forKey key: String) -> URL {
        directory.appending(path: "\(key).mp4")
    }

    func cachedURL(forKey key: String) -> URL? {
        let url = fileURL(forKey: key)
        guard isValidCachedFile(at: url) else { return nil }
        try? fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path(percentEncoded: false))
        return url
    }

    /// Returns a cached file URL or runs `build` once per key, cancelling cleanly if the caller stops waiting.
    func getOrCreate(key: String, build: @escaping @Sendable (URL) async throws -> Bool) async -> URL? {
        if let existing = cachedURL(forKey: key) {
            return existing
        }

        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = fileURL(forKey: key)

        if let existingTask = inFlight[key] {
            return await existingTask.value
        }

        let task = Task<URL?, Never> {
            let temp = directory.appending(path: "\(key)-\(UUID().uuidString).tmp.mp4")
            defer { try? FileManager.default.removeItem(at: temp) }
            do {
                guard !Task.isCancelled else { return nil }
                let built = try await build(temp)
                guard built, !Task.isCancelled, FileManager.default.fileExists(atPath: temp.path(percentEncoded: false)) else {
                    return nil
                }
                if FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) {
                    try? FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.moveItem(at: temp, to: destination)
                return destination
            } catch {
                return nil
            }
        }
        inFlight[key] = task

        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }

        if inFlight[key] == task {
            inFlight[key] = nil
        }
        if result != nil {
            trimIfNeeded()
        }
        return result
    }

    private func isValidCachedFile(at url: URL) -> Bool {
        let path = url.path(percentEncoded: false)
        guard let attrs = try? fileManager.attributesOfItem(atPath: path),
              let size = attrs[.size] as? NSNumber else {
            return false
        }
        return size.int64Value > 1_024
    }

    private func trimIfNeeded() {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let contents = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ) else { return }

        struct Entry {
            let url: URL
            let size: Int64
            let modified: Date
        }

        var entries: [Entry] = []
        var totalSize: Int64 = 0
        for url in contents where url.pathExtension.lowercased() == "mp4" && !url.lastPathComponent.contains(".tmp.") {
            guard let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true else { continue }
            let size = Int64(values.fileSize ?? 0)
            let modified = values.contentModificationDate ?? .distantPast
            entries.append(Entry(url: url, size: size, modified: modified))
            totalSize += size
        }

        guard totalSize > maxBytes else { return }
        for entry in entries.sorted(by: { $0.modified < $1.modified }) {
            try? fileManager.removeItem(at: entry.url)
            totalSize -= entry.size
            if totalSize <= maxBytes { break }
        }
    }
}

/// Composes native 3:4 portrait MP4 loops for iOS 26+ `MPMediaItemAnimatedArtwork` from static album
/// artwork or non-3:4 Canvas clips while preserving source proportions and adaptive BitChord backdrop styling.
enum ImmersiveArtworkComposer {
    static let targetSize = CGSize(width: 720, height: 960)
    static let animatedDuration: TimeInterval = 6.0
    static let animatedFPS: Int32 = 15
    static let reducedDuration: TimeInterval = 2.0
    static let reducedFPS: Int32 = 2
    static let timeScale: Int32 = 600
    static let maxCanvasVideoDuration: TimeInterval = 8.0

    private static let logger = Logger(subsystem: "com.music.bitchord", category: "ImmersiveArtwork")

    /// Resolves source cover artwork and generates (or retrieves from cache) a silent 3:4 MP4 loop.
    static func generate(
        for song: Song,
        motion: ImmersiveArtworkMotionMode,
        cache: ImmersiveArtworkCache = .shared,
        loadImage: @escaping @Sendable (URL) async -> UIImage? = { url in
            if url.isFileURL {
                return loadLocalImage(at: url)
            }
            return await ArtworkImageCache.shared.image(for: url)
        }
    ) async -> ImmersiveArtworkAsset? {
        guard let resolved = await resolveCoverArtwork(for: song, loadImage: loadImage) else {
            return nil
        }
        guard !Task.isCancelled else { return nil }
        let key = ImmersiveArtworkCache.cacheKey(
            artworkIdentifier: resolved.identifier,
            sourceVariant: "still",
            motion: motion
        )
        let cgImage = resolved.cgImage
        let identifier = resolved.identifier
        guard let url = await cache.getOrCreate(key: key, build: { outputURL in
            try await renderStillLoop(
                image: cgImage,
                seedKey: identifier,
                motion: motion,
                outputURL: outputURL
            )
        }) else {
            return nil
        }
        return ImmersiveArtworkAsset(
            fileURL: url,
            pixels: targetSize,
            artworkID: CurrentTrackCanvas.artworkID(for: url, still: resolved.identifier)
        )
    }

    /// Generates a 3:4 MP4 loop directly from an already decoded `CGImage` and stable identifier.
    static func generate(
        image: CGImage,
        artworkIdentifier: String,
        motion: ImmersiveArtworkMotionMode,
        cache: ImmersiveArtworkCache = .shared
    ) async -> ImmersiveArtworkAsset? {
        let key = ImmersiveArtworkCache.cacheKey(
            artworkIdentifier: artworkIdentifier,
            sourceVariant: "still",
            motion: motion
        )
        guard let url = await cache.getOrCreate(key: key, build: { outputURL in
            try await renderStillLoop(
                image: image,
                seedKey: artworkIdentifier,
                motion: motion,
                outputURL: outputURL
            )
        }) else {
            return nil
        }
        return ImmersiveArtworkAsset(
            fileURL: url,
            pixels: targetSize,
            artworkID: CurrentTrackCanvas.artworkID(for: url, still: artworkIdentifier)
        )
    }

    /// Re-composes a non-3:4 progressive Canvas MP4 (e.g. 9:16 Spotify Canvas or 1:1 clip) into a
    /// full-bleed 3:4 MP4 preserving the clip's aspect ratio over an adaptive blurred backdrop.
    static func generateFromVideoClip(
        clipURL: URL,
        stillCoverIdentifier: String?,
        motion: ImmersiveArtworkMotionMode,
        cache: ImmersiveArtworkCache = .shared
    ) async -> ImmersiveArtworkAsset? {
        let clipKey = clipURL.deletingPathExtension().lastPathComponent
        let key = ImmersiveArtworkCache.cacheKey(
            artworkIdentifier: clipKey,
            sourceVariant: "video",
            motion: motion
        )
        guard let url = await cache.getOrCreate(key: key, build: { outputURL in
            try await renderVideoAdaptation(
                sourceURL: clipURL,
                seedKey: stillCoverIdentifier ?? clipKey,
                motion: motion,
                outputURL: outputURL
            )
        }) else {
            return nil
        }
        return ImmersiveArtworkAsset(
            fileURL: url,
            pixels: targetSize,
            artworkID: CurrentTrackCanvas.artworkID(for: url, still: stillCoverIdentifier ?? clipKey)
        )
    }

    // MARK: - Cover artwork resolution

    private struct ResolvedCover {
        let cgImage: CGImage
        let identifier: String
    }

    private static func resolveCoverArtwork(
        for song: Song,
        loadImage: @escaping @Sendable (URL) async -> UIImage?
    ) async -> ResolvedCover? {
        if let raw = song.thumbnailUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let sizedString = Artwork.resized(raw, to: ArtworkSize.player) ?? raw
            let canonicalID = sizedString
            if let url = URL(string: sizedString), let image = await loadImage(url) {
                if let cg = uprightCGImage(from: image) {
                    return ResolvedCover(cgImage: cg, identifier: canonicalID)
                }
            }
            if raw != sizedString, let fallbackURL = URL(string: raw), let image = await loadImage(fallbackURL) {
                if let cg = uprightCGImage(from: image) {
                    return ResolvedCover(cgImage: cg, identifier: canonicalID)
                }
            }
        }

        if let localURL = localAudioFileURL(for: song) {
            let tags = await EmbeddedTags.read(from: localURL)
            if let artData = tags.artwork, let cg = decodeCGImage(from: artData) {
                let id = "embedded|\(song.videoId)|\(localURL.lastPathComponent)|\(artData.count)"
                return ResolvedCover(cgImage: cg, identifier: id)
            }
        }

        return nil
    }

    private static func localAudioFileURL(for song: Song) -> URL? {
        if let path = song.localPath, !path.isEmpty {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: path) {
                return url
            }
        }
        if let uri = song.localUri, let url = URL(string: uri), url.isFileURL,
           FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            return url
        }
        return nil
    }

    private static func loadLocalImage(at url: URL) -> UIImage? {
        guard let data = try? Data(contentsOf: url),
              let cg = decodeCGImage(from: data) else {
            return nil
        }
        return UIImage(cgImage: cg)
    }

    private static func decodeCGImage(from data: Data) -> CGImage? {
        let options: [CIImageOption: Any] = [.applyOrientationProperty: true]
        guard let ci = CIImage(data: data, options: options) else { return nil }
        let context = CIContext(options: [.highQualityDownsample: true])
        return context.createCGImage(ci, from: ci.extent)
    }

    private static func uprightCGImage(from image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cg = image.cgImage {
            return cg
        }
        let renderer = UIGraphicsImageRenderer(size: image.size)
        let normalized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
        return normalized.cgImage ?? image.cgImage
    }

    // MARK: - Still Cover -> 3:4 Portrait Loop

    private struct CompositionLayers {
        let backdropCG: CGImage
        let backdropRect: CGRect
        let foregroundCG: CGImage?
        let foregroundRect: CGRect
        let accentGlowCG: CGImage?
        let bottomScrimCG: CGImage?
        let foregroundFocusCenter: CGPoint
    }

    private static func renderStillLoop(
        image: CGImage,
        seedKey: String,
        motion: ImmersiveArtworkMotionMode,
        outputURL: URL
    ) async throws -> Bool {
        try await Task.detached(priority: .utility) {
            try Task.checkCancellation()
            let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            let ciContext = CIContext(options: [
                .workingColorSpace: sRGB,
                .outputColorSpace: sRGB,
                .highQualityDownsample: true,
                .cacheIntermediates: false,
            ])

            guard let layers = buildStillLayers(source: image, seedKey: seedKey, ciContext: ciContext, colorSpace: sRGB) else {
                return false
            }

            let fps: Int32 = motion == .animated ? animatedFPS : reducedFPS
            let duration: TimeInterval = motion == .animated ? animatedDuration : reducedDuration
            let totalFrames = max(Int((duration * Double(fps)).rounded()), 2)
            let frameDuration = CMTimeValue(timeScale / fps)

            return try writeMP4(outputURL: outputURL) { adaptor, pixelBufferPool, isReadyForMore in
                for frame in 0..<totalFrames {
                    try Task.checkCancellation()
                    while !isReadyForMore() {
                        try Task.checkCancellation()
                        Thread.sleep(forTimeInterval: 0.004)
                    }

                    let appended = autoreleasepool { () -> Bool in
                        guard let pixelBuffer = borrowPixelBuffer(from: pixelBufferPool) else {
                            return false
                        }

                        let progress = motion == .animated && totalFrames > 1
                            ? Double(frame) / Double(totalFrames)
                            : 0
                        guard renderStillFrame(
                            layers: layers,
                            progress: progress,
                            motion: motion,
                            into: pixelBuffer,
                            colorSpace: sRGB
                        ) else {
                            return false
                        }

                        let pts = CMTime(value: CMTimeValue(frame) * frameDuration, timescale: timeScale)
                        return adaptor.append(pixelBuffer, withPresentationTime: pts)
                    }
                    if !appended {
                        return false
                    }
                }
                return true
            }
        }.value
    }

    /// Pre-bakes expensive blurred backdrop & feathered uncropped foreground once per track so the
    /// per-frame loop composites directly in 8-bit BGRA CoreGraphics without CoreImage overhead.
    private static func buildStillLayers(
        source: CGImage,
        seedKey: String,
        ciContext: CIContext,
        colorSpace: CGColorSpace
    ) -> CompositionLayers? {
        let bounds = CGRect(origin: .zero, size: targetSize)
        // Overscan backdrop slightly so seamless motion never reveals canvas boundaries.
        let backdropMargin: CGFloat = 56
        let overscanSize = CGSize(
            width: targetSize.width + backdropMargin * 2,
            height: targetSize.height + backdropMargin * 2
        )
        let overscanBounds = CGRect(origin: .zero, size: overscanSize)

        let sourceCI = CIImage(cgImage: source)
        let pixels = ArtworkPixels(image: source, fittingLongestSide: ArtworkMesh.decodePixels)
        let mesh = pixels.flatMap { ArtworkMesh(pixels: $0, seed: ArtworkMesh.seed(forArtworkURL: seedKey)) }
        let seed = pixels.flatMap(ArtworkSeed.init(pixels:))
        let topLum = seed?.topBandLuminance ?? 0.5
        let accent = seed?.palette(dark: true).accent

        // 1. Dark floor + stretched BitChord ArtworkMesh backdrop (matching Now Playing wash).
        let floorCI = CIImage(color: CIColor(red: 0x12 / 255.0, green: 0x12 / 255.0, blue: 0x12 / 255.0, alpha: 1))
            .cropped(to: overscanBounds)

        let extendedCoverCI = makeExtendedBlurredCover(
            sourceCI: sourceCI,
            targetRect: overscanBounds,
            blurRadius: 42,
            saturation: 1.18,
            brightness: -0.04
        )

        var backdrop = extendedCoverCI.composited(over: floorCI)
        if let meshCG = mesh?.textureImage() {
            let meshCI = stretchAndBlurMesh(meshCG, into: overscanBounds, blurRadius: 28)
            // Blend BitChord's ArtworkMesh progressively across lower 60% for signature wash while keeping
            // natural top-edge cover extension behind the Lock Screen clock.
            if let meshMask = makeVerticalGradientMask(
                size: overscanSize,
                stops: [
                    (0.00, 0.88),
                    (0.38, 0.72),
                    (0.68, 0.28),
                    (1.00, 0.12),
                ],
                colorSpace: colorSpace
            ) {
                let blendedMesh = blendWithMask(foreground: meshCI, background: backdrop, mask: meshMask)
                backdrop = blendedMesh.cropped(to: overscanBounds)
            }
        }

        // Shift overscanned backdrop so center matches targetSize center (origin at -margin, -margin).
        let centeredBackdrop = backdrop.transformed(
            by: CGAffineTransform(translationX: -backdropMargin, y: -backdropMargin)
        )
        // 4. Protect white Lock Screen clock text when the artwork's top band is very light.
        let topScrimAlpha = StatusBarContrast.topBandScrimAlpha(artworkLuminance: topLum) * 0.72
        let topProtectedBackdrop: CIImage
        if topScrimAlpha > 0.01, let topScrim = makeTopContrastScrim(alpha: topScrimAlpha, canvasSize: overscanSize, margin: backdropMargin) {
            topProtectedBackdrop = topScrim.composited(over: centeredBackdrop).cropped(to: CGRect(
                x: -backdropMargin, y: -backdropMargin, width: overscanSize.width, height: overscanSize.height
            ))
        } else {
            topProtectedBackdrop = centeredBackdrop
        }

        let backdropRect = CGRect(
            x: -backdropMargin,
            y: -backdropMargin,
            width: overscanSize.width,
            height: overscanSize.height
        )
        guard let backdropCG = ciContext.createCGImage(topProtectedBackdrop, from: backdropRect) else {
            return nil
        }

        // 2. Uncropped sharp artwork placed with proportion-preserving geometry + feathered seams.
        let placement = artworkPlacement(sourceSize: sourceCI.extent.size, canvasSize: targetSize)
        let scaleX = placement.rect.width / max(sourceCI.extent.width, 1)
        let scaleY = placement.rect.height / max(sourceCI.extent.height, 1)
        let clearCanvas = CIImage(color: .clear).cropped(to: bounds)
        let placedCover = sourceCI
            .transformed(by: CGAffineTransform(
                translationX: -sourceCI.extent.minX,
                y: -sourceCI.extent.minY
            ))
            .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
            .transformed(by: CGAffineTransform(
                translationX: placement.rect.minX,
                y: placement.rect.minY
            ))
            .cropped(to: placement.rect)
            .composited(over: clearCanvas)
            .cropped(to: bounds)

        let fgCropRect = placement.rect.integral.intersection(bounds)
        var bakedForegroundCG: CGImage?
        if !fgCropRect.isEmpty,
           let edgeMask = makeCoverEdgeMask(placement: placement, canvasSize: targetSize, colorSpace: colorSpace) {
            let masked = applyMask(image: placedCover, mask: edgeMask, bounds: bounds)
            bakedForegroundCG = ciContext.createCGImage(masked, from: fgCropRect)
        }

        // 3. Soft adaptive accent radial glow & bottom scrim pre-baked as CGImages.
        let glowCG = accent.flatMap { makeAccentGlowCG(color: $0, canvasSize: targetSize, colorSpace: colorSpace) }
        let bottomScrimCG = makeBottomScrimCG(canvasSize: targetSize)

        return CompositionLayers(
            backdropCG: backdropCG,
            backdropRect: backdropRect,
            foregroundCG: bakedForegroundCG,
            foregroundRect: fgCropRect,
            accentGlowCG: glowCG,
            bottomScrimCG: bottomScrimCG,
            foregroundFocusCenter: CGPoint(x: placement.rect.midX, y: placement.rect.midY)
        )
    }

    private struct ArtworkPlacement {
        enum Kind {
            case squareOrNearSquare
            case wide
            case portrait
        }

        let rect: CGRect
        let kind: Kind
        let topFeather: CGFloat
        let bottomFeather: CGFloat
        let horizontalFeather: CGFloat
    }

    private static func artworkPlacement(sourceSize: CGSize, canvasSize: CGSize) -> ArtworkPlacement {
        let w = max(sourceSize.width, 1)
        let h = max(sourceSize.height, 1)
        let aspect = w / h

        if aspect >= 0.82 && aspect <= 1.22 {
            let drawW = canvasSize.width
            let drawH = min(drawW / aspect, canvasSize.height - 208)
            // Keep upper subject well below the Lock Screen clock (~6.5% down from top) and dissolve
            // the lower ~28% smoothly into the bottom mesh behind Liquid Glass playback controls.
            let originY = max(144, (canvasSize.height - 56) - drawH)
            return ArtworkPlacement(
                rect: CGRect(x: 0, y: originY, width: drawW, height: drawH),
                kind: .squareOrNearSquare,
                topFeather: min(62, drawH * 0.085),
                bottomFeather: min(215, drawH * 0.295),
                horizontalFeather: 0
            )
        } else if aspect > 1.22 {
            // Wide/landscape (e.g. 16:9 YouTube MV covers): preserve 100% horizontal extent.
            let drawW = canvasSize.width
            let drawH = min(drawW / aspect, canvasSize.height * 0.68)
            let midY: CGFloat = canvasSize.height * 0.56
            return ArtworkPlacement(
                rect: CGRect(x: 0, y: midY - drawH * 0.5, width: drawW, height: drawH),
                kind: .wide,
                topFeather: min(76, drawH * 0.19),
                bottomFeather: min(88, drawH * 0.22),
                horizontalFeather: 0
            )
        } else {
            // Portrait source narrower than 3:4 (e.g. 9:16): aspect-fit inside 3:4 without cropping.
            let drawH = canvasSize.height
            let drawW = min(canvasSize.width, drawH * aspect)
            let originX = (canvasSize.width - drawW) * 0.5
            return ArtworkPlacement(
                rect: CGRect(x: originX, y: 0, width: drawW, height: drawH),
                kind: .portrait,
                topFeather: 46,
                bottomFeather: 210,
                horizontalFeather: min(44, (canvasSize.width - drawW) * 0.45 + 28)
            )
        }
    }

    private static func renderStillFrame(
        layers: CompositionLayers,
        progress: Double,
        motion: ImmersiveArtworkMotionMode,
        into pixelBuffer: CVPixelBuffer,
        colorSpace: CGColorSpace
    ) -> Bool {
        guard CVPixelBufferLockBaseAddress(pixelBuffer, []) == kCVReturnSuccess,
              let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            return false
        }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        guard let ctx = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return false
        }

        ctx.interpolationQuality = .medium
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)

        let theta = 2.0 * Double.pi * progress
        let breath = motion == .animated ? 0.5 * (1.0 - cos(theta)) : 0.0
        let swayX = motion == .animated ? sin(theta) : 0.0
        let swayY = motion == .animated ? (cos(theta) - 1.0) : 0.0

        // Backdrop: gentle atmospheric breathing scale + seamless orbital drift, overwriting recycled buffer.
        let bgScale = 1.0 + 0.045 * breath
        ctx.saveGState()
        ctx.setBlendMode(.copy)
        ctx.translateBy(x: center.x + 12.0 * swayX, y: center.y + 8.0 * swayY)
        ctx.scaleBy(x: bgScale, y: bgScale)
        ctx.translateBy(x: -center.x, y: -center.y)
        ctx.draw(layers.backdropCG, in: layers.backdropRect)
        ctx.restoreGState()

        if let glowCG = layers.accentGlowCG, motion == .animated {
            let glowAlpha = 0.08 + 0.06 * breath
            ctx.saveGState()
            ctx.setAlpha(glowAlpha)
            ctx.draw(glowCG, in: bounds.offsetBy(dx: 28.0 * swayX, dy: 18.0 * swayY))
            ctx.restoreGState()
        }

        // Sharp cover layer: subtle <=1.6% breathing scale and gentle float around focus center.
        if let fgCG = layers.foregroundCG, !layers.foregroundRect.isEmpty {
            let fgScale = 1.0 + 0.016 * breath
            let focus = layers.foregroundFocusCenter
            ctx.saveGState()
            ctx.translateBy(x: focus.x, y: focus.y - 3.5 * swayY)
            ctx.scaleBy(x: fgScale, y: fgScale)
            ctx.translateBy(x: -focus.x, y: -focus.y)
            ctx.draw(fgCG, in: layers.foregroundRect)
            ctx.restoreGState()
        }

        // Bottom Lock Screen media card scrim (matches BitChord ArtworkMeshBackdropStyle.scrimStops).
        if let scrimCG = layers.bottomScrimCG {
            ctx.draw(scrimCG, in: bounds)
        }

        return true
    }

    // MARK: - Non-3:4 Canvas Video -> 3:4 Portrait Loop

    private static func renderVideoAdaptation(
        sourceURL: URL,
        seedKey: String,
        motion: ImmersiveArtworkMotionMode,
        outputURL: URL
    ) async throws -> Bool {
        let asset = AVURLAsset(url: sourceURL)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else {
            return false
        }
        let naturalSize = (try? await track.load(.naturalSize)) ?? .zero
        let preferredTransform = (try? await track.load(.preferredTransform)) ?? .identity
        let nominalFPS = (try? await track.load(.nominalFrameRate)) ?? 24
        let assetDuration = (try? await asset.load(.duration)) ?? .zero

        let transformedRect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        let orientedSize = CGSize(width: abs(transformedRect.width), height: abs(transformedRect.height))
        guard orientedSize.width > 0, orientedSize.height > 0 else { return false }

        let targetDuration = motion == .reducedMotion
            ? reducedDuration
            : min(max(assetDuration.seconds.isFinite ? assetDuration.seconds : 6.0, 2.0), maxCanvasVideoDuration)
        let targetFPS: Int32 = motion == .reducedMotion
            ? reducedFPS
            : min(max(Int32(nominalFPS.rounded()), animatedFPS), 24)

        let reader = try AVAssetReader(asset: asset)
        let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        ])
        readerOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(readerOutput) else { return false }
        reader.add(readerOutput)
        guard reader.startReading() else { return false }

        let orientation = cgImageOrientation(for: preferredTransform)
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ciContext = CIContext(options: [
            .workingColorSpace: sRGB,
            .outputColorSpace: sRGB,
            .highQualityDownsample: true,
            .cacheIntermediates: false,
        ])

        var firstBuffer = readerOutput.copyNextSampleBuffer()
        while firstBuffer != nil, CMSampleBufferGetImageBuffer(firstBuffer!) == nil {
            firstBuffer = readerOutput.copyNextSampleBuffer()
        }
        guard let firstBuffer, let firstImage = imageFromSampleBuffer(firstBuffer, orientation: orientation) else {
            reader.cancelReading()
            return false
        }

        // If reducedMotion is active, reuse our still composer on frame 0 so the user sees zero video
        // motion while keeping full-bleed 3:4 artwork framing!
        if motion == .reducedMotion {
            reader.cancelReading()
            if let frame0CG = ciContext.createCGImage(firstImage, from: firstImage.extent) {
                return try await renderStillLoop(
                    image: frame0CG,
                    seedKey: seedKey,
                    motion: .reducedMotion,
                    outputURL: outputURL
                )
            }
            return false
        }

        let bounds = CGRect(origin: .zero, size: targetSize)
        let placement = artworkPlacement(sourceSize: firstImage.extent.size, canvasSize: targetSize)
        let edgeMask = makeCoverEdgeMask(placement: placement, canvasSize: targetSize, colorSpace: sRGB)
        let scrim = makeBottomScrim(canvasSize: targetSize)
        let seedInt = ArtworkMesh.seed(forArtworkURL: seedKey)

        // Pre-compute initial mesh backdrop + keep frame step affordable.
        let totalFrames = max(Int((targetDuration * Double(targetFPS)).rounded()), 2)
        let frameStep = 1.0 / Double(targetFPS)
        let frameDuration = CMTimeValue(timeScale / targetFPS)

        return try await Task.detached(priority: .utility) {
            defer { reader.cancelReading() }
            var currentImage = firstImage
            var nextSample = readerOutput.copyNextSampleBuffer()
            var nextImage = nextSample.flatMap { imageFromSampleBuffer($0, orientation: orientation) }
            var nextPTS = nextSample.map { CMSampleBufferGetPresentationTimeStamp($0).seconds } ?? .infinity
            var cachedBackdrop: CIImage?
            var lastBackdropFrame = -100

            return try writeMP4(outputURL: outputURL) { adaptor, pixelBufferPool, isReadyForMore in
                for frame in 0..<totalFrames {
                    try Task.checkCancellation()
                    while !isReadyForMore() {
                        try Task.checkCancellation()
                        Thread.sleep(forTimeInterval: 0.004)
                    }

                    let targetTime = Double(frame) * frameStep
                    while targetTime >= nextPTS, let advanced = nextImage {
                        currentImage = advanced
                        nextSample = readerOutput.copyNextSampleBuffer()
                        nextImage = nextSample.flatMap { imageFromSampleBuffer($0, orientation: orientation) }
                        nextPTS = nextSample.map { CMSampleBufferGetPresentationTimeStamp($0).seconds } ?? .infinity
                    }

                    // Refresh the blurred mesh backdrop ~4 times/sec instead of every frame for fast encoding.
                    if cachedBackdrop == nil || frame - lastBackdropFrame >= max(Int(targetFPS) / 4, 1) {
                        lastBackdropFrame = frame
                        cachedBackdrop = buildFastVideoBackdrop(
                            frameCI: currentImage,
                            bounds: bounds,
                            seed: seedInt,
                            ciContext: ciContext,
                            colorSpace: sRGB
                        )
                    }

                    let appended = autoreleasepool { () -> Bool in
                        guard let pixelBuffer = borrowPixelBuffer(from: pixelBufferPool) else {
                            return false
                        }

                        let scaleX = placement.rect.width / max(currentImage.extent.width, 1)
                        let scaleY = placement.rect.height / max(currentImage.extent.height, 1)
                        let clearCanvas = CIImage(color: .clear).cropped(to: bounds)
                        let placed = currentImage
                            .transformed(by: CGAffineTransform(
                                translationX: -currentImage.extent.minX,
                                y: -currentImage.extent.minY
                            ))
                            .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
                            .transformed(by: CGAffineTransform(
                                translationX: placement.rect.minX,
                                y: placement.rect.minY
                            ))
                            .cropped(to: placement.rect)
                            .composited(over: clearCanvas)
                            .cropped(to: bounds)

                        var composited = cachedBackdrop ?? CIImage(color: .black).cropped(to: bounds)
                        if let edgeMask {
                            let masked = applyMask(image: placed, mask: edgeMask, bounds: bounds)
                            composited = masked.composited(over: composited)
                        } else {
                            composited = placed.composited(over: composited)
                        }
                        if let scrim {
                            composited = scrim.composited(over: composited)
                        }
                        composited = composited.cropped(to: bounds)

                        ciContext.render(composited, to: pixelBuffer, bounds: bounds, colorSpace: sRGB)
                        let pts = CMTime(value: CMTimeValue(frame) * frameDuration, timescale: timeScale)
                        return adaptor.append(pixelBuffer, withPresentationTime: pts)
                    }
                    if !appended {
                        return false
                    }
                }
                return true
            }
        }.value
    }

    // MARK: - CoreImage & AVAssetWriter Helpers

    private static func makeExtendedBlurredCover(
        sourceCI: CIImage,
        targetRect: CGRect,
        blurRadius: Double,
        saturation: Double,
        brightness: Double
    ) -> CIImage {
        let srcSize = sourceCI.extent.size
        let fillScale = max(targetRect.width / max(srcSize.width, 1), targetRect.height / max(srcSize.height, 1))
        let drawW = srcSize.width * fillScale
        let drawH = srcSize.height * fillScale
        let originX = targetRect.midX - drawW * 0.5
        let originY = targetRect.midY - drawH * 0.5

        var img = sourceCI
            .transformed(by: CGAffineTransform(translationX: -sourceCI.extent.minX, y: -sourceCI.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: fillScale, y: fillScale))
            .transformed(by: CGAffineTransform(translationX: originX, y: originY))
            .clampedToExtent()

        if let controls = CIFilter(name: "CIColorControls") {
            controls.setValue(img, forKey: kCIInputImageKey)
            controls.setValue(saturation, forKey: kCIInputSaturationKey)
            controls.setValue(brightness, forKey: kCIInputBrightnessKey)
            controls.setValue(1.03, forKey: kCIInputContrastKey)
            if let out = controls.outputImage { img = out }
        }
        if let blur = CIFilter(name: "CIGaussianBlur") {
            blur.setValue(img, forKey: kCIInputImageKey)
            blur.setValue(blurRadius, forKey: kCIInputRadiusKey)
            if let out = blur.outputImage { img = out }
        }
        return img.cropped(to: targetRect)
    }

    private static func stretchAndBlurMesh(
        _ meshCG: CGImage,
        into bounds: CGRect,
        blurRadius: Double
    ) -> CIImage {
        let meshCI = CIImage(cgImage: meshCG)
        let sx = bounds.width / max(meshCI.extent.width, 1)
        let sy = bounds.height / max(meshCI.extent.height, 1)
        var stretched = meshCI
            .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            .clampedToExtent()
        if let blur = CIFilter(name: "CIGaussianBlur") {
            blur.setValue(stretched, forKey: kCIInputImageKey)
            blur.setValue(blurRadius, forKey: kCIInputRadiusKey)
            if let out = blur.outputImage { stretched = out }
        }
        return stretched.cropped(to: bounds)
    }

    private static func buildFastVideoBackdrop(
        frameCI: CIImage,
        bounds: CGRect,
        seed: Int32,
        ciContext: CIContext,
        colorSpace: CGColorSpace
    ) -> CIImage {
        let blurred = makeExtendedBlurredCover(
            sourceCI: frameCI,
            targetRect: bounds,
            blurRadius: 36,
            saturation: 1.18,
            brightness: -0.05
        )
        let thumbRect = CGRect(x: 0, y: 0, width: 64, height: 64)
        let thumbScaleX = thumbRect.width / max(frameCI.extent.width, 1)
        let thumbScaleY = thumbRect.height / max(frameCI.extent.height, 1)
        let thumb = frameCI
            .transformed(by: CGAffineTransform(translationX: -frameCI.extent.minX, y: -frameCI.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: thumbScaleX, y: thumbScaleY))
        if let cg = ciContext.createCGImage(thumb, from: thumbRect),
           let pixels = ArtworkPixels(image: cg, fittingLongestSide: 64),
           let mesh = ArtworkMesh(pixels: pixels, seed: seed),
           let meshCG = mesh.textureImage(),
           let mask = makeVerticalGradientMask(
               size: bounds.size,
               stops: [(0.0, 0.85), (0.4, 0.65), (0.8, 0.2), (1.0, 0.1)],
               colorSpace: colorSpace
           ) {
            let meshCI = stretchAndBlurMesh(meshCG, into: bounds, blurRadius: 24)
            let blended = blendWithMask(foreground: meshCI, background: blurred, mask: mask).cropped(to: bounds)
            if let baked = ciContext.createCGImage(blended, from: bounds) {
                return CIImage(cgImage: baked)
            }
            return blended
        }
        if let baked = ciContext.createCGImage(blurred, from: bounds) {
            return CIImage(cgImage: baked)
        }
        return blurred
    }

    /// Creates an RGBA edge-feather mask for the sharp uncropped artwork placement.
    private static func makeCoverEdgeMask(
        placement: ArtworkPlacement,
        canvasSize: CGSize,
        colorSpace: CGColorSpace
    ) -> CIImage? {
        let w = Int(canvasSize.width)
        let h = Int(canvasSize.height)
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.clear(CGRect(origin: .zero, size: canvasSize))

        // CGContext matches bottom-left origin of CIImage cleanly.
        let rect = placement.rect
        let rMinY = max(rect.minY, 0)
        let rMaxY = min(rect.maxY, canvasSize.height)
        guard rMaxY > rMinY else { return nil }

        // Normalized locations along canvas Y: 0 (bottom) -> 1 (top).
        let bottomLoc = rMinY / canvasSize.height
        let bottomSolid = min(rMaxY, rMinY + placement.bottomFeather) / canvasSize.height
        let topSolid = max(rMinY, rMaxY - placement.topFeather) / canvasSize.height
        let topLoc = rMaxY / canvasSize.height

        var stops: [(CGFloat, CGFloat)] = []
        if bottomLoc > 0 { stops.append((0.0, 0.0)) }
        if bottomSolid > bottomLoc {
            let midB = bottomLoc + (bottomSolid - bottomLoc) * 0.55
            stops.append((bottomLoc, 0.0))
            stops.append((midB, 0.45))
            stops.append((bottomSolid, 1.0))
        } else {
            stops.append((bottomLoc, 1.0))
        }
        if topSolid < topLoc {
            let midT = topSolid + (topLoc - topSolid) * 0.45
            stops.append((topSolid, 1.0))
            stops.append((midT, 0.55))
            stops.append((topLoc, 0.0))
        } else {
            stops.append((topLoc, 1.0))
        }
        if topLoc < 1.0 { stops.append((1.0, 0.0)) }

        let cgColors = stops.map {
            CGColor(colorSpace: colorSpace, components: [1, 1, 1, $0.1]) ?? CGColor(gray: $0.1, alpha: $0.1)
        } as CFArray
        let locations = stops.map(\.0)
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: cgColors, locations: locations) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: 0, y: canvasSize.height),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        // For narrow portrait sources (e.g. 9:16), intersect horizontal edge feathers cleanly.
        if placement.horizontalFeather > 0 {
            let hStops: [(CGFloat, CGFloat)] = [
                (0.0, 0.0),
                (max(0, rect.minX) / canvasSize.width, 0.0),
                (min(canvasSize.width, rect.minX + placement.horizontalFeather) / canvasSize.width, 1.0),
                (max(0, rect.maxX - placement.horizontalFeather) / canvasSize.width, 1.0),
                (min(canvasSize.width, rect.maxX) / canvasSize.width, 0.0),
                (1.0, 0.0),
            ]
            let hColors = hStops.map {
                CGColor(colorSpace: colorSpace, components: [1, 1, 1, $0.1]) ?? CGColor(gray: $0.1, alpha: $0.1)
            } as CFArray
            if let hGrad = CGGradient(colorsSpace: colorSpace, colors: hColors, locations: hStops.map(\.0)) {
                ctx.setBlendMode(.destinationIn)
                ctx.drawLinearGradient(
                    hGrad,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: canvasSize.width, y: 0),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            }
        }

        return ctx.makeImage().map(CIImage.init(cgImage:))
    }

    private static func makeVerticalGradientMask(
        size: CGSize,
        stops: [(CGFloat, CGFloat)],
        colorSpace: CGColorSpace
    ) -> CIImage? {
        let w = 1
        let h = Int(size.height)
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let cgColors = stops.map {
            CGColor(colorSpace: colorSpace, components: [$0.1, $0.1, $0.1, 1.0]) ?? CGColor(gray: $0.1, alpha: 1.0)
        } as CFArray
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: cgColors, locations: stops.map(\.0)) {
            ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: CGFloat(h)), options: [])
        }
        guard let img = ctx.makeImage() else { return nil }
        return CIImage(cgImage: img).transformed(by: CGAffineTransform(scaleX: size.width, y: 1))
    }

    private static func makeAccentGlowCG(
        color: ThemeColor,
        canvasSize: CGSize,
        colorSpace: CGColorSpace
    ) -> CGImage? {
        let w = Int(canvasSize.width)
        let h = Int(canvasSize.height)
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.clear(CGRect(origin: .zero, size: canvasSize))
        let r = CGFloat((color.argb >> 16) & 0xFF) / 255.0
        let g = CGFloat((color.argb >> 8) & 0xFF) / 255.0
        let b = CGFloat(color.argb & 0xFF) / 255.0
        let center = CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.28)
        let radius = canvasSize.width * 0.72
        let cgColors = [
            CGColor(colorSpace: colorSpace, components: [r, g, b, 1.0]) ?? CGColor(gray: 1, alpha: 1),
            CGColor(colorSpace: colorSpace, components: [r, g, b, 0.0]) ?? CGColor(gray: 0, alpha: 0),
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: cgColors, locations: [0, 1]) {
            ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
        }
        return ctx.makeImage()
    }

    private static func makeBottomScrimCG(canvasSize: CGSize) -> CGImage? {
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let h = Int(canvasSize.height)
        guard let ctx = CGContext(
            data: nil,
            width: 1,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: sRGB,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let stops: [(CGFloat, CGFloat)] = [
            (0.00, 0.30),
            (0.22, 0.14),
            (0.42, 0.02),
            (0.86, 0.00),
            (1.00, 0.16),
        ]
        let cgColors = stops.map {
            CGColor(colorSpace: sRGB, components: [0, 0, 0, $0.1]) ?? CGColor(gray: 0, alpha: $0.1)
        } as CFArray
        if let gradient = CGGradient(colorsSpace: sRGB, colors: cgColors, locations: stops.map(\.0)) {
            ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: canvasSize.height), options: [])
        }
        return ctx.makeImage()
    }

    private static func makeBottomScrim(canvasSize: CGSize) -> CIImage? {
        guard let img = makeBottomScrimCG(canvasSize: canvasSize) else { return nil }
        return CIImage(cgImage: img).transformed(by: CGAffineTransform(scaleX: canvasSize.width, y: 1))
    }

    private static func makeTopContrastScrim(alpha: Double, canvasSize: CGSize, margin: CGFloat) -> CIImage? {
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let h = Int(canvasSize.height)
        guard let ctx = CGContext(
            data: nil,
            width: 1,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: sRGB,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let stops: [(CGFloat, CGFloat)] = [
            (0.00, 0.0),
            (0.76, 0.0),
            (0.89, alpha * 0.45),
            (1.00, alpha),
        ]
        let cgColors = stops.map {
            CGColor(colorSpace: sRGB, components: [0, 0, 0, $0.1]) ?? CGColor(gray: 0, alpha: $0.1)
        } as CFArray
        if let gradient = CGGradient(colorsSpace: sRGB, colors: cgColors, locations: stops.map(\.0)) {
            ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: canvasSize.height), options: [])
        }
        guard let img = ctx.makeImage() else { return nil }
        return CIImage(cgImage: img)
            .transformed(by: CGAffineTransform(scaleX: canvasSize.width, y: 1))
            .transformed(by: CGAffineTransform(translationX: -margin, y: -margin))
    }

    private static func blendWithMask(foreground: CIImage, background: CIImage, mask: CIImage) -> CIImage {
        guard let filter = CIFilter(name: "CIBlendWithMask") else { return foreground }
        filter.setValue(foreground, forKey: kCIInputImageKey)
        filter.setValue(background, forKey: kCIInputBackgroundImageKey)
        filter.setValue(mask, forKey: kCIInputMaskImageKey)
        return filter.outputImage ?? foreground
    }

    private static func applyMask(image: CIImage, mask: CIImage, bounds: CGRect) -> CIImage {
        let clear = CIImage(color: .clear).cropped(to: bounds)
        guard let filter = CIFilter(name: "CIBlendWithAlphaMask") else { return image }
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(clear, forKey: kCIInputBackgroundImageKey)
        filter.setValue(mask, forKey: kCIInputMaskImageKey)
        return filter.outputImage ?? image
    }

    private static func writeMP4(
        outputURL: URL,
        encode: (AVAssetWriterInputPixelBufferAdaptor, CVPixelBufferPool?, () -> Bool) throws -> Bool
    ) throws -> Bool {
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(targetSize.width),
            AVVideoHeightKey: Int(targetSize.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 1_800_000,
                AVVideoMaxKeyFrameIntervalKey: 30,
                AVVideoAllowFrameReorderingKey: false,
            ],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false

        let pixelAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: Int(targetSize.width),
            kCVPixelBufferHeightKey as String: Int(targetSize.height),
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: pixelAttrs
        )
        guard writer.canAdd(input) else { return false }
        writer.add(input)
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)

        let success = try encode(adaptor, adaptor.pixelBufferPool) {
            writer.status == .writing && input.isReadyForMoreMediaData
        }
        input.markAsFinished()
        guard success, writer.status == .writing else {
            writer.cancelWriting()
            return false
        }

        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting { sem.signal() }
        sem.wait()
        if writer.status != .completed {
            logger.debug("Immersive artwork encode failed: \(String(describing: writer.error), privacy: .public)")
            return false
        }
        return true
    }

    private static func borrowPixelBuffer(from pool: CVPixelBufferPool?) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        if let pool {
            let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
            if status == kCVReturnSuccess, let buffer {
                return buffer
            }
        }
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ]
        CVPixelBufferCreate(
            kCFAllocatorDefault,
            Int(targetSize.width),
            Int(targetSize.height),
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &buffer
        )
        return buffer
    }

    private static func imageFromSampleBuffer(
        _ sample: CMSampleBuffer,
        orientation: CGImagePropertyOrientation
    ) -> CIImage? {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { return nil }
        return CIImage(cvPixelBuffer: pixelBuffer).oriented(orientation)
    }

    private static func cgImageOrientation(for transform: CGAffineTransform) -> CGImagePropertyOrientation {
        if transform.a == 0 && transform.b == 1.0 && transform.c == -1.0 && transform.d == 0 {
            return .right
        }
        if transform.a == 0 && transform.b == -1.0 && transform.c == 1.0 && transform.d == 0 {
            return .left
        }
        if transform.a == -1.0 && transform.b == 0 && transform.c == 0 && transform.d == -1.0 {
            return .down
        }
        return .up
    }
}
