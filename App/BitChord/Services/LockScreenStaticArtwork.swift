import AVFoundation
import BitChordCore
import CoreGraphics
import CoreImage
import Playback
import Theming
import UIKit

/// Prepares static high-resolution Lock Screen artwork for `MPMediaItemPropertyArtwork`.
///
/// iOS restricts static `MPMediaItemPropertyArtwork` (`MPMediaItemArtwork`) to the system's
/// native rounded-square Lock Screen card container (with no public API for static edge-to-edge
/// 3:4 layout without providing a video asset under `MPNowPlayingInfoProperty3x4AnimatedArtwork`).
/// Within that native square container:
/// - Square covers are delivered upright at full player resolution
///   (up to `ArtworkSize.player` = 1200 px) with zero cropping, stretching, or border padding.
/// - Non-square covers (e.g. `16:9` YouTube thumbnails) are placed uncropped and extended into
///   a static `1080x1080` Big-Player-style composition (`ArtworkMesh` + blurred extended backdrop
///   + natural lower-edge blend) so the original cover is never cropped or distorted.
enum LockScreenStaticArtwork {
    static let nonSquareCanvasSide: CGFloat = 1080

    private static let preparedCache: NSCache<NSString, CGImageBox> = {
        let cache = NSCache<NSString, CGImageBox>()
        cache.countLimit = 24
        return cache
    }()

    /// Wrapper so CoreGraphics `CGImage` stays type-safe inside `NSCache` while `Sendable`.
    private final class CGImageBox: NSObject, @unchecked Sendable {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    // MARK: - Resolution & Immediate Track-Switch Cache Hit

    /// Synchronous RAM-only hit during `publishNowPlaying()` so track switches update Lock Screen
    /// artwork and iOS backdrop accent colours without a `nil`-artwork frame.
    @MainActor
    static func syncImage(for item: PlayableItem) -> CGImage? {
        let cacheKey = cacheKey(for: item)
        if let hit = preparedCache.object(forKey: cacheKey as NSString) {
            return hit.image
        }
        guard let url = item.artworkURL,
              let memory = ArtworkImageCache.shared.memoryImage(for: url) else {
            return nil
        }
        guard let cg = uprightCGImage(from: memory) else { return nil }
        // A rectangular cover needs the same asynchronous square composition as other non-square artwork.
        // Only an already square image can take this fast path without losing the artwork at the edges.
        guard cg.width == cg.height else { return nil }
        let ready = capResolution(cg, maxSide: ArtworkSize.player)
        preparedCache.setObject(CGImageBox(ready), forKey: cacheKey as NSString)
        return ready
    }

    /// Resolves high-resolution static artwork asynchronously across `ArtworkImageCache`
    /// (RAM/disk/HTTP), fallback URL sizes, SMB/WebDAV remote covers, and embedded audio tags.
    static func resolveImage(
        for item: PlayableItem,
        remoteArtworkResolver: (@Sendable (Song) async -> URL?)? = nil
    ) async -> CGImage? {
        let key = cacheKey(for: item)
        if let hit = preparedCache.object(forKey: key as NSString) {
            return hit.image
        }

        var sourceImage: UIImage?
        if let url = item.artworkURL {
            sourceImage = await loadImage(at: url)
        }
        if sourceImage == nil, let song = item.song {
            for candidate in fallbackURLs(for: song, skipping: item.artworkURL) {
                if let img = await loadImage(at: candidate) {
                    sourceImage = img
                    break
                }
            }
            if sourceImage == nil, let remote = await remoteArtworkResolver?(song) {
                sourceImage = await loadImage(at: remote)
            }
        }
        if sourceImage == nil, let localAudio = localAudioFileURL(for: item) {
            sourceImage = await extractEmbeddedArtwork(from: localAudio)
        }

        guard let sourceImage,
              let prepared = prepare(sourceImage, seedKey: key) else {
            return nil
        }
        preparedCache.setObject(CGImageBox(prepared), forKey: key as NSString)
        return prepared
    }

    /// Pre-composes non-square covers on a background task while neighbor artwork warms so skipping
    /// tracks hits `syncImage(for:)` immediately.
    static func prewarm(
        song: Song,
        remoteArtworkResolver: (@Sendable (Song) async -> URL?)? = nil
    ) async {
        let primary = song.artworkURL(at: ArtworkSize.player) ?? song.artworkURL(at: ArtworkSize.lockScreen)
        let key = cacheKey(url: primary, itemID: song.id)
        if preparedCache.object(forKey: key as NSString) != nil { return }

        var raw: UIImage?
        if let primary {
            raw = await loadImage(at: primary)
        }
        if raw == nil, let remote = await remoteArtworkResolver?(song) {
            raw = await loadImage(at: remote)
        }
        guard let raw, let prepared = prepare(raw, seedKey: key) else { return }
        preparedCache.setObject(CGImageBox(prepared), forKey: key as NSString)
    }

    // MARK: - Big Player Static Square Composition

    /// Formats `image` into a static upright `CGImage` for `MPMediaItemArtwork`:
    /// - Square covers are preserved uncropped and normalized to at most 1200 px.
    /// - Non-square covers are placed uncropped over BitChord's blurred cover + `ArtworkMesh`
    ///   backdrop with soft lower-edge blending so iOS's 1:1 Lock Screen card never crops them.
    static func prepare(_ image: UIImage, seedKey: String) -> CGImage? {
        guard let upright = uprightCGImage(from: image),
              upright.width > 0, upright.height > 0 else {
            return nil
        }
        if upright.width == upright.height {
            return capResolution(upright, maxSide: ArtworkSize.player)
        }
        // If CoreImage cannot compose the backdrop, still publish the original static cover.
        return composeFrame(from: upright, seedKey: seedKey, size: CGSize(width: nonSquareCanvasSide, height: nonSquareCanvasSide))
            ?? capResolution(upright, maxSide: ArtworkSize.player)
    }

    /// 3:4 still composition used only by the optional system portrait-artwork offer.
    /// The existing square cover remains the normal Now Playing fallback.
    static let portraitCanvasSize = CGSize(width: 1080, height: 1440)

    static func preparePortrait(_ source: CGImage, seedKey: String) -> CGImage? {
        composeFrame(from: source, seedKey: seedKey, size: portraitCanvasSize)
    }

    private static func composeFrame(from source: CGImage, seedKey: String, size: CGSize) -> CGImage? {
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ciContext = CIContext(options: [
            .workingColorSpace: sRGB,
            .outputColorSpace: sRGB,
            .highQualityDownsample: true,
            .cacheIntermediates: false,
        ])

        let bounds = CGRect(origin: .zero, size: size)
        let canvasSize = bounds.size
        let sourceCI = CIImage(cgImage: source)

        let pixels = ArtworkPixels(image: source, fittingLongestSide: ArtworkMesh.decodePixels)
        let mesh = pixels.flatMap { ArtworkMesh(pixels: $0, seed: ArtworkMesh.seed(forArtworkURL: seedKey)) }

        // 1. Floor + stretched blurred cover extension matching Big Player colour backdrop.
        let floorCI = CIImage(color: CIColor(red: 0x12 / 255.0, green: 0x12 / 255.0, blue: 0x12 / 255.0, alpha: 1))
            .cropped(to: bounds)
        let extendedCoverCI = makeExtendedBlurredCover(
            sourceCI: sourceCI,
            targetRect: bounds,
            blurRadius: 38,
            saturation: 1.14,
            brightness: -0.04
        )
        var backdrop = extendedCoverCI.composited(over: floorCI).cropped(to: bounds)

        if let meshCG = mesh?.textureImage() {
            let meshCI = stretchAndBlurMesh(meshCG, into: bounds, blurRadius: 24)
            if let meshMask = makeVerticalGradientMask(
                size: canvasSize,
                stops: [
                    (0.00, 0.88),
                    (0.40, 0.68),
                    (0.74, 0.24),
                    (1.00, 0.12),
                ],
                colorSpace: sRGB
            ) {
                backdrop = blendWithMask(foreground: meshCI, background: backdrop, mask: meshMask).cropped(to: bounds)
            }
        }

        // 2. Uncropped original cover fitted symmetrically with slight upper poise matching Big Player.
        let placement = artworkRectAndFeather(sourceSize: sourceCI.extent.size, canvasSize: canvasSize)
        let scaleX = placement.rect.width / max(sourceCI.extent.width, 1)
        let scaleY = placement.rect.height / max(sourceCI.extent.height, 1)
        let clear = CIImage(color: .clear).cropped(to: bounds)
        let placedCover = sourceCI
            .transformed(by: CGAffineTransform(translationX: -sourceCI.extent.minX, y: -sourceCI.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
            .transformed(by: CGAffineTransform(translationX: placement.rect.minX, y: placement.rect.minY))
            .cropped(to: placement.rect)
            .composited(over: clear)
            .cropped(to: bounds)

        var composed = backdrop
        if let edgeMask = makeCoverEdgeMask(placement: placement, canvasSize: canvasSize, colorSpace: sRGB) {
            let masked = applyMask(image: placedCover, mask: edgeMask, bounds: bounds)
            composed = masked.composited(over: composed).cropped(to: bounds)
        } else {
            composed = placedCover.composited(over: composed).cropped(to: bounds)
        }

        if let scrim = makeSubtleBottomScrim(canvasSize: canvasSize, colorSpace: sRGB) {
            composed = scrim.composited(over: composed).cropped(to: bounds)
        }

        return ciContext.createCGImage(composed, from: bounds)
    }

    // MARK: - Placement & Blending Helpers

    struct Placement {
        let rect: CGRect
        let topFeather: CGFloat
        let bottomFeather: CGFloat
        let horizontalFeather: CGFloat
    }

    static func artworkRectAndFeather(sourceSize: CGSize, canvasSize: CGSize) -> Placement {
        let w = max(sourceSize.width, 1)
        let h = max(sourceSize.height, 1)
        let aspect = w / h
        if aspect >= canvasSize.width / max(canvasSize.height, 1) {
            // Wide landscape (e.g. 16:9): full width, uncropped, blended cleanly into top & lower mesh.
            let drawW = canvasSize.width
            let drawH = drawW / aspect
            // Keep the slight upper bias for wide covers, but never let nearly-square covers
            // extend past the top of the canvas. Feather only into real background space.
            let midY = min(canvasSize.height - drawH * 0.5, max(drawH * 0.5, canvasSize.height * 0.54))
            let rect = CGRect(x: 0, y: midY - drawH * 0.5, width: drawW, height: drawH)
            return Placement(
                rect: rect,
                topFeather: min(52, drawH * 0.14, max(0, canvasSize.height - rect.maxY)),
                bottomFeather: min(115, drawH * 0.24, max(0, rect.minY)),
                horizontalFeather: 0
            )
        } else {
            // Tall portrait: full height, uncropped horizontal bounds, feathered sides & lower dissolve.
            let drawH = canvasSize.height
            let drawW = drawH * aspect
            let originX = (canvasSize.width - drawW) * 0.5
            return Placement(
                rect: CGRect(x: originX, y: 0, width: drawW, height: drawH),
                topFeather: 28,
                bottomFeather: min(160, drawH * 0.18),
                horizontalFeather: min(44, (canvasSize.width - drawW) * 0.45 + 24)
            )
        }
    }

    private static func makeExtendedBlurredCover(
        sourceCI: CIImage,
        targetRect: CGRect,
        blurRadius: CGFloat,
        saturation: CGFloat,
        brightness: CGFloat
    ) -> CIImage {
        let src = sourceCI.extent
        let scale = max(targetRect.width / max(src.width, 1), targetRect.height / max(src.height, 1)) * 1.06
        let scaledW = src.width * scale
        let scaledH = src.height * scale
        let offsetX = targetRect.midX - scaledW * 0.5 - src.minX * scale
        let offsetY = targetRect.midY - scaledH * 0.5 - src.minY * scale

        let fitted = sourceCI
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: offsetX, y: offsetY))

        let clamped = fitted.clampedToExtent()
        let blurred = clamped.applyingGaussianBlur(sigma: blurRadius).cropped(to: targetRect)

        guard let colorFilter = CIFilter(name: "CIColorControls") else { return blurred }
        colorFilter.setValue(blurred, forKey: kCIInputImageKey)
        colorFilter.setValue(saturation, forKey: kCIInputSaturationKey)
        colorFilter.setValue(brightness, forKey: kCIInputBrightnessKey)
        return (colorFilter.outputImage ?? blurred).cropped(to: targetRect)
    }

    private static func stretchAndBlurMesh(_ meshCG: CGImage, into rect: CGRect, blurRadius: CGFloat) -> CIImage {
        let meshCI = CIImage(cgImage: meshCG)
        let sx = rect.width / max(meshCI.extent.width, 1)
        let sy = rect.height / max(meshCI.extent.height, 1)
        let scaled = meshCI
            .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
        return scaled.clampedToExtent().applyingGaussianBlur(sigma: blurRadius).cropped(to: rect)
    }

    private static func makeCoverEdgeMask(
        placement: Placement,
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
        let rect = placement.rect
        let rMinY = max(rect.minY, 0)
        let rMaxY = min(rect.maxY, canvasSize.height)
        guard rMaxY > rMinY else { return nil }

        let bottomLoc = rMinY / canvasSize.height
        let bottomSolid = min(rMaxY, rMinY + placement.bottomFeather) / canvasSize.height
        let topSolid = max(rMinY, rMaxY - placement.topFeather) / canvasSize.height
        let topLoc = rMaxY / canvasSize.height

        var stops: [(CGFloat, CGFloat)] = []
        if bottomLoc > 0 { stops.append((0.0, 0.0)) }
        if bottomSolid > bottomLoc {
            let midB = bottomLoc + (bottomSolid - bottomLoc) * 0.52
            stops.append((bottomLoc, 0.0))
            stops.append((midB, 0.62))
            stops.append((bottomSolid, 1.0))
        } else {
            stops.append((bottomLoc, 1.0))
        }
        if topLoc > topSolid {
            stops.append((topSolid, 1.0))
            stops.append((topLoc, 0.0))
        } else {
            stops.append((topLoc, 1.0))
        }
        if topLoc < 1 { stops.append((1.0, 0.0)) }

        let cgColors = stops.map {
            CGColor(colorSpace: colorSpace, components: [1, 1, 1, $0.1]) ?? CGColor(gray: 1, alpha: $0.1)
        } as CFArray
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: cgColors, locations: stops.map(\.0)) {
            ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: canvasSize.height), options: [])
        }

        if placement.horizontalFeather > 0, let verticalCG = ctx.makeImage() {
            let xLeft = max(rect.minX, 0) / canvasSize.width
            let xLeftSolid = min(rect.maxX, rect.minX + placement.horizontalFeather) / canvasSize.width
            let xRightSolid = max(rect.minX, rect.maxX - placement.horizontalFeather) / canvasSize.width
            let xRight = min(rect.maxX, canvasSize.width) / canvasSize.width

            var hStops: [(CGFloat, CGFloat)] = []
            if xLeft > 0 { hStops.append((0.0, 0.0)) }
            hStops.append((xLeft, 0.0))
            if xLeftSolid > xLeft { hStops.append((xLeftSolid, 1.0)) }
            if xRightSolid > xLeftSolid { hStops.append((xRightSolid, 1.0)) }
            hStops.append((xRight, 0.0))
            if xRight < 1 { hStops.append((1.0, 0.0)) }

            ctx.saveGState()
            ctx.setBlendMode(.destinationIn)
            let hColors = hStops.map {
                CGColor(colorSpace: colorSpace, components: [1, 1, 1, $0.1]) ?? CGColor(gray: 1, alpha: $0.1)
            } as CFArray
            if let hGrad = CGGradient(colorsSpace: colorSpace, colors: hColors, locations: hStops.map(\.0)) {
                ctx.drawLinearGradient(hGrad, start: .zero, end: CGPoint(x: canvasSize.width, y: 0), options: [])
            }
            ctx.restoreGState()
            _ = verticalCG
        }

        return ctx.makeImage().map(CIImage.init(cgImage:))
    }

    private static func makeVerticalGradientMask(
        size: CGSize,
        stops: [(CGFloat, CGFloat)],
        colorSpace: CGColorSpace
    ) -> CIImage? {
        let h = max(Int(size.height), 1)
        guard let ctx = CGContext(
            data: nil,
            width: 1,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let cgColors = stops.map {
            CGColor(colorSpace: colorSpace, components: [$0.1, $0.1, $0.1, 1.0]) ?? CGColor(gray: $0.1, alpha: 1.0)
        } as CFArray
        if let grad = CGGradient(colorsSpace: colorSpace, colors: cgColors, locations: stops.map(\.0)) {
            ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: CGFloat(h)), options: [])
        }
        return ctx.makeImage().map { CIImage(cgImage: $0).transformed(by: CGAffineTransform(scaleX: size.width, y: 1)) }
    }

    private static func makeSubtleBottomScrim(canvasSize: CGSize, colorSpace: CGColorSpace) -> CIImage? {
        let h = max(Int(canvasSize.height), 1)
        guard let ctx = CGContext(
            data: nil,
            width: 1,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let stops: [(CGFloat, CGFloat)] = [
            (0.00, 0.22),
            (0.24, 0.08),
            (0.88, 0.00),
            (1.00, 0.10),
        ]
        let cgColors = stops.map {
            CGColor(colorSpace: colorSpace, components: [0, 0, 0, $0.1]) ?? CGColor(gray: 0, alpha: $0.1)
        } as CFArray
        if let grad = CGGradient(colorsSpace: colorSpace, colors: cgColors, locations: stops.map(\.0)) {
            ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: canvasSize.height), options: [])
        }
        return ctx.makeImage().map { CIImage(cgImage: $0).transformed(by: CGAffineTransform(scaleX: canvasSize.width, y: 1)) }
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

    // MARK: - Source Image & Embedded Cover Loading

    private static func cacheKey(for item: PlayableItem) -> String {
        cacheKey(url: item.artworkURL, itemID: item.id)
    }

    private static func cacheKey(url: URL?, itemID: String) -> String {
        if let url { return url.absoluteString }
        return "item:\(itemID)"
    }

    private static func fallbackURLs(for song: Song, skipping primary: URL?) -> [URL] {
        var candidates: [URL] = []
        if let card = song.artworkURL(at: ArtworkSize.lockScreen), card != primary {
            candidates.append(card)
        }
        if let raw = song.thumbnailUrl.flatMap(URL.init(string:)), raw != primary, !candidates.contains(raw) {
            candidates.append(raw)
        }
        if let local = song.localUri.flatMap(URL.init(string:)), local.isFileURL,
           let siblingCover = findLocalSiblingCover(near: local), siblingCover != primary {
            candidates.append(siblingCover)
        }
        return candidates
    }

    private static func findLocalSiblingCover(near audioURL: URL) -> URL? {
        let folder = audioURL.deletingLastPathComponent()
        for name in ["cover.jpg", "cover.png", "folder.jpg", "folder.png"] {
            let candidate = folder.appending(path: name)
            if FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
                return candidate
            }
        }
        return nil
    }

    private static func localAudioFileURL(for item: PlayableItem) -> URL? {
        if let file = item.fileURL, file.isFileURL {
            return file
        }
        if let raw = item.song?.localUri, let url = URL(string: raw), url.isFileURL {
            return url
        }
        if let raw = item.song?.localUri, FileManager.default.fileExists(atPath: raw) {
            return URL(fileURLWithPath: raw)
        }
        return nil
    }

    private static func loadImage(at url: URL) async -> UIImage? {
        if url.isFileURL {
            return UIImage(contentsOfFile: url.path(percentEncoded: false))
        }
        return await ArtworkImageCache.shared.image(for: url)
    }

    private static func extractEmbeddedArtwork(from audioURL: URL) async -> UIImage? {
        let asset = AVURLAsset(url: audioURL)
        if let common = try? await asset.load(.commonMetadata) {
            for item in common where item.commonKey == .commonKeyArtwork {
                if let data = try? await item.load(.dataValue), let image = UIImage(data: data) {
                    return image
                }
            }
        }
        if let metadata = try? await asset.load(.metadata) {
            let coverIDs: Set<AVMetadataIdentifier> = [
                .commonIdentifierArtwork,
                .iTunesMetadataCoverArt,
                .id3MetadataAttachedPicture,
                .quickTimeMetadataArtwork,
            ]
            for item in metadata {
                guard let identifier = item.identifier, coverIDs.contains(identifier) else { continue }
                if let data = try? await item.load(.dataValue), let image = UIImage(data: data) {
                    return image
                }
            }
        }
        return nil
    }

    private static func uprightCGImage(from image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cg = image.cgImage {
            return cg
        }
        guard image.size.width > 0, image.size.height > 0 else { return image.cgImage }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let normalized = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
        return normalized.cgImage ?? image.cgImage
    }

    private static func capResolution(_ image: CGImage, maxSide: Int) -> CGImage {
        let w = image.width
        let h = image.height
        let longest = max(w, h)
        guard longest > maxSide, maxSide > 0 else { return image }
        let scale = CGFloat(maxSide) / CGFloat(longest)
        let targetW = max(Int((CGFloat(w) * scale).rounded()), 1)
        let targetH = max(Int((CGFloat(h) * scale).rounded()), 1)
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: targetW * 4,
            space: sRGB,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else {
            return image
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
        return ctx.makeImage() ?? image
    }
}
