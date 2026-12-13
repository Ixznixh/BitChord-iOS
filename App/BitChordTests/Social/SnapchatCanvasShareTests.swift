import AVFoundation
import BitChordCore
import CoreVideo
import os
import PlaybackQueue
import SwiftUI
import UIKit
import XCTest
@testable import BitChord

@MainActor
final class SnapchatCanvasShareTests: XCTestCase {
    func testStaticCardExportsExact1080x1920PNGAndCleansUp() throws {
        let artwork = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 120)).image { ctx in
            UIColor.systemIndigo.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 120))
        }
        let colors = WidgetSnapshotObserver.extractColors(from: artwork)
        let artifact = try SnapchatCanvasExporter.exportStaticArtifact(
            title: "Midnight City",
            artist: "M83",
            artwork: artwork,
            colors: colors
        )
        defer { SnapchatCanvasExporter.cleanup(url: artifact.fileURL) }

        XCTAssertFalse(artifact.isAnimatedCanvas)
        XCTAssertNil(artifact.durationSeconds)
        XCTAssertEqual(artifact.previewImage.cgImage?.width, 1080)
        XCTAssertEqual(artifact.previewImage.cgImage?.height, 1920)
        XCTAssertTrue(FileManager.default.fileExists(atPath: artifact.fileURL.path))

        let data = try Data(contentsOf: artifact.fileURL)
        XCTAssertGreaterThan(data.count, 1024)
        XCTAssertEqual(Array(data.prefix(4)), [0x89, 0x50, 0x4E, 0x47], "Static share output must be PNG data")

        SnapchatCanvasExporter.cleanup(url: artifact.fileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: artifact.fileURL.path))
    }

    func testAnimatedCanvasExportProduces9By16MutedH264MP4() async throws {
        let clipURL = try await Self.makeSyntheticCanvasClip(durationSeconds: 0.6, fps: 10, size: CGSize(width: 360, height: 640))
        defer { try? FileManager.default.removeItem(at: clipURL) }

        let artwork = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80)).image { ctx in
            UIColor.systemPink.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
        }
        let artifact = try await SnapchatCanvasExporter.exportCanvasVideo(
            clipURL: clipURL,
            title: "Blinding Lights",
            artist: "The Weeknd",
            artwork: artwork,
            colors: .fallback,
            maxDurationSeconds: 1.0,
            fps: 10
        )
        defer { SnapchatCanvasExporter.cleanup(url: artifact.fileURL) }

        XCTAssertTrue(artifact.isAnimatedCanvas)
        XCTAssertEqual(artifact.fileURL.pathExtension.lowercased(), "mp4")
        XCTAssertTrue(FileManager.default.fileExists(atPath: artifact.fileURL.path))
        XCTAssertEqual(artifact.previewImage.cgImage?.width, 1080)
        XCTAssertEqual(artifact.previewImage.cgImage?.height, 1920)

        let exportedAsset = AVURLAsset(url: artifact.fileURL)
        let videoTracks = try await exportedAsset.loadTracks(withMediaType: .video)
        let audioTracks = try await exportedAsset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(videoTracks.count, 1)
        XCTAssertTrue(audioTracks.isEmpty, "Snapchat Canvas export must omit audio cleanly")

        let track = try XCTUnwrap(videoTracks.first)
        let naturalSize = try await track.load(.naturalSize)
        XCTAssertEqual(naturalSize, CGSize(width: 1080, height: 1920))

        let duration = try await exportedAsset.load(.duration).seconds
        XCTAssertGreaterThan(duration, 0.3)
        XCTAssertLessThanOrEqual(duration, 1.15)
    }

    func testCancelledCanvasExportThrowsCancellationError() async throws {
        let clipURL = try await Self.makeSyntheticCanvasClip(durationSeconds: 0.6, fps: 10, size: CGSize(width: 360, height: 640))
        defer { try? FileManager.default.removeItem(at: clipURL) }

        let task = Task {
            try await SnapchatCanvasExporter.exportCanvasVideo(
                clipURL: clipURL,
                title: "Cancelled",
                artist: "Artist",
                artwork: nil,
                colors: .fallback,
                maxDurationSeconds: 1.0,
                fps: 10
            )
        }
        task.cancel()

        do {
            let unexpected = try await task.value
            SnapchatCanvasExporter.cleanup(url: unexpected.fileURL)
            XCTFail("Expected CancellationError when export task is cancelled upfront")
        } catch is CancellationError {
            // Expected path.
        }
    }

    func testSnapchatAvailabilityReportsInstallStateHonestly() {
        XCTAssertEqual(
            SnapchatAvailability.currentStatus(canOpenURL: { $0.scheme == "snapchat" }),
            .installed
        )
        XCTAssertEqual(
            SnapchatAvailability.currentStatus(canOpenURL: { _ in false }),
            .notInstalled
        )
    }

    func testSnapchatShareModelLifecycleAndPlaybackContinuity() async throws {
        let harness = PlayerHarness(test: self)
        let song = try harness.song("snaptest123")
        harness.player.play([song], startAt: 0)
        await waitUntil("playing before snapchat share") { harness.engine.isPlaying }

        let savedPath = OSAllocatedUnfairLock<String?>(initialState: nil)
        let model = SnapchatShareModel(
            snapchatStatus: .installed,
            prepare: {
                try SnapchatCanvasExporter.exportStaticArtifact(
                    title: song.title,
                    artist: song.artist,
                    artwork: nil,
                    colors: .fallback
                )
            },
            saver: { artifact in
                let exists = FileManager.default.fileExists(atPath: artifact.fileURL.path)
                savedPath.withLock { $0 = artifact.fileURL.path }
                return exists
            }
        )

        model.startPreparing()
        await waitUntil("snapchat share artifact prepared") { !model.isPreparing && model.artifact != nil }
        let fileURL = try XCTUnwrap(model.artifact?.fileURL)

        await model.save()
        XCTAssertEqual(savedPath.withLock { $0 }, fileURL.path)
        XCTAssertTrue(model.saved)
        XCTAssertTrue(harness.engine.isPlaying, "Preparing or saving a Snapchat share must not interrupt playback")
        XCTAssertEqual(harness.player.currentSong?.videoId, song.videoId)

        model.cancelAndCleanUp()
        XCTAssertNil(model.artifact)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }

    // MARK: - Synthetic Clip Fixture

    private nonisolated static func makeSyntheticCanvasClip(
        durationSeconds: Double,
        fps: Int32,
        size: CGSize
    ) async throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("synthetic-canvas-\(UUID().uuidString)")
            .appendingPathExtension("mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attrs)
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let totalFrames = max(2, Int((durationSeconds * Double(fps)).rounded()))
        for idx in 0..<totalFrames {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(2))
            }
            guard let pool = adaptor.pixelBufferPool else { break }
            var pixelBuffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
            guard let buffer = pixelBuffer else { continue }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let ctx = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer),
                width: Int(size.width),
                height: Int(size.height),
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            ) {
                ctx.setFillColor(red: 0.1 + Double(idx) * 0.05, green: 0.45, blue: 0.78, alpha: 1.0)
                ctx.fill(CGRect(origin: .zero, size: size))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(idx), timescale: fps))
        }

        input.markAsFinished()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
        return url
    }
}
