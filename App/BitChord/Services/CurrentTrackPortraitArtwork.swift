import AVFoundation
import BitChordCore
import CoreGraphics
import CoreVideo
import CryptoKit
import Foundation
import Playback

/// Offers a visually motionless 3:4 portrait to the iOS 26 system artwork API.
/// The OS decides whether to show it. This service owns metadata only; it never
/// creates a player, changes the audio session, or downloads a music video.
@MainActor
final class CurrentTrackPortraitArtwork {
    let diagnostic = LockArtDiagnostic()
    private let prepare: @Sendable (PlayableItem) async -> NowPlayingAnimatedArtwork?
    private let publish: @MainActor ([NowPlayingAnimatedArtwork]) -> Void
    private let supported: @MainActor () -> Bool
    private let delay: Duration
    private var tracker: ChangeTracker?
    private var task: Task<Void, Never>?
    private var generation: UInt64 = 0

    private struct Key: Equatable {
        let itemID: String
        let artworkURL: URL?
        init(_ item: PlayableItem) {
            itemID = item.id
            artworkURL = item.artworkURL
        }
    }

    private var wanted: Key?

    init(
        supported: @escaping @MainActor () -> Bool,
        delay: Duration = .milliseconds(500),
        prepare: @escaping @Sendable (PlayableItem) async -> NowPlayingAnimatedArtwork?,
        publish: @escaping @MainActor ([NowPlayingAnimatedArtwork]) -> Void
    ) {
        self.supported = supported
        self.delay = delay
        self.prepare = prepare
        self.publish = publish
    }

    convenience init(app: AppModel) {
        self.init(
            supported: { CurrentTrackCanvas.systemTallSkip() == nil },
            prepare: { [weak app] item in
                guard let square = await LockScreenStaticArtwork.resolveImage(for: item, remoteArtworkResolver: { [weak app] song in
                    let service = await MainActor.run { app.map(LiveDownloadsService.init(model:)) }
                    return await service?.remoteArtwork(for: song)
                }), !Task.isCancelled else { return nil }
                return try? await PortraitArtworkAssetStore.shared.artwork(for: square, itemID: item.id)
            },
            publish: { [weak app] in app?.player.engine.nowPlayingAnimatedArtworks = $0 }
        )
    }

    func follow(app: AppModel) {
        tracker?.cancel()
        tracker = ChangeTracker.track({ [weak app] in
            app?.player.engine.currentItem.map(Key.init)
        }) { [weak self, weak app] _ in
            self?.request(app?.player.engine.currentItem)
        }
    }

    /// A request is keyed by the engine slot and artwork URL. Even A → B → A
    /// cannot publish a stale completion, because each turn has its own generation.
    @discardableResult
    func request(_ item: PlayableItem?) -> Task<Void, Never>? {
        let key = item.map(Key.init)
        guard key != wanted else { return task }
        wanted = key
        generation &+= 1
        let token = generation
        task?.cancel()
        task = nil
        publish([])
        guard let item else {
            diagnostic.decision = "no song"
            return nil
        }
        guard supported() else {
            diagnostic.decision = "static square: 3x4 not offered"
            return nil
        }

        diagnostic.decision = "preparing still portrait"
        let prepare = self.prepare
        let delay = self.delay
        let work = Task(priority: .utility) { [weak self] in
            do {
                // Debounce rapid skips and keep encoding away from initial playback setup.
                try await Task.sleep(for: delay)
                let artwork = await prepare(item)
                guard !Task.isCancelled, let self, self.generation == token else { return }
                guard let artwork, artwork.itemID == item.id else {
                    self.diagnostic.decision = "static square: portrait unavailable"
                    return
                }
                self.publish([artwork])
                self.diagnostic.decision = "motionless 3x4 offered to iOS"
            } catch {
                // Cancelled/failed preparation leaves the ordinary still cover in place.
            }
        }
        task = work
        return work
    }
}

/// A bounded-duration silent clip of the *same* rendered frame. Apple requires a
/// local video URL for its portrait artwork slot, even when no motion is wanted.
/// Files live in a per-process cache directory so URLs remain valid throughout
/// the artwork lifetime; old session directories are reclaimed on future launches.
actor PortraitArtworkAssetStore {
    static let shared = PortraitArtworkAssetStore()
    private let root: URL
    private var preparedRoot = false
    private final class Preview: NSObject {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }
    private let previews: NSCache<NSString, Preview> = {
        let cache = NSCache<NSString, Preview>()
        cache.countLimit = 6
        return cache
    }()

    init(root: URL = (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        ?? FileManager.default.temporaryDirectory)
        .appendingPathComponent("BitChordStillPortraits", isDirectory: true)) {
        self.root = root
    }

    func artwork(for image: CGImage, itemID: String) async throws -> NowPlayingAnimatedArtwork {
        try Task.checkCancellation()
        try prepareRoot()
        // Include dimensions and pixels, not a track name or a possibly reused URL.
        let id: String
        if let data = image.dataProvider?.data {
            let digest = SHA256.hash(data: data as Data)
            id = "still-v1-\(image.width)x\(image.height)-" + digest.map { String(format: "%02x", $0) }.joined()
        } else {
            id = "still-v1-\(UUID().uuidString)"
        }
        let url = root.appendingPathComponent(id).appendingPathExtension("mp4")
        guard let frame = previews.object(forKey: id as NSString)?.image
            ?? LockScreenStaticArtwork.preparePortrait(image, seedKey: id) else {
            throw PortraitArtworkClip.Error.invalidImage
        }
        previews.setObject(Preview(frame), forKey: id as NSString)
        try Task.checkCancellation()
        if !FileManager.default.fileExists(atPath: url.path) {
            // Use a unique intermediate file: concurrent or cancelled requests for the
            // same cover cannot expose a partially written asset to the OS.
            let temporary = root.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
            defer { try? FileManager.default.removeItem(at: temporary) }
            try await PortraitArtworkClip.write(frame, to: temporary)
            try Task.checkCancellation()
            if !FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.moveItem(at: temporary, to: url)
            }
        }
        return NowPlayingAnimatedArtwork(
            fileURL: url,
            pixels: LockScreenStaticArtwork.portraitCanvasSize,
            artworkID: id,
            itemID: itemID,
            previewImage: frame
        )
    }

    private func prepareRoot() throws {
        guard !preparedRoot else { return }
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableRoot = root
        try? mutableRoot.setResourceValues(values)
        let cutoff = Date().addingTimeInterval(-7 * 24 * 60 * 60)
        if let files = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) {
            for file in files where file.pathExtension.lowercased() == "mp4" {
                if let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                   date < cutoff {
                    try? fm.removeItem(at: file)
                }
            }
        }
        preparedRoot = true
    }
}

/// Writes video metadata only: no audio input, no playback, no frame transforms.
/// A short fixed frame rate and a bounded input-readiness wait cap the work.
enum PortraitArtworkClip {
    enum Error: Swift.Error {
        case invalidImage, cannotAddInput, cannotStart, bufferUnavailable, appendFailed, finishFailed, timedOut
    }

    static func write(_ image: CGImage, to url: URL) async throws {
        guard image.width > 0, image.height > 0, image.width % 2 == 0, image.height % 2 == 0 else {
            throw Error.invalidImage
        }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: image.width,
            AVVideoHeightKey: image.height,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: image.width,
            kCVPixelBufferHeightKey as String: image.height,
        ])
        guard writer.canAdd(input) else { throw Error.cannotAddInput }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Error.cannotStart }
        writer.startSession(atSourceTime: .zero)
        defer {
            if writer.status == .writing { writer.cancelWriting() }
        }
        guard let pool = adaptor.pixelBufferPool else { throw Error.bufferUnavailable }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
              let buffer else { throw Error.bufferUnavailable }
        try draw(image, into: buffer)
        let fps: Int32 = 6
        let frameCount = 12
        let deadline = ContinuousClock.now + .seconds(8)
        for index in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                try Task.checkCancellation()
                guard writer.status == .writing else { throw writer.error ?? Error.appendFailed }
                guard ContinuousClock.now < deadline else { throw Error.timedOut }
                try await Task.sleep(for: .milliseconds(10))
            }
            try Task.checkCancellation()
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: fps)) else {
                throw writer.error ?? Error.appendFailed
            }
        }
        writer.endSession(atSourceTime: CMTime(value: Int64(frameCount), timescale: fps))
        input.markAsFinished()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
        guard writer.status == .completed else { throw writer.error ?? Error.finishFailed }
    }

    private static func draw(_ image: CGImage, into buffer: CVPixelBuffer) throws {
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else {
            throw Error.bufferUnavailable
        }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let address = CVPixelBufferGetBaseAddress(buffer),
              let context = CGContext(
                data: address, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
              ) else { throw Error.bufferUnavailable }
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.fill(rect)
        context.draw(image, in: rect)
    }
}
