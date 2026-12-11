import KimeCore
import KimeLayout
import UIKit

/// Bitmap drawing helpers. Named `Graphics` to avoid SwiftUI's `GraphicsContext`.
public enum NodeGraphics {
    /// Draws `work` into a new image of `size` using `UIGraphicsImageRenderer`, with `traitCollection`
    /// applied (dynamic colours resolve against it). With a `sourceImage`, its renderer format (colour space,
    /// bits per component) is reused. A `scale` of 0 means the screen scale. Returns nil if `size` is empty,
    /// or if `isCancelled` returns true before or after `work` runs (the image is then not created).
    public static func makeImage(
        traitCollection: TraitCollection = .default,
        size: CGSize,
        opaque: Bool,
        scale: CGFloat,
        sourceImage: UIImage? = nil,
        isCancelled: (@Sendable () -> Bool)? = nil,
        work: (CGContext) -> Void
    ) -> UIImage? {
        if let isCancelled, isCancelled() {
            return nil
        }
        guard size.width > 0, size.height > 0 else { return nil }
        let format = rendererFormat(opaque: opaque, scale: scale, sourceImage: sourceImage)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let uiTraitCollection = traitCollection.uiTraitCollection
        var image: UIImage?
        // Not `image(actions:)`: it cannot skip creating the image when cancelled at the last moment.
        do {
            try renderer.runDrawingActions { rendererContext in
                uiTraitCollection.performAsCurrent {
                    work(rendererContext.cgContext)
                }
            } completionActions: { rendererContext in
                if isCancelled?() != true {
                    image = (rendererContext as? UIGraphicsImageRendererContext)?.currentImage
                }
            }
        } catch {
            assertionFailure("Error drawing: \(error)")
        }
        return image
    }

    /// The renderer format for these options.
    package static func rendererFormat(
        opaque: Bool,
        scale: CGFloat,
        sourceImage: UIImage?
    ) -> UIGraphicsImageRendererFormat {
        let format: UIGraphicsImageRendererFormat
        if let sourceImage {
            // Template images are black and transparent; their format would assume a grayscale
            // colour space, but a template image must tint to any colour.
            format = sourceImage.renderingMode == .alwaysTemplate ? .preferred() : sourceImage.imageRendererFormat
        } else {
            format = .preferred()
            format.preferredRange = .standard
        }
        format.opaque = opaque
        if scale != 0 || sourceImage != nil {
            format.scale = scale
        }
        return format
    }
}
