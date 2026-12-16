import AVFoundation
import BitChordCore
import CoreMedia
import MediaPlayer
import Playback
import PlaybackQueue
import Theming
import UIKit
import XCTest
@testable import BitChord

@MainActor
final class LockScreenStaticArtworkTests: XCTestCase {
    private func makeImage(size: CGSize, top: UIColor, bottom: UIColor) throws -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            top.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.5))
            bottom.setFill()
            ctx.fill(CGRect(x: 0, y: size.height * 0.5, width: size.width, height: size.height * 0.5))
        }
    }

    private func sampleRGB(in cgImage: CGImage, xRatio: CGFloat, yRatio: CGFloat) -> (r: UInt8, g: UInt8, b: UInt8)? {
        let w = cgImage.width
        let h = cgImage.height
        let px = max(0, min(w - 1, Int(CGFloat(w) * xRatio)))
        let py = max(0, min(h - 1, Int(CGFloat(h) * yRatio)))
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

    func testSquareHighResolutionArtworkStaysCompletelyStaticAndUncropped() throws {
        let img1200 = try makeImage(size: CGSize(width: 1200, height: 1200), top: .systemRed, bottom: .systemBlue)
        let prepared = try XCTUnwrap(LockScreenStaticArtwork.prepare(img1200, seedKey: "square-1200"))
        XCTAssertEqual(prepared.width, 1200)
        XCTAssertEqual(prepared.height, 1200)

        let top = try XCTUnwrap(sampleRGB(in: prepared, xRatio: 0.5, yRatio: 0.2))
        let bottom = try XCTUnwrap(sampleRGB(in: prepared, xRatio: 0.5, yRatio: 0.8))
        XCTAssertGreaterThan(top.r, top.b)
        XCTAssertGreaterThan(bottom.b, bottom.r)

        let huge = try makeImage(size: CGSize(width: 2400, height: 2400), top: .systemOrange, bottom: .systemGreen)
        let capped = try XCTUnwrap(LockScreenStaticArtwork.prepare(huge, seedKey: "square-2400"))
        XCTAssertEqual(capped.width, ArtworkSize.player)
        XCTAssertEqual(capped.height, ArtworkSize.player)
    }

    func testWideAndPortraitArtworkExtendsIntoStaticBigPlayerSquareWithoutCroppingOrVideoGeneration() throws {
        for (name, size) in [
            ("wide-16x9", CGSize(width: 1280, height: 720)),
            ("portrait-2x3", CGSize(width: 600, height: 900)),
        ] {
            let source = try makeImage(size: size, top: .systemOrange, bottom: .systemTeal)
            let composed = try XCTUnwrap(
                LockScreenStaticArtwork.prepare(source, seedKey: "non-square-\(name)"),
                "\(name) failed static Big Player square composition"
            )
            XCTAssertEqual(composed.width, Int(LockScreenStaticArtwork.nonSquareCanvasSide), name)
            XCTAssertEqual(composed.height, Int(LockScreenStaticArtwork.nonSquareCanvasSide), name)

            // Center-upper region retains warm orange cover; lower extended region has non-black colour-matched blur/mesh.
            let upper = try XCTUnwrap(sampleRGB(in: composed, xRatio: 0.5, yRatio: 0.35))
            let lower = try XCTUnwrap(sampleRGB(in: composed, xRatio: 0.5, yRatio: 0.88))
            XCTAssertGreaterThan(upper.r, upper.b, "\(name) upper cover must preserve warm orange uncropped")
            let lowerBrightness = Int(lower.r) + Int(lower.g) + Int(lower.b)
            XCTAssertGreaterThan(lowerBrightness, 15, "\(name) lower backdrop must use colour-matched blurred extension, not flat black bars")
        }
    }

    func testNearSquareCoversFillSquareCardWithoutCropping() throws {
        let canvas = CGSize(width: LockScreenStaticArtwork.nonSquareCanvasSide,
                            height: LockScreenStaticArtwork.nonSquareCanvasSide)
        for size in [CGSize(width: 1040, height: 1000), CGSize(width: 1000, height: 1040),
                     CGSize(width: 1280, height: 720), CGSize(width: 600, height: 900)] {
            let placement = LockScreenStaticArtwork.artworkRectAndFeather(sourceSize: size, canvasSize: canvas)
            XCTAssertGreaterThanOrEqual(placement.rect.minX, -0.01)
            XCTAssertGreaterThanOrEqual(placement.rect.minY, -0.01)
            XCTAssertLessThanOrEqual(placement.rect.maxX, canvas.width + 0.01)
            XCTAssertLessThanOrEqual(placement.rect.maxY, canvas.height + 0.01)
            XCTAssertEqual(placement.rect.width / placement.rect.height, size.width / size.height, accuracy: 0.001)
        }

        for size in [CGSize(width: 1040, height: 1000), CGSize(width: 1000, height: 1040)] {
            let cover = try makeImage(size: size, top: .systemOrange, bottom: .systemTeal)
            let result = try XCTUnwrap(LockScreenStaticArtwork.prepare(cover, seedKey: "near-square"))
            XCTAssertEqual(result.width, Int(canvas.width))
            XCTAssertEqual(result.height, Int(canvas.height))
        }
    }

    func testPlaybackSourceFactoryUses1200PxThumbnailAndResolvesEmbeddedAudioArtworkOffline() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "static-art-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        // 1. Verify PlaybackSourceFactory uses 1200 px ArtworkSize.player URL for Lock Screen.
        let stubApp = makeNowPlayingApp(
            settings: AppSettings(defaults: UserDefaults(suiteName: "static-art-\(UUID().uuidString)")!)
        )
        let streamingSong = Song(
            videoId: "stream-96",
            title: "96 Theme",
            artist: "Govind Vasantha",
            thumbnailUrl: "https://lh3.googleusercontent.com/96cover=w120-h120-l90-rj"
        )
        let playable = stubApp.player.sources.item(for: streamingSong)
        XCTAssertEqual(
            playable.artworkURL?.absoluteString,
            "https://lh3.googleusercontent.com/96cover=w1200-h1200-l90-rj",
            "Lock Screen static artwork URL should request high-res 1200 px player artwork"
        )

        // 2. Write a real local M4A file carrying embedded cover art metadata and verify offline extraction.
        let m4aURL = dir.appending(path: "offline-embedded.m4a")
        let coverImg = try makeImage(size: CGSize(width: 500, height: 500), top: .systemPurple, bottom: .systemPink)
        let pngData = try XCTUnwrap(coverImg.pngData())

        let writer = try AVAssetWriter(outputURL: m4aURL, fileType: .m4a)
        let metaItem = AVMutableMetadataItem()
        metaItem.identifier = .commonIdentifierArtwork
        metaItem.dataType = kCMMetadataBaseDataType_PNG as String
        metaItem.value = pngData as NSData
        writer.metadata = [metaItem]

        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
        ])
        audioInput.expectsMediaDataInRealTime = false
        XCTAssertTrue(writer.canAdd(audioInput))
        writer.add(audioInput)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        var formatDesc: CMAudioFormatDescription?
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 44_100,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDesc
        )
        let frameCount = 1024
        var blockBuffer: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: frameCount * 2,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: frameCount * 2,
            flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &blockBuffer
        )
        if let block = blockBuffer {
            CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0, dataLength: frameCount * 2)
            var sampleBuffer: CMSampleBuffer?
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                allocator: kCFAllocatorDefault,
                dataBuffer: block,
                formatDescription: try XCTUnwrap(formatDesc),
                sampleCount: frameCount,
                presentationTimeStamp: .zero,
                packetDescriptions: nil,
                sampleBufferOut: &sampleBuffer
            )
            if let sb = sampleBuffer {
                audioInput.append(sb)
            }
        }
        audioInput.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)

        let offlineSong = Song(
            videoId: "local-1",
            title: "Offline Track",
            artist: "Local Artist",
            localUri: m4aURL.absoluteString
        )
        let offlineItem = PlayableItem(song: offlineSong, source: .file(m4aURL))
        let extracted = await LockScreenStaticArtwork.resolveImage(for: offlineItem)
        let resolvedCG = try XCTUnwrap(extracted, "embedded cover art must resolve offline for Lock Screen")
        XCTAssertEqual(resolvedCG.width, 500)
        XCTAssertEqual(resolvedCG.height, 500)
    }

    func testSynchronousTrackSwitchPublishesStaticArtworkImmediatelyWithoutAnimatedVideo() throws {
        final class Recorder: NowPlayingPublishing {
            var history: [[String: Any]?] = []
            func publish(_ info: [String: Any]?) { history.append(info) }
            func publishPlaybackState(isPlaying: Bool, hasItem: Bool) {}
        }

        let dir = FileManager.default.temporaryDirectory.appending(path: "np-sync-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        let imgA = try XCTUnwrap(try makeImage(size: CGSize(width: 400, height: 400), top: .systemRed, bottom: .systemYellow).cgImage)
        let imgB = try XCTUnwrap(try makeImage(size: CGSize(width: 600, height: 600), top: .systemBlue, bottom: .systemTeal).cgImage)

        let dummyAudio = dir.appending(path: "t.m4a")
        try Data().write(to: dummyAudio)

        let itemA = PlayableItem(
            id: "slot-a",
            title: "Track A",
            artist: "Artist A",
            artworkURL: URL(string: "https://covers.test/a.jpg"),
            source: .file(dummyAudio)
        )
        let itemB = PlayableItem(
            id: "slot-b",
            title: "Track B",
            artist: "Artist B",
            artworkURL: URL(string: "https://covers.test/b.jpg"),
            source: .file(dummyAudio)
        )

        let recorder = Recorder()
        let engine = AudioPlayerEngine(configuration: AudioPlayerEngine.Configuration(
            integratesWithSystem: false,
            nowPlayingPublisher: recorder,
            staticArtworkSyncProvider: { item in
                if item.id == "slot-a" { return imgA }
                if item.id == "slot-b" { return imgB }
                return nil
            }
        ))

        engine.load(itemA, playWhenReady: false)
        let firstPublish = try XCTUnwrap(recorder.history.last.flatMap { $0 })
        let artA = try XCTUnwrap(firstPublish[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork)
        XCTAssertEqual(artA.bounds.size, CGSize(width: 400, height: 400))

        engine.load(itemB, playWhenReady: false)
        let secondPublish = try XCTUnwrap(recorder.history.last.flatMap { $0 })
        let artB = try XCTUnwrap(secondPublish[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork)
        XCTAssertEqual(artB.bounds.size, CGSize(width: 600, height: 600))

        // Verify zero generated animated keys were injected when only static artwork exists.
        if #available(iOS 26.0, *) {
            XCTAssertNil(secondPublish[MPNowPlayingInfoProperty3x4AnimatedArtwork])
            XCTAssertNil(secondPublish[MPNowPlayingInfoProperty1x1AnimatedArtwork])
        }
    }
}
