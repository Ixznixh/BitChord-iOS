import AVFoundation
import BitChordCore
import Canvas
import CoreGraphics
import CoreImage
import CoreText
import CoreVideo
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

@MainActor
enum SnapchatAvailability {
    static let schemeURL = URL(string: "snapchat://")!

    /// Checks `LSApplicationQueriesSchemes` (`snapchat`) without fabricating a Creative Kit
    /// client session when no Snapchat Developer application ID is registered.
    static func currentStatus(canOpenURL: ((URL) -> Bool)? = nil) -> SnapchatAppStatus {
        let check = canOpenURL ?? { UIApplication.shared.canOpenURL($0) }
        return check(schemeURL) ? .installed : .notInstalled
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

// MARK: - 9:16 Composition & Canvas Exporter

struct SnapchatShareArtifact: Sendable {
    let fileURL: URL
    let previewImage: UIImage
    let isAnimatedCanvas: Bool
    let durationSeconds: Double?
}

enum SnapchatCanvasExportError: Error {
    case unreadableVideoTrack
    case writerFailed
    case pixelBufferUnavailable
    case encodingFailed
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
            durationSeconds: nil
        )
    }

    /// Composites a muted 9:16 H.264 `.mp4` over a local Canvas clip, adding safe-area track
    /// metadata and subtle BitChord branding.
    nonisolated static func exportCanvasVideo(
        clipURL: URL,
        title: String,
        artist: String,
        artwork: UIImage?,
        colors: WidgetPaletteColors,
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

        // Keep natural duration for typical 3–8s Canvas clips; loop very short clips up to 4s
        // while always honoring `maxDurationSeconds`.
        let targetDuration: Double
        if sourceDuration >= maxDurationSeconds {
            targetDuration = maxDurationSeconds
        } else if sourceDuration >= 3.0 {
            targetDuration = sourceDuration
        } else {
            let loops = ceil(min(4.0, maxDurationSeconds) / sourceDuration)
            targetDuration = min(maxDurationSeconds, sourceDuration * max(1.0, loops))
        }

        let totalFrames = max(1, Int((targetDuration * Double(fps)).rounded()))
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
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            input.expectsMediaDataInRealTime = false

            let pixelAttrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
                kCVPixelBufferWidthKey as String: Int(normalizedSize.width),
                kCVPixelBufferHeightKey as String: Int(normalizedSize.height),
            ]
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: pixelAttrs
            )
            writer.add(input)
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
            let overlayCG = overlayImage.cgImage
            guard let overlayCG else {
                throw SnapchatCanvasExportError.encodingFailed
            }
            let overlayCI = CIImage(cgImage: overlayCG)
            let ciContext = CIContext(options: [.useSoftwareRenderer: false])
            let sRGBSpace = makeColorSpace()

            var reader = try makeVideoReader(asset: asset, track: sourceTrack)
            var currentFrameImage: CIImage?
            var currentSampleTime: Double = -1.0
            var nextSampleBuffer = reader.output.copyNextSampleBuffer()
            var nextSampleImage: CIImage? = nextSampleBuffer.flatMap(imageFromSample).map { $0.oriented(orientation) }
            var nextSampleTime: Double = nextSampleBuffer.map { CMSampleBufferGetPresentationTimeStamp($0).seconds } ?? .infinity
            var previewImage: UIImage?
            var previousLoopCycle = 0

            for frameIndex in 0..<totalFrames {
                try Task.checkCancellation()

                while !input.isReadyForMoreMediaData {
                    try Task.checkCancellation()
                    try await Task.sleep(for: .milliseconds(5))
                }

                let targetTime = Double(frameIndex) / Double(fps)
                let loopCycle = Int(floor(targetTime / sourceDuration))
                let cycleTime = targetTime - Double(loopCycle) * sourceDuration

                if loopCycle != previousLoopCycle {
                    previousLoopCycle = loopCycle
                    reader.reader.cancelReading()
                    reader = try makeVideoReader(asset: asset, track: sourceTrack)
                    currentFrameImage = nil
                    currentSampleTime = -1.0
                    nextSampleBuffer = reader.output.copyNextSampleBuffer()
                    nextSampleImage = nextSampleBuffer.flatMap(imageFromSample).map { $0.oriented(orientation) }
                    nextSampleTime = nextSampleBuffer.map { CMSampleBufferGetPresentationTimeStamp($0).seconds } ?? .infinity
                }

                while nextSampleTime <= cycleTime + 0.002 {
                    if let nextImg = nextSampleImage {
                        currentFrameImage = nextImg
                        currentSampleTime = nextSampleTime
                    }
                    nextSampleBuffer = reader.output.copyNextSampleBuffer()
                    if let buf = nextSampleBuffer {
                        nextSampleImage = imageFromSample(buf)?.oriented(orientation)
                        nextSampleTime = CMSampleBufferGetPresentationTimeStamp(buf).seconds
                    } else {
                        nextSampleImage = nil
                        nextSampleTime = .infinity
                        break
                    }
                }
                if currentFrameImage == nil, let nextImg = nextSampleImage {
                    currentFrameImage = nextImg
                    currentSampleTime = nextSampleTime
                }
                _ = currentSampleTime

                guard let pool = adaptor.pixelBufferPool else {
                    throw SnapchatCanvasExportError.pixelBufferUnavailable
                }
                var maybeBuffer: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &maybeBuffer)
                guard let destBuffer = maybeBuffer else {
                    throw SnapchatCanvasExportError.pixelBufferUnavailable
                }

                let frameSaved: UIImage? = autoreleasepool {
                    let composite: CIImage
                    if let videoFrame = currentFrameImage {
                        let bg = aspectFill(videoFrame, into: normalizedSize)
                        composite = overlayCI.composited(over: bg)
                    } else {
                        composite = overlayCI
                    }

                    ciContext.render(
                        composite,
                        to: destBuffer,
                        bounds: CGRect(origin: .zero, size: normalizedSize),
                        colorSpace: sRGBSpace
                    )

                    if frameIndex == 0, let cg = ciContext.createCGImage(composite, from: CGRect(origin: .zero, size: normalizedSize)) {
                        return UIImage(cgImage: cg)
                    }
                    return nil
                }
                if previewImage == nil { previewImage = frameSaved }

                let pts = CMTime(value: CMTimeValue(frameIndex), timescale: fps)
                if !adaptor.append(destBuffer, withPresentationTime: pts) {
                    throw writer.error ?? SnapchatCanvasExportError.encodingFailed
                }
            }

            reader.reader.cancelReading()
            input.markAsFinished()
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                writer.finishWriting { continuation.resume() }
            }
            if writer.status == .failed, let error = writer.error {
                throw error
            }
            try Task.checkCancellation()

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
                durationSeconds: targetDuration
            )
        } catch {
            cleanup(url: outputURL)
            throw error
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
    private(set) var artifact: SnapchatShareArtifact?
    private(set) var isPreparing = false
    private(set) var failed = false
    private(set) var saved = false
    private(set) var saving = false
    var snapchatStatus: SnapchatAppStatus

    @ObservationIgnored private let prepareClosure: @Sendable () async throws -> SnapchatShareArtifact
    @ObservationIgnored private let saver: @Sendable (SnapchatShareArtifact) async -> Bool
    @ObservationIgnored private var prepareTask: Task<Void, Never>?

    init(
        snapchatStatus: SnapchatAppStatus? = nil,
        prepare: @escaping @Sendable () async throws -> SnapchatShareArtifact,
        saver: @escaping @Sendable (SnapchatShareArtifact) async -> Bool = SnapchatPhotos.saveArtifact
    ) {
        self.snapchatStatus = snapchatStatus ?? SnapchatAvailability.currentStatus()
        self.prepareClosure = prepare
        self.saver = saver
    }

    var canShare: Bool { artifact != nil && !isPreparing }
    var canSave: Bool { artifact != nil && !isPreparing && !saved && !saving }
    var saveLabel: String { saved ? L10n.savedBang : L10n.save }

    func startPreparing() {
        guard prepareTask == nil else { return }
        isPreparing = true
        failed = false
        saved = false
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

    func cancelAndCleanUp() {
        prepareTask?.cancel()
        prepareTask = nil
        isPreparing = false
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
                            accent: true,
                            enabled: model.canShare
                        ) {
                            Haptics.shared.play(.tap)
                            showingActivitySheet = true
                        }
                        .accessibilityIdentifier("snapchatShare.systemShare")
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 20)
            .presentationBackground { TintedSheetBackground(artwork: song.thumbnailUrl, palette: palette) }
            .presentationDragIndicator(.visible)
            .tint(palette.accentColor)
            .fittedSheet()
            .sheet(isPresented: $showingActivitySheet) {
                if let url = model?.artifact?.fileURL {
                    SnapchatActivityShareView(activityItems: [url])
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
                    Text(artifact.isAnimatedCanvas ? L10n.snapchatCanvasReady : L10n.snapchatStaticFallback)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                }
                Text(model.snapchatStatus == .installed ? L10n.snapchatCreativeKitNote : L10n.snapchatNotInstalled)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 6)
        }
    }

    private func makePrepareTask() -> @Sendable () async throws -> SnapchatShareArtifact {
        let currentSong = song
        let canvasLookup = app.canvas
        let shouldLookup = allowCanvasLookup && currentSong.localUri == nil
        let spotifyFirst = app.settings.prioritizeSpotifyCanvas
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
                        if let exported = try? await SnapchatCanvasExporter.exportCanvasVideo(
                            clipURL: localURL,
                            title: currentSong.title,
                            artist: currentSong.artist,
                            artwork: artwork,
                            colors: colors
                        ) {
                            return exported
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
