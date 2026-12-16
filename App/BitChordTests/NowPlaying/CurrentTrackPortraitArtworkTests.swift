import AVFoundation
import CoreGraphics
import Playback
import UIKit
import XCTest
@testable import BitChord

@MainActor
final class CurrentTrackPortraitArtworkTests: XCTestCase {
    private static func item(_ id: String) -> PlayableItem {
        PlayableItem(id: id, title: id, artist: "Fixture", source: .file(URL(fileURLWithPath: "/tmp/fixture.m4a")))
    }

    private static func artwork(for id: String) -> NowPlayingAnimatedArtwork {
        NowPlayingAnimatedArtwork(fileURL: URL(fileURLWithPath: "/tmp/\(id).mp4"),
                                  pixels: CGSize(width: 1080, height: 1440), artworkID: id, itemID: id)
    }

    func testUnsupportedDeviceAndMissingArtworkLeaveSquareFallback() async {
        var published: [[NowPlayingAnimatedArtwork]] = []
        let unsupported = CurrentTrackPortraitArtwork(supported: { false }, delay: .zero, prepare: { _ in
            XCTFail("Unsupported devices must not prepare an asset")
            return nil
        }, publish: { published.append($0) })
        XCTAssertNil(unsupported.request(Self.item("A")))
        XCTAssertEqual(published, [[]])

        let missing = CurrentTrackPortraitArtwork(supported: { true }, delay: .zero, prepare: { _ in nil },
                                                  publish: { published.append($0) })
        await missing.request(Self.item("B"))?.value
        XCTAssertTrue(published.allSatisfy(\.isEmpty))
        XCTAssertEqual(missing.diagnostic.decision, "static square: portrait unavailable")
    }

    /// A deliberately cancellation-insensitive preparation must not publish
    /// after a different track starts or the queue is cleared.
    func testCancelledPreparationCannotPublishAfterAnotherTrack() async {
        let gate = PreparationGate()
        let a = Self.artwork(for: "A")
        let b = Self.artwork(for: "B")
        var published: [[NowPlayingAnimatedArtwork]] = []
        let service = CurrentTrackPortraitArtwork(supported: { true }, delay: .zero, prepare: { item in
            if item.id == "A" {
                await gate.block()
                return a
            }
            return b
        }, publish: { published.append($0) })

        let first = service.request(Self.item("A"))
        await gate.waitUntilBlocked()
        await service.request(Self.item("B"))?.value
        await gate.release()
        await first?.value
        XCTAssertEqual(published.flatMap { $0 }.map(\.artworkID), ["B"])
        // A repeated request for the same slot must not clear or re-encode.
        let count = published.count
        await service.request(Self.item("B"))?.value
        XCTAssertEqual(published.count, count)
        service.request(nil)
        XCTAssertEqual(published.last, [])
    }

    func testPortraitCompositionFitsEveryAspectWithoutCropping() throws {
        let canvas = LockScreenStaticArtwork.portraitCanvasSize
        for size in [CGSize(width: 300, height: 300), CGSize(width: 400, height: 225),
                     CGSize(width: 225, height: 300), CGSize(width: 300, height: 330),
                     CGSize(width: 200, height: 400)] {
            let placement = LockScreenStaticArtwork.artworkRectAndFeather(sourceSize: size, canvasSize: canvas)
            XCTAssertGreaterThanOrEqual(placement.rect.minX, 0)
            XCTAssertGreaterThanOrEqual(placement.rect.minY, -0.01)
            XCTAssertLessThanOrEqual(placement.rect.maxX, canvas.width + 0.01)
            XCTAssertLessThanOrEqual(placement.rect.maxY, canvas.height + 0.01)
            XCTAssertEqual(placement.rect.width / placement.rect.height, size.width / size.height, accuracy: 0.001)
            let frame = try XCTUnwrap(LockScreenStaticArtwork.preparePortrait(Self.fixture(size), seedKey: "fixture"))
            XCTAssertEqual(frame.width, 1080)
            XCTAssertEqual(frame.height, 1440)
        }
    }

    func testClipIsSilentAndVisuallyStill() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        try await PortraitArtworkClip.write(Self.fixture(CGSize(width: 144, height: 192)), to: url)
        let asset = AVURLAsset(url: url)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertTrue(audioTracks.isEmpty)
        let video = try XCTUnwrap(videoTracks.first)
        let size = try await video.load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 144, height: 192))
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, 2, accuracy: 0.2)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let first = try await generator.image(at: .zero).image
        let later = try await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image
        // Coarse pixel averages allow normal H.264 compression noise but not motion.
        let a = try XCTUnwrap(Self.sample(first))
        let b = try XCTUnwrap(Self.sample(later))
        XCTAssertEqual(a.count, b.count)
        XCTAssertLessThan(a.indices.map { abs(Int(a[$0]) - Int(b[$0])) }.max() ?? 255, 20)
    }

    private static func fixture(_ size: CGSize) -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.systemRed.setFill()
            context.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height / 2))
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: size.height / 2, width: size.width, height: size.height / 2))
        }.cgImage!
    }

    private static func sample(_ image: CGImage) -> [UInt8]? {
        guard let ctx = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 4, height: 4))
        return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: 64))
    }
}

private actor PreparationGate {
    private var blocked: CheckedContinuation<Void, Never>?
    private var waiter: CheckedContinuation<Void, Never>?

    func block() async {
        await withCheckedContinuation { continuation in
            blocked = continuation
            waiter?.resume()
            waiter = nil
        }
    }

    func waitUntilBlocked() async {
        if blocked != nil { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func release() {
        blocked?.resume()
        blocked = nil
    }
}
