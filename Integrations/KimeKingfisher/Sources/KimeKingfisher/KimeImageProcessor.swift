import Foundation
import ImageIO
import KimeNodes
import Kingfisher
import Synchronization
import UIKit

// The Kingfisher processor and cache serializer the loader adds to every request.
// `KimeImageProcessor` decodes downloaded data at the request's target pixel size with Image I/O
// (`CGImageSourceCreateThumbnailAtIndex`, on Kingfisher's processing queue), with the same rule as
// Kime's `URLSessionImageLoader` (`ImageRequest.decodingMaxPixelSize(imagePixelSize:)`: fill or fit
// the size bucket, never enlarge), at the request's scale. Animated data (GIF, APNG, animated WebP,
// HEIC sequences) becomes Kime's `ImageIOAnimatedImage`, whose frames the image node decodes ahead
// off the main thread; Kingfisher gets its downsampled first frame, which `AnimatedCoverRegistry`
// maps back to the animation. Kingfisher's memory cache keeps the cover, so a memory hit plays again.
// `KimeCacheSerializer` writes an animation's encoded data to the disk cache (and reads it back as an
// animation at the request's size); still images go through the app's serializer.

/// Remembers which animation each cover image (the `UIImage` Kingfisher handles and caches for an
/// animation) belongs to. Entries hold the cover weakly: an animation lives as long as Kingfisher (or
/// a node) keeps its cover.
final class AnimatedCoverRegistry: Sendable {
    private struct Entry: Sendable {
        weak var cover: UIImage?
        let animatedImage: ImageIOAnimatedImage
    }

    private struct State: Sendable {
        var entries: [ObjectIdentifier: Entry] = [:]
        /// The entry count after the last pruning; pruning runs when it has doubled.
        var prunedCount = 16
    }

    static let shared = AnimatedCoverRegistry()

    private let state = Mutex(State())

    /// The cover image of `animatedImage`, registered; nil if it has no decodable first frame.
    func cover(for animatedImage: ImageIOAnimatedImage) -> UIImage? {
        // A wrapper of the same pixels, not the animation's own `coverImage`: the entry holds the
        // animation, which holds its cover, so registering that would never let the entry go.
        guard let ownCover = animatedImage.coverImage, let cgImage = ownCover.cgImage else { return nil }
        let cover = UIImage(cgImage: cgImage, scale: ownCover.scale, orientation: ownCover.imageOrientation)
        state.withLock { state in
            state.entries[ObjectIdentifier(cover)] = Entry(cover: cover, animatedImage: animatedImage)
            if state.entries.count >= 2 * state.prunedCount {
                state.entries = state.entries.filter { $0.value.cover != nil }
                state.prunedCount = max(16, state.entries.count)
            }
        }
        return cover
    }

    /// The number of entries, live or not yet pruned (for tests).
    var entryCount: Int {
        state.withLock { $0.entries.count }
    }

    /// The animation `image` is the cover of, if any.
    func animatedImage(for image: UIImage) -> ImageIOAnimatedImage? {
        state.withLock { state in
            guard let entry = state.entries[ObjectIdentifier(image)], entry.cover === image else { return nil }
            return entry.animatedImage
        }
    }

    /// The registered cover of an animation decoded from `data` for `request` (nil if the data is not
    /// an animation).
    func cover(decoding data: Data, for request: KimeNodes.ImageRequest?) -> UIImage? {
        guard ImageIOAnimatedImage.isAnimated(data: data) else { return nil }
        let maxPixelSize = request.flatMap { request in
            KimeImageProcessor.pixelSize(of: data).flatMap { request.decodingMaxPixelSize(imagePixelSize: $0) }
        }
        let scale = maxPixelSize == nil ? 1 : request?.scale ?? 1
        guard let animated = ImageIOAnimatedImage(data: data, maxPixelSize: maxPixelSize, scale: scale) else { return nil }
        return cover(for: animated)
    }
}

/// Downsamples to a Kime request's target size (after the app's own processor, if any) and decodes
/// animations for Kime's image node.
public struct KimeImageProcessor: Kingfisher.ImageProcessor {
    /// The request the image is for.
    public let request: KimeNodes.ImageRequest
    /// The app's processor, run first (`DefaultImageProcessor` when there is none).
    public let base: any Kingfisher.ImageProcessor

    /// Part of Kingfisher's cache key: the size bucket, content mode and scale, the request's
    /// cache-relevant options, and the base processor's identifier.
    public let identifier: String

    public init(request: KimeNodes.ImageRequest, base: any Kingfisher.ImageProcessor = DefaultImageProcessor.default) {
        self.request = request
        self.base = base
        var identifier = "com.kime.image"
        if let pixelSize = request.targetPixelSize {
            identifier += "#\(Int(pixelSize.width))x\(Int(pixelSize.height))-\(request.contentMode)@\(request.scale)x"
        }
        for option in request.cacheKey.options {
            identifier += ";\(option)"
        }
        if !base.identifier.isEmpty {
            identifier += "|\(base.identifier)"
        }
        self.identifier = identifier
    }

    private var hasBaseProcessor: Bool {
        !base.identifier.isEmpty
    }

    public func process(item: ImageProcessItem, options: KingfisherParsedOptionsInfo) -> UIImage? {
        switch item {
        case .data(let data):
            if hasBaseProcessor {
                return base.process(item: item, options: options).flatMap(downsampled)
            }
            return decode(data, options: options)
        case .image(let image):
            if AnimatedCoverRegistry.shared.animatedImage(for: image) != nil {
                return image
            }
            let processed = hasBaseProcessor ? base.process(item: item, options: options) : image
            return processed.flatMap(downsampled)
        }
    }

    /// Decodes `data`: an animation, a thumbnail at the target size, or the whole image.
    private func decode(_ data: Data, options: KingfisherParsedOptionsInfo) -> UIImage? {
        if let cover = AnimatedCoverRegistry.shared.cover(decoding: data, for: request) {
            return cover
        }
        guard let source = CGImageSourceCreateWithData(
            data as CFData,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ),
            CGImageSourceGetCount(source) > 0 else { return nil }
        if let pixelSize = Self.pixelSize(of: source),
           let maxPixelSize = request.decodingMaxPixelSize(imagePixelSize: pixelSize) {
            let thumbnailOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ]
            if let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) {
                return UIImage(cgImage: thumbnail, scale: request.scale, orientation: .up)
            }
        }
        return DefaultImageProcessor.default.process(item: .data(data), options: options)
    }

    /// `image` scaled down to the target size, or `image` when it is not larger than needed.
    private func downsampled(_ image: UIImage) -> UIImage? {
        let pixelSize = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        guard let maxPixelSize = request.decodingMaxPixelSize(imagePixelSize: pixelSize) else { return image }
        let factor = CGFloat(maxPixelSize) / max(pixelSize.width, pixelSize.height)
        let target = CGSize(
            width: max(1, (pixelSize.width * factor).rounded()),
            height: max(1, (pixelSize.height * factor).rounded())
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = request.scale
        let size = CGSize(width: target.width / request.scale, height: target.height / request.scale)
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// The pixel size of the first image in `data` as displayed.
    static func pixelSize(of data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(
            data as CFData,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ) else { return nil }
        return pixelSize(of: source)
    }

    /// The pixel size of the first image as displayed (width and height swapped for EXIF orientations
    /// 5–8).
    static func pixelSize(of source: CGImageSource) -> CGSize? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? UInt32 ?? 1
        return (5...8).contains(orientation) ? CGSize(width: height, height: width) : CGSize(
            width: width,
            height: height
        )
    }
}

/// Keeps animations' encoded data in the disk cache; everything else goes through `base`.
public struct KimeCacheSerializer: CacheSerializer {
    /// The app's serializer (`DefaultCacheSerializer` when there is none).
    public let base: any CacheSerializer

    public init(base: any CacheSerializer = DefaultCacheSerializer.default) {
        self.base = base
    }

    public var originalDataUsed: Bool {
        base.originalDataUsed
    }

    public var producesDecodableImageData: Bool {
        false
    }

    public func data(with image: UIImage, original: Data?) -> Data? {
        if let animated = AnimatedCoverRegistry.shared.animatedImage(for: image) {
            return animated.data
        }
        return base.data(with: image, original: original)
    }

    /// An animation (decoded at the size of the request in `options.processor`), or `base`'s image.
    public func image(with data: Data, options: KingfisherParsedOptionsInfo) -> UIImage? {
        let request = (options.processor as? KimeImageProcessor)?.request
        if let cover = AnimatedCoverRegistry.shared.cover(decoding: data, for: request) {
            return cover
        }
        return base.image(with: data, options: options)
    }
}
