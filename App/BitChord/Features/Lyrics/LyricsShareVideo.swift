import AVFoundation
import CoreVideo
import UIKit

/// Renders a `UIImage` lyrics card into a subtle animated MP4 clip for sharing (ports `LyricsShareVideo.kt`).
enum LyricsShareVideo {
    static func exportMP4(from cardImage: UIImage, durationSeconds: Double = 4.0, fps: Int32 = 30) async throws -> URL {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("bitchord-lyrics-\(UUID().uuidString)")
            .appendingPathExtension("mp4")

        let size = CGSize(
            width: max(2, Int(cardImage.size.width) & ~1),
            height: max(2, Int(cardImage.size.height) & ~1)
        )
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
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

        let totalFrames = max(1, Int(durationSeconds * Double(fps)))
        let cgImage = cardImage.cgImage

        for frameIndex in 0..<totalFrames {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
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
            ), let cgImage {
                let progress = Double(frameIndex) / Double(max(1, totalFrames - 1))
                let scale = 1.0 + 0.03 * sin(progress * .pi)
                let drawW = size.width * scale
                let drawH = size.height * scale
                let origin = CGPoint(x: (size.width - drawW) / 2, y: (size.height - drawH) / 2)
                ctx.draw(cgImage, in: CGRect(origin: origin, size: CGSize(width: drawW, height: drawH)))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            let pts = CMTime(value: CMTimeValue(frameIndex), timescale: fps)
            adaptor.append(buffer, withPresentationTime: pts)
        }

        input.markAsFinished()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
        if let error = writer.error { throw error }
        return outputURL
    }
}
