import Foundation
import ImageIO
import Synchronization
import UIKit

/// An animated GIF, APNG, animated WebP or HEIC sequence decoded with Image I/O.
public final class ImageIOAnimatedImage: AnimatedImage {
    public let data: Data
    public let delays: [CFTimeInterval]
    public let loopCount: Int
    public let totalDuration: CFTimeInterval
    public let coverImage: UIImage?
    public let maxPixelSize: Int?
    public let pixelSize: CGSize

    public var frameCount: Int {
        delays.count
    }

    public var bytesPerFrame: Int {
        let size = frameSize
        return Int(size.width) * Int(size.height) * 4
    }

    private let decoder: Decoder

    public init?(data: Data, maxPixelSize: Int? = nil, scale: CGFloat = 1) {
        guard let imageSource = CGImageSourceCreateWithData(data as CFData, Self.sourceOptions),
              let animation = Self.animation(in: imageSource) else { return nil }
        self.data = data
        delays = animation.delays
        loopCount = animation.loopCount
        totalDuration = animation.delays.reduce(0, +)
        pixelSize = animation.pixelSize
        let canvas = Int(max(animation.pixelSize.width, animation.pixelSize.height))
        self.maxPixelSize = if let maxPixelSize, canvas > 0, maxPixelSize < canvas {
            maxPixelSize
        } else {
            nil
        }
        let options = Self.frameOptions(maxPixelSize: self.maxPixelSize ?? (canvas > 0 ? canvas : nil))
        coverImage = Self.decode(at: 0, in: imageSource, options: options)
            .map { UIImage(cgImage: $0, scale: scale, orientation: .up) }
        decoder = Decoder(data: data, options: options)
    }

    public func duration(index: Int) -> CFTimeInterval {
        delays.indices.contains(index) ? delays[index] : 0
    }

    public func frame(index: Int) async -> CGImage? {
        guard delays.indices.contains(index) else { return nil }
        return await decoder.decode(at: index)
    }

    public static func isAnimated(data: Data) -> Bool {
        guard let imageSource = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return false }
        return animation(in: imageSource) != nil
    }

    // MARK: - Decoding

    private var frameSize: CGSize {
        guard let maxPixelSize, pixelSize.width > 0, pixelSize.height > 0 else { return pixelSize }
        let factor = CGFloat(maxPixelSize) / max(pixelSize.width, pixelSize.height)
        return CGSize(width: (pixelSize.width * factor).rounded(.up), height: (pixelSize.height * factor).rounded(.up))
    }

    private actor Decoder {
        private let data: Data
        private let options: [String: any Sendable]
        private var source: CGImageSource?

        init(data: Data, options: [String: any Sendable]) {
            self.data = data
            self.options = options
        }

        func decode(at index: Int) -> CGImage? {
            guard !Task.isCancelled else { return nil }
            if source == nil {
                source = CGImageSourceCreateWithData(data as CFData, ImageIOAnimatedImage.sourceOptions)
            }
            guard let source else { return nil }
            return ImageIOAnimatedImage.decode(at: index, in: source, options: options)
        }
    }

    static var sourceOptions: CFDictionary {
        [kCGImageSourceShouldCache: false] as CFDictionary
    }

    static func frameOptions(maxPixelSize: Int?) -> [String: any Sendable] {
        var options: [String: any Sendable] = [
            kCGImageSourceCreateThumbnailFromImageAlways as String: true,
            kCGImageSourceCreateThumbnailWithTransform as String: true,
            kCGImageSourceShouldCacheImmediately as String: true,
            kCGImageSourceShouldCache as String: false,
        ]
        if let maxPixelSize {
            options[kCGImageSourceThumbnailMaxPixelSize as String] = maxPixelSize
        }
        return options
    }

    static func decode(at index: Int, in source: CGImageSource, options: [String: any Sendable]) -> CGImage? {
        if options[kCGImageSourceThumbnailMaxPixelSize as String] != nil,
           let frame = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) {
            return frame
        }
        return CGImageSourceCreateImageAtIndex(
            source,
            index,
            [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        )
    }

    // MARK: - Parsing

    static let defaultDelay: CFTimeInterval = 0.1
    static let minimumDelay: CFTimeInterval = 0.011

    private struct Format {
        let dictionary: CFString
        let delay: CFString
        let unclampedDelay: CFString
        let loopCount: CFString
        let defaultLoopCount: Int
    }

    private static var formats: [Format] {
        [
            Format(
                dictionary: kCGImagePropertyGIFDictionary,
                delay: kCGImagePropertyGIFDelayTime,
                unclampedDelay: kCGImagePropertyGIFUnclampedDelayTime,
                loopCount: kCGImagePropertyGIFLoopCount,
                defaultLoopCount: 1
            ),
            Format(
                dictionary: kCGImagePropertyPNGDictionary,
                delay: kCGImagePropertyAPNGDelayTime,
                unclampedDelay: kCGImagePropertyAPNGUnclampedDelayTime,
                loopCount: kCGImagePropertyAPNGLoopCount,
                defaultLoopCount: 0
            ),
            Format(
                dictionary: kCGImagePropertyWebPDictionary,
                delay: kCGImagePropertyWebPDelayTime,
                unclampedDelay: kCGImagePropertyWebPUnclampedDelayTime,
                loopCount: kCGImagePropertyWebPLoopCount,
                defaultLoopCount: 0
            ),
            Format(
                dictionary: kCGImagePropertyHEICSDictionary,
                delay: kCGImagePropertyHEICSDelayTime,
                unclampedDelay: kCGImagePropertyHEICSUnclampedDelayTime,
                loopCount: kCGImagePropertyHEICSLoopCount,
                defaultLoopCount: 0
            ),
        ]
    }

    private static func animation(in imageSource: CGImageSource)
        -> (delays: [CFTimeInterval], loopCount: Int, pixelSize: CGSize)? {
        let count = CGImageSourceGetCount(imageSource)
        guard count > 1 else { return nil }
        let firstFrame = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any] ?? [:]
        guard let format = formats.first(where: { format in
            guard let frame = firstFrame[format.dictionary] as? [CFString: Any] else { return false }
            return frame[format.delay] != nil || frame[format.unclampedDelay] != nil
        }) else { return nil }

        let delays = (0..<count).map { index -> CFTimeInterval in
            let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, index, nil) as? [CFString: Any]
            let frame = properties?[format.dictionary] as? [CFString: Any]
            let delay = (frame?[format.unclampedDelay] as? Double) ?? (frame?[format.delay] as? Double) ?? 0
            return Float(delay) >= Float(minimumDelay) ? delay : defaultDelay
        }
        let container = CGImageSourceCopyProperties(imageSource, nil) as? [CFString: Any]
        let loopCount = ((container?[format.dictionary] as? [CFString: Any])?[format.loopCount] as? Int)
            ?? format.defaultLoopCount
        let width = firstFrame[kCGImagePropertyPixelWidth] as? Double ?? 0
        let height = firstFrame[kCGImagePropertyPixelHeight] as? Double ?? 0
        return (delays, max(0, loopCount), CGSize(width: width, height: height))
    }
}
