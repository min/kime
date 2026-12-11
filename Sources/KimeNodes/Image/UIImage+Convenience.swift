import KimeCore
import KimeDisplay
import KimeLayout
import Synchronization
import UIKit

public extension UIImage {
    /// `UIImage(named:in:compatibleWith:)` behind a process-wide cache, avoiding UIKit's slower lookup for
    /// repeated names.
    static func cachedImage(name: String, traitCollection: UITraitCollection? = nil) -> UIImage? {
        guard !name.isEmpty else { return nil }
        var imageKey = name
        if let traitCollection {
            imageKey = "\(name)|\(traitCollection.horizontalSizeClass.rawValue)|\(traitCollection.verticalSizeClass.rawValue)|\(traitCollection.userInterfaceStyle.rawValue)"
        }
        let cache = NamedImageCache.shared
        if let image = cache.image(forKey: imageKey) {
            return image
        }
        guard let image = UIImage(named: name, in: nil, compatibleWith: traitCollection) else { return nil }
        cache.setImage(image, forKey: imageKey)
        return image
    }

    /// A resizable image of a rounded rect: corners outside the rounding filled with `cornerColor` (nil =
    /// clear), the inside with `fillColor`, optionally stroked with `borderColor`. Its cap insets make it
    /// stretch without distorting the corners.
    ///
    /// - Parameter scale: the image scale; 0 means the screen scale.
    static func resizableRoundedImage(
        cornerRadius: CGFloat,
        cornerColor: UIColor?,
        fillColor: UIColor,
        borderColor: UIColor? = nil,
        borderWidth: CGFloat = 1,
        roundedCorners: UIRectCorner = .allCorners,
        scale: CGFloat = 0,
        traitCollection: TraitCollection = .default
    ) -> UIImage {
        // Treat a clear corner colour as no corner colour.
        let cornerColor = cornerColor == .clear ? nil : cornerColor

        let dimension = cornerRadius * 2 + 1
        let bounds = CGRect(x: 0, y: 0, width: dimension, height: dimension)
        let cornerRadii = CGSize(width: cornerRadius, height: cornerRadius)
        // Build the path per call so the mutable path never crosses tasks.
        let path = UIBezierPath(roundedRect: bounds, byRoundingCorners: roundedCorners, cornerRadii: cornerRadii)

        // A supplied corner colour selects an opaque renderer.
        let result = NodeGraphics.makeImage(
            traitCollection: traitCollection,
            size: bounds.size,
            opaque: cornerColor != nil,
            scale: scale
        ) { _ in
            var contextIsClean = true
            if let cornerColor {
                contextIsClean = false
                cornerColor.setFill()
                // Copy "blend" mode is extra fast because it disregards any value currently in the
                // buffer and overrides directly.
                UIRectFillUsingBlendMode(bounds, .copy)
            }

            let canUseCopy = contextIsClean || fillColor.cgColor.alpha == 1
            fillColor.setFill()
            path.fill(with: canUseCopy ? .copy : .normal, alpha: 1)

            if let borderColor {
                borderColor.setStroke()
                // Inset the border fully inside the filled path (not halfway on each side of it).
                let strokeRect = bounds.insetBy(dx: borderWidth / 2, dy: borderWidth / 2)
                let strokePath = UIBezierPath(
                    roundedRect: strokeRect,
                    byRoundingCorners: roundedCorners,
                    cornerRadii: cornerRadii
                )
                strokePath.lineWidth = borderWidth
                let canUseCopy = borderColor.cgColor.alpha == 1
                strokePath.stroke(with: canUseCopy ? .copy : .normal, alpha: 1)
            }
        } ?? UIImage()

        let capInsets = UIEdgeInsets(top: cornerRadius, left: cornerRadius, bottom: cornerRadius, right: cornerRadius)
        return result.resizableImage(withCapInsets: capInsets, resizingMode: .stretch)
    }
}

/// The process-wide cache behind `UIImage.cachedImage(named:compatibleWith:)`. `NSCache` is not `Sendable` in
/// Swift, so this is a locked dictionary emptied on memory warnings (what NSCache did); it needs no limit:
/// these images hold compressed data and are small next to rendered backing stores.
private final class NamedImageCache: Sendable {
    static let shared = NamedImageCache()

    private let images = Mutex<[String: UIImage]>([:])

    private init() {
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.images.withLock { $0.removeAll() }
        }
    }

    func image(forKey key: String) -> UIImage? {
        images.withLock { $0[key] }
    }

    func setImage(_ image: UIImage, forKey key: String) {
        images.withLock { $0[key] = image }
    }
}
