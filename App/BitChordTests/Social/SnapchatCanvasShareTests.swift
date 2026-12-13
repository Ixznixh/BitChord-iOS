import AVFoundation
import BitChordCore
import CoreVideo
import Downloads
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
        XCTAssertTrue(audioTracks.isEmpty, "Silent fallback Canvas export must omit audio cleanly when no permitted audio source is supplied")
        XCTAssertFalse(artifact.hasAudioTrack)
        XCTAssertEqual(artifact.audioStatus, .silentFallback(.streamingSourceNotExportable))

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

    func testAnimatedCanvasExportWithPermittedAudioProducesSynchronizedH264AndAACMP4() async throws {
        let clipURL = try await Self.makeSyntheticCanvasClip(durationSeconds: 0.6, fps: 10, size: CGSize(width: 360, height: 640))
        let audioURL = try Self.makeSyntheticAudioM4A(durationSeconds: 3.5)
        defer {
            try? FileManager.default.removeItem(at: clipURL)
            try? FileManager.default.removeItem(at: audioURL)
        }

        let artwork = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80)).image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
        }
        let artifact = try await SnapchatCanvasExporter.exportCanvasVideo(
            clipURL: clipURL,
            title: "Local Track",
            artist: "Independent Artist",
            artwork: artwork,
            colors: .fallback,
            audioSource: SnapchatAudioSource(url: audioURL, startTimeSeconds: 1.2, exportPermitted: true),
            maxDurationSeconds: 1.2,
            fps: 10
        )
        defer { SnapchatCanvasExporter.cleanup(url: artifact.fileURL) }

        XCTAssertTrue(artifact.isAnimatedCanvas)
        XCTAssertTrue(artifact.hasAudioTrack)
        if case .includedAAC(let excerptSeconds) = artifact.audioStatus {
            XCTAssertGreaterThan(excerptSeconds, 0.9)
        } else {
            XCTFail("Expected includedAAC status, got \(artifact.audioStatus)")
        }

        let exportedAsset = AVURLAsset(url: artifact.fileURL)
        let videoTracks = try await exportedAsset.loadTracks(withMediaType: .video)
        let audioTracks = try await exportedAsset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(videoTracks.count, 1)
        XCTAssertEqual(audioTracks.count, 1, "Exported MP4 must contain synchronized AAC audio track")

        let videoTrack = try XCTUnwrap(videoTracks.first)
        let naturalSize = try await videoTrack.load(.naturalSize)
        XCTAssertEqual(naturalSize, CGSize(width: 1080, height: 1920))

        let audioTrack = try XCTUnwrap(audioTracks.first)
        let audioRange = try await audioTrack.load(.timeRange)
        let sampleBytes = try await audioTrack.load(.totalSampleDataLength)
        XCTAssertLessThan(audioRange.start.seconds, 0.1, "Audio PTS must rebase to .zero even when excerpt starts mid-track")
        XCTAssertGreaterThan(audioRange.duration.seconds, 0.85)
        XCTAssertGreaterThan(sampleBytes, 0)
    }

    func testAudioExportPolicyRestrictsStreamingSourcesAndPermitsImportedLocalFiles() async throws {
        let streamingSong = Song(videoId: "dQw4w9WgXcQ", title: "Stream Song", artist: "Artist")
        XCTAssertEqual(
            SnapchatAudioExportPolicy.evaluate(song: streamingSong, localOrigin: nil),
            .restricted(.streamingSourceNotExportable)
        )

        let audioURL = try Self.makeSyntheticAudioM4A(durationSeconds: 1.2)
        defer { try? FileManager.default.removeItem(at: audioURL) }

        let downloadedStreamSong = Song(
            videoId: "dQw4w9WgXcQ",
            title: "Downloaded Stream",
            artist: "Artist",
            localUri: audioURL.absoluteString
        )
        XCTAssertEqual(
            SnapchatAudioExportPolicy.evaluate(song: downloadedStreamSong, localOrigin: .download),
            .restricted(.streamingSourceNotExportable)
        )

        let importedSong = Song(
            videoId: "\(LocalMusicImporter.idPrefix)test123",
            title: "My Local Track",
            artist: "Self",
            localUri: audioURL.absoluteString
        )
        XCTAssertEqual(
            SnapchatAudioExportPolicy.evaluate(song: importedSong, localOrigin: .imported, preferredStartSeconds: 0.4),
            .permitted(audioURL: audioURL, startTimeSeconds: 0.4)
        )

        // When exportPermitted is false, exporter preserves silent Canvas without adding audio.
        let clipURL = try await Self.makeSyntheticCanvasClip(durationSeconds: 0.6, fps: 10, size: CGSize(width: 360, height: 640))
        defer { try? FileManager.default.removeItem(at: clipURL) }
        let silentArtifact = try await SnapchatCanvasExporter.exportCanvasVideo(
            clipURL: clipURL,
            title: "Restricted",
            artist: "Artist",
            artwork: nil,
            colors: .fallback,
            audioSource: SnapchatAudioSource(url: audioURL, startTimeSeconds: 0, exportPermitted: false),
            maxDurationSeconds: 0.8,
            fps: 10
        )
        defer { SnapchatCanvasExporter.cleanup(url: silentArtifact.fileURL) }
        XCTAssertFalse(silentArtifact.hasAudioTrack)
        let exportedAudios = try await AVURLAsset(url: silentArtifact.fileURL).loadTracks(withMediaType: .audio)
        XCTAssertTrue(exportedAudios.isEmpty)
    }

    func testCreativeKitLitePayloadAndFallbackHandlingNeverFallsBackSilently() async throws {
        // Configuration ignores unresolved Xcode placeholders and accepts genuine IDs.
        let emptyConfig = SnapchatCreativeKitConfiguration.resolved(clientIDOverride: "$(SNAPCHAT_CLIENT_ID)")
        XCTAssertFalse(emptyConfig.isConfigured)
        XCTAssertEqual(
            SnapchatAvailability.creativeKitReadiness(configuration: emptyConfig, canOpenURL: { $0.scheme == "snapchat" }),
            .missingClientID
        )
        XCTAssertEqual(
            SnapchatAvailability.creativeKitReadiness(configuration: emptyConfig, canOpenURL: { _ in false }),
            .notInstalled
        )

        let validConfig = SnapchatCreativeKitConfiguration(clientID: "test-snap-client-123", appDisplayName: "BitChord")
        XCTAssertEqual(
            SnapchatAvailability.creativeKitReadiness(configuration: validConfig, canOpenURL: { $0.scheme == "snapchat" }),
            .ready
        )

        let artifact = try SnapchatCanvasExporter.exportStaticArtifact(
            title: "Midnight City",
            artist: "M83",
            artwork: nil,
            colors: .fallback
        )
        defer { SnapchatCanvasExporter.cleanup(url: artifact.fileURL) }

        let pasteboard = MockSnapchatPasteboardWriter(nextChangeCount: 42)
        var openedURL: URL?
        let result = await SnapchatCreativeKitSharer.share(
            artifact: artifact,
            caption: "Midnight City — M83",
            configuration: validConfig,
            canOpenURL: { $0.scheme == "snapchat" },
            openURL: { url in
                openedURL = url
                return true
            },
            pasteboard: pasteboard
        )
        XCTAssertEqual(result, .openedSnapchatPreview)
        XCTAssertEqual(openedURL?.scheme, "snapchat")
        XCTAssertEqual(openedURL?.host, "creativekit")
        XCTAssertEqual(openedURL?.path, "/preview/1")
        let queryItems = URLComponents(url: try XCTUnwrap(openedURL), resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(queryItems.first(where: { $0.name == "checkcount" })?.value, "42")
        XCTAssertEqual(queryItems.first(where: { $0.name == "clientId" })?.value, "test-snap-client-123")
        XCTAssertEqual(pasteboard.writtenItems.first?[SnapchatCreativeKitKeys.clientID] as? String, "test-snap-client-123")
        XCTAssertNotNil(pasteboard.writtenItems.first?[SnapchatCreativeKitKeys.backgroundImage] as? Data)

        // Missing Client ID and not-installed errors never open Snapchat or silently fall back.
        let modelMissing = SnapchatShareModel(
            snapchatStatus: .installed,
            configuration: emptyConfig,
            prepare: { artifact }
        )
        modelMissing.startPreparing()
        await waitUntil("missing client id artifact prepared") { !modelMissing.isPreparing && modelMissing.artifact != nil }
        let missingDispatch = await modelMissing.shareNativelyToSnapchat(caption: "Test")
        XCTAssertEqual(missingDispatch, .failed(.missingClientID))
        XCTAssertEqual(modelMissing.nativeShareError, .missingClientID)
        XCTAssertFalse(modelMissing.didOpenSnapchat)

        let modelNotInstalled = SnapchatShareModel(
            snapchatStatus: .notInstalled,
            configuration: validConfig,
            prepare: { artifact }
        )
        modelNotInstalled.startPreparing()
        await waitUntil("not installed artifact prepared") { !modelNotInstalled.isPreparing && modelNotInstalled.artifact != nil }
        let notInstalledDispatch = await modelNotInstalled.shareNativelyToSnapchat(caption: "Test")
        XCTAssertEqual(notInstalledDispatch, .failed(.snapchatNotInstalled))
        XCTAssertEqual(modelNotInstalled.nativeShareError, .snapchatNotInstalled)
        XCTAssertFalse(modelNotInstalled.didOpenSnapchat)
    }

    // MARK: - Synthetic Clip Fixtures

    private nonisolated static func makeSyntheticAudioM4A(durationSeconds: Double) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("synthetic-audio-\(UUID().uuidString)")
            .appendingPathExtension("m4a")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 128_000,
        ])
        let frameCount = AVAudioFrameCount(durationSeconds * 44_100)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buffer.frameLength = frameCount
        for channel in 0..<2 {
            if let samples = buffer.floatChannelData?[channel] {
                for idx in 0..<Int(frameCount) {
                    samples[idx] = Float(sin(2.0 * .pi * 440.0 * Double(idx) / 44_100.0) * 0.25)
                }
            }
        }
        try file.write(from: buffer)
        return url
    }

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

private final class MockSnapchatPasteboardWriter: SnapchatPasteboardWriting {
    let nextChangeCount: Int
    var writtenItems: [[String: Any]] = []
    var expirationDate: Date?

    init(nextChangeCount: Int) {
        self.nextChangeCount = nextChangeCount
    }

    func setItems(_ items: [[String: Any]], expirationDate: Date) -> Int {
        writtenItems = items
        self.expirationDate = expirationDate
        return nextChangeCount
    }
}
