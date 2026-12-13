import AVFoundation
import BitChordCore
import Canvas
import Playback
import PlaybackQueue
import Theming
import UIKit
import XCTest
@testable import BitChord

@MainActor
final class ImmersiveLockScreenArtworkTests: XCTestCase {
    private func makeSolidCGImage(size: CGSize, topColor: UIColor, bottomColor: UIColor) throws -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            topColor.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.5))
            bottomColor.setFill()
            ctx.fill(CGRect(x: 0, y: size.height * 0.5, width: size.width, height: size.height * 0.5))
            UIColor.white.setFill()
            ctx.fill(CGRect(x: size.width * 0.35, y: size.height * 0.35, width: size.width * 0.3, height: size.height * 0.3))
        }
        return try XCTUnwrap(image.cgImage)
    }

    private func tempCache() -> ImmersiveArtworkCache {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("immersive-art-test-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return ImmersiveArtworkCache(directory: dir)
    }

    private func assertAnimatedPortrait3x4(label: String, size: CGSize, cache: ImmersiveArtworkCache) async throws {
        let sourceCG = try makeSolidCGImage(size: size, topColor: .systemOrange, bottomColor: .systemTeal)
        let asset = await ImmersiveArtworkComposer.generate(
            image: sourceCG,
            artworkIdentifier: "test-\(label)-\(UUID().uuidString)",
            motion: .animated,
            cache: cache
        )
        let produced = try XCTUnwrap(asset, "\(label) composition failed")
        XCTAssertEqual(produced.pixels, CGSize(width: 720, height: 960), "\(label) must target exact 3:4 720x960")
        XCTAssertEqual(Double(produced.pixels.width / produced.pixels.height), 0.75, accuracy: 0.001)
        XCTAssertTrue(FileManager.default.fileExists(atPath: produced.fileURL.path(percentEncoded: false)))

        let avAsset = AVURLAsset(url: produced.fileURL)
        let videoTracks = try await avAsset.loadTracks(withMediaType: .video)
        let audioTracks = try await avAsset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(videoTracks.count, 1, "\(label) must contain exactly 1 video track")
        XCTAssertEqual(audioTracks.count, 0, "\(label) must be silent (0 audio tracks) to avoid audio interruptions")

        let track = try XCTUnwrap(videoTracks.first)
        let naturalSize = try await track.load(.naturalSize)
        XCTAssertEqual(naturalSize, CGSize(width: 720, height: 960), "\(label) encoded naturalSize mismatch")

        let duration = try await avAsset.load(.duration).seconds
        XCTAssertGreaterThan(duration, 5.0, "\(label) animated loop should be ~6 seconds")

        // Frame 0 preview must decode reliably via AVAssetImageGenerator at 3:4 aspect
        // and preserve top-to-bottom orientation and sRGB channel order (top = orange, bottom = teal).
        let generator = AVAssetImageGenerator(asset: avAsset)
        generator.appliesPreferredTrackTransform = true
        let frame0 = try await generator.image(at: .zero).image
        XCTAssertEqual(frame0.width, 720)
        XCTAssertEqual(frame0.height, 960)
        if let topColor = sampleRGB(in: frame0, normalizedX: 0.28, normalizedY: 0.30),
           let bottomColor = sampleRGB(in: frame0, normalizedX: 0.28, normalizedY: 0.58) {
            XCTAssertGreaterThan(topColor.r, topColor.b, "\(label) top half of sharp cover must retain orange orientation/channel order")
            XCTAssertGreaterThan(bottomColor.b, bottomColor.r, "\(label) bottom half of sharp cover must retain teal orientation/channel order")
        } else {
            XCTFail("\(label) failed to sample frame 0 RGB pixels")
        }
    }

    private func sampleRGB(in cgImage: CGImage, normalizedX: CGFloat, normalizedY: CGFloat) -> (r: UInt8, g: UInt8, b: UInt8)? {
        let w = cgImage.width
        let h = cgImage.height
        let px = max(0, min(w - 1, Int(CGFloat(w) * normalizedX)))
        let py = max(0, min(h - 1, Int(CGFloat(h) * normalizedY)))
        var rgba = [UInt8](repeating: 0, count: 4)
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(cgImage, in: CGRect(x: -px, y: -(h - 1 - py), width: w, height: h))
        return (rgba[0], rgba[1], rgba[2])
    }

    func testAnimated3x4GenerationProducesSilentPortraitH264MP4FromSquareAndWideArtwork() async throws {
        let cache = tempCache()
        for (label, size) in [
            ("square", CGSize(width: 600, height: 600)),
            ("wide-16x9", CGSize(width: 640, height: 360)),
        ] {
            try await assertAnimatedPortrait3x4(label: label, size: size, cache: cache)
        }
    }

    func testAnimated3x4GenerationFromPortrait9x16Artwork() async throws {
        let cache = tempCache()
        try await assertAnimatedPortrait3x4(label: "portrait-9x16", size: CGSize(width: 360, height: 640), cache: cache)
    }

    func testReducedMotionGeneratesLightweightStaticPortraitLoopAndReusesDiskCache() async throws {
        let cache = tempCache()
        let sourceCG = try makeSolidCGImage(size: CGSize(width: 500, height: 500), topColor: .systemPurple, bottomColor: .systemIndigo)
        let id = "cache-hit-\(UUID().uuidString)"

        let firstResult = await ImmersiveArtworkComposer.generate(
            image: sourceCG,
            artworkIdentifier: id,
            motion: .reducedMotion,
            cache: cache
        )
        let first = try XCTUnwrap(firstResult)
        let secondResult = await ImmersiveArtworkComposer.generate(
            image: sourceCG,
            artworkIdentifier: id,
            motion: .reducedMotion,
            cache: cache
        )
        let second = try XCTUnwrap(secondResult)

        XCTAssertEqual(first.fileURL, second.fileURL, "stable identifier must reuse cached MP4 on subsequent asks")
        XCTAssertEqual(first.artworkID, second.artworkID)

        let avAsset = AVURLAsset(url: first.fileURL)
        let duration = try await avAsset.load(.duration).seconds
        XCTAssertGreaterThan(duration, 1.0)
        XCTAssertLessThan(duration, 3.5)
    }

    func testCurrentTrackCanvasGenerates3x4ForTracksWithoutCanvasAndOfflineSongs() async throws {
        guard #available(iOS 26.0, *) else {
            throw XCTSkip("Requires iOS 26.0+ runtime gate")
        }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("canvas-3x4-test-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let canvasCache = CanvasClipCache(directory: dir)
        let artCache = tempCache()

        var published: [[NowPlayingAnimatedArtwork]] = []
        let lookupCount = LockCounter()

        struct EmptyLookup: PlayerCanvasLookup {
            let counter: LockCounter
            func cachedCanvas(for song: Song, spotifyFirst: Bool) async -> CanvasArtwork? { nil }
            func lookUpCanvas(for song: Song, spotifyFirst: Bool) async -> CanvasArtwork? {
                counter.increment()
                return nil
            }
        }

        let sourceCG = try makeSolidCGImage(size: CGSize(width: 400, height: 400), topColor: .systemBlue, bottomColor: .systemCyan)
        let service = CurrentTrackCanvas(
            lookup: EmptyLookup(counter: lookupCount),
            cache: canvasCache,
            tallSkip: { nil },
            still3x4Generator: { song, motion in
                await ImmersiveArtworkComposer.generate(
                    image: sourceCG,
                    artworkIdentifier: song.thumbnailUrl ?? song.videoId,
                    motion: motion,
                    cache: artCache
                )
            },
            publish: { published.append($0) }
        )

        // 1. Streaming track with NO Canvas clip still gets 3:4 immersive Lock Screen artwork.
        let staticSong = Song(
            videoId: "vid-no-canvas",
            title: "Static Cover Song",
            artist: "BitChord",
            thumbnailUrl: "https://covers.test/static-400.jpg"
        )
        await service.update(itemID: "slot-static", song: staticSong, allowed: true, spotifyFirst: false, immersiveArtwork: true, motionMode: .reducedMotion)
        let lastStatic = try XCTUnwrap(published.last?.first)
        XCTAssertEqual(lastStatic.pixels, CGSize(width: 720, height: 960))
        XCTAssertTrue(service.diagnostic.decision.contains("3x4: generated 720x960 (reducedMotion)"))

        // 2. Local/offline track skips Canvas network lookup cleanly and still receives 3:4 artwork.
        let beforeLocalLookups = lookupCount.value
        let localSong = Song(
            videoId: "local-track",
            title: "Offline File",
            artist: "Local Artist",
            thumbnailUrl: "https://covers.test/local.jpg",
            localUri: "file:///music/offline.m4a"
        )
        await service.update(itemID: "slot-local", song: localSong, allowed: true, spotifyFirst: false, immersiveArtwork: true, motionMode: .reducedMotion)
        XCTAssertEqual(lookupCount.value, beforeLocalLookups, "local track must never query remote Canvas lookup")
        let lastLocal = try XCTUnwrap(published.last?.first)
        XCTAssertEqual(lastLocal.pixels, CGSize(width: 720, height: 960))

        // 3. Disabling Immersive Lock Screen Artwork stops synthesizing 3x4 covers cleanly.
        published.removeAll()
        await service.update(itemID: "slot-off", song: staticSong, allowed: false, spotifyFirst: false, immersiveArtwork: false, motionMode: .animated)
        XCTAssertEqual(published, [[]], "disabling immersive artwork and canvas must only clear active clips")
    }

    func testMotionModeRespectsAppAndSystemAccessibilityPreferences() {
        XCTAssertEqual(CurrentTrackCanvas.motionMode(reduceAnimation: false, systemReduceMotion: false, lowPowerMode: false), .animated)
        XCTAssertEqual(CurrentTrackCanvas.motionMode(reduceAnimation: true, systemReduceMotion: false, lowPowerMode: false), .reducedMotion)
        XCTAssertEqual(CurrentTrackCanvas.motionMode(reduceAnimation: false, systemReduceMotion: true, lowPowerMode: false), .reducedMotion)
        XCTAssertEqual(CurrentTrackCanvas.motionMode(reduceAnimation: false, systemReduceMotion: false, lowPowerMode: true), .reducedMotion)
    }

    func testVideoClipAdaptationProduces3x4FromNonTallVideo() async throws {
        // Build a valid 1:1 source MP4 via our composer (using a 1:1 test video or static loop -> re-adapt)
        // or adapt a compact square MP4 directly via ImmersiveArtworkComposer.generateFromVideoClip.
        let cache = tempCache()
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("video-src-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        let srcURL = dir.appending(path: "square-src.mp4")
        let size = CGSize(width: 256, height: 256)
        let writer = try AVAssetWriter(outputURL: srcURL, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 256,
            AVVideoHeightKey: 256,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
                kCVPixelBufferWidthKey as String: 256,
                kCVPixelBufferHeightKey as String: 256,
            ]
        )
        XCTAssertTrue(writer.canAdd(input))
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        let ciCtx = CIContext()
        let redImg = CIImage(color: CIColor(red: 0.9, green: 0.2, blue: 0.15, alpha: 1))
            .cropped(to: CGRect(origin: .zero, size: size))
        for frameIdx in 0..<4 {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, adaptor.pixelBufferPool!, &pb)
            let buf = try XCTUnwrap(pb)
            ciCtx.render(redImg, to: buf, bounds: CGRect(origin: .zero, size: size), colorSpace: CGColorSpaceCreateDeviceRGB())
            adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(frameIdx * 100), timescale: 600))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)

        let adaptedResult = await ImmersiveArtworkComposer.generateFromVideoClip(
            clipURL: srcURL,
            stillCoverIdentifier: "square-src",
            motion: .reducedMotion,
            cache: cache
        )
        let adapted = try XCTUnwrap(adaptedResult)
        XCTAssertEqual(adapted.pixels, CGSize(width: 720, height: 960))
        let avAsset = AVURLAsset(url: adapted.fileURL)
        let vTracks = try await avAsset.loadTracks(withMediaType: .video)
        let aTracks = try await avAsset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(vTracks.count, 1)
        XCTAssertEqual(aTracks.count, 0)
        let nat = try await vTracks[0].load(.naturalSize)
        XCTAssertEqual(nat, CGSize(width: 720, height: 960))
    }
}

private final class LockCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
