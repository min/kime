import Foundation
import KimeNodes
import Nuke
import UIKit

// An `AnimatedImage` for Kime's image node over Nuke's `AnimatedImageSource`: Nuke parses the frame
// count, the corrected per-frame delays and the loop count, and its frame decoder produces frames
// off the main thread at the size the node asked for. Kime's image node buffers them ahead of the
// play head.

/// An animated GIF, APNG, animated WebP or HEIC/AVIF sequence that Kime's image node can play.
public final class NukeAnimatedImage: KimeNodes.AnimatedImage {
    /// Nuke's description of the animation (frame count, delays, loop count, canvas size).
    public let source: AnimatedImageSource

    /// The first frame, as the pipeline decoded it (a thumbnail for a downsampled request).
    public let coverImage: UIImage?

    /// The longest side of the frames, in pixels, or nil for the stored size.
    public let maxPixelSize: CGFloat?

    private let decoder: any AnimatedImageFrameDecoding

    /// An animation whose frames are decoded with at most `maxPixelSize` pixels on the longer side.
    public init(source: AnimatedImageSource, coverImage: UIImage?, maxPixelSize: CGFloat? = nil) {
        self.source = source
        self.coverImage = coverImage
        self.maxPixelSize = maxPixelSize
        decoder = source.makeFrameDecoder(context: AnimatedImageFrameDecodingContext(maxPixelSize: maxPixelSize))
    }

    /// An animation with frames at the size `request` asks for.
    public convenience init(source: AnimatedImageSource, coverImage: UIImage?, request: KimeNodes.ImageRequest) {
        let maxPixelSize = request.decodingMaxPixelSize(imagePixelSize: source.size).map { CGFloat($0) }
        self.init(source: source, coverImage: coverImage, maxPixelSize: maxPixelSize)
    }

    /// Parses `data`; nil if it is not an animated image with at least two frames.
    public convenience init?(data: Data, maxPixelSize: CGFloat? = nil) {
        guard let source = AnimatedImageSource(data: data) else { return nil }
        self.init(source: source, coverImage: nil, maxPixelSize: maxPixelSize)
    }

    public var frameCount: Int {
        source.frameCount
    }

    public var loopCount: Int {
        source.loopCount
    }

    public var totalDuration: CFTimeInterval {
        source.duration
    }

    public func duration(index: Int) -> CFTimeInterval {
        source.delays.indices.contains(index) ? source.delays[index] : 0
    }

    /// The frame at `index`, decoded by Nuke's frame decoder off the calling thread; nil past the end.
    public func frame(index: Int) async -> CGImage? {
        guard index >= 0, index < source.frameCount else { return nil }
        return await decoder.decode(at: index)
    }

    /// The size of one decoded frame.
    public var bytesPerFrame: Int {
        guard let maxPixelSize, maxPixelSize > 0 else { return source.bytesPerFrame }
        let longest = max(source.size.width, source.size.height)
        guard longest > maxPixelSize else { return source.bytesPerFrame }
        let factor = maxPixelSize / longest
        return Int(source.size.width * factor) * Int(source.size.height * factor) * 4
    }
}
