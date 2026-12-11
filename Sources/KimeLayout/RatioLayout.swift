import CoreGraphics
import Foundation
import KimeCore
import Synchronization

/// Lays out a child at a fixed height / width ratio, for content with an inherent ratio that can be scaled,
/// like photos or videos. A ratio of 0.5 is a flat rectangle, 2.0 is twice as tall as wide. Candidate sizes
/// are `flooredToPixel`.
public final class RatioLayout: LayoutContainer {
    public let core = LayoutContainerCore()
    private let _ratio: Mutex<CGFloat>

    /// `ratio` is height / width and must be strictly positive.
    public init(ratio: CGFloat, child: any LayoutElement) {
        assert(ratio > 0, "Ratio should be strictly positive, but received \(ratio)")
        _ratio = Mutex(ratio)
        self.child = child
    }

    /// Height / width.
    public var ratio: CGFloat {
        get { _ratio.withLock { $0 } }
        set {
            assert(isMutable, "Cannot set properties when layout spec is not mutable")
            _ratio.withLock { $0 = newValue }
        }
    }

    public func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        let ratio = ratio
        var sizeOptions: [CGSize] = []

        if sizeRange.max.width.isValidForSize {
            sizeOptions.append(sizeRange.clamp(size: CGSize(
                width: sizeRange.max.width,
                height: (ratio * sizeRange.max.width).flooredToPixel()
            )))
        }

        if sizeRange.max.height.isValidForSize {
            sizeOptions.append(sizeRange.clamp(size: CGSize(
                width: (sizeRange.max.height / ratio).flooredToPixel(),
                height: sizeRange.max.height
            )))
        }

        /// Selects the size closest to the desired ratio, keeping the first candidate when distances are
        /// equal.
        func distance(_ size: CGSize) -> CGFloat {
            abs((size.height / size.width) - ratio)
        }
        var bestSize: CGSize?
        for option in sizeOptions {
            if let best = bestSize {
                if distance(best) > distance(option) {
                    bestSize = option
                }
            } else {
                bestSize = option
            }
        }

        // If there is no max size in *either* dimension, we can't apply the ratio, so just pass our size range through.
        let childRange = bestSize.map { sizeRange.intersection(other: SizeRange(size: $0)) } ?? sizeRange
        let parentSize = bestSize ?? ParentSize.undefined
        guard let child else {
            assertionFailure("Child cannot be nil")
            return ComputedLayout(element: self, size: sizeRange.min)
        }
        var sublayout = child.measure(sizeRange: childRange, parentSize: parentSize)
        sublayout.position = .zero
        return ComputedLayout(element: self, size: sublayout.size, sublayouts: [sublayout])
    }

    /// `"RatioLayout (<ratio, 1 decimal>)"`.
    public var asciiArtName: String {
        "\(String(describing: type(of: self))) (\(String(format: "%.1f", Double(ratio))))"
    }
}
