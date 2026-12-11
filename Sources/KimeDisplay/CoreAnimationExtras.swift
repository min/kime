import KimeCore
import UIKit

/// Content-mode and resizable-image helpers.
package enum CoreAnimationExtras {
    /// The `contentsGravity` for `contentMode`, or nil for `.redraw`.
    package static func contentsGravity(for contentMode: UIView.ContentMode) -> CALayerContentsGravity? {
        gravityTable.first { $0.mode == contentMode }?.gravity
    }

    /// The `contentMode` for `contentsGravity`; unknown values map to `.scaleToFill`.
    package static func contentMode(for contentsGravity: CALayerContentsGravity) -> UIView.ContentMode {
        gravityTable.first { $0.gravity == contentsGravity }?.mode ?? .scaleToFill
    }

    private static let gravityTable: [(mode: UIView.ContentMode, gravity: CALayerContentsGravity)] = [
        (.scaleToFill, .resize), (.scaleAspectFit, .resizeAspect), (.scaleAspectFill, .resizeAspectFill),
        (.center, .center), (.top, .bottom), (.bottom, .top), (.left, .left), (.right, .right),
        (.topLeft, .bottomLeft), (.topRight, .bottomRight), (.bottomLeft, .topLeft), (.bottomRight, .topRight),
    ]

    /// Sets `image` as `layer`'s contents, applying `contentsCenter` for stretchable cap insets.
    @MainActor package static func setResizableContents(_ image: UIImage, on layer: CALayer) {
        assert(
            image.resizingMode == .stretch || image.capInsets == .zero,
            "Image insets must be all-zero or resizingMode has to be .stretch; .tile is not supported by Core Animation's contentsCenter."
        )
        layer.contents = image.cgImage
        layer.contentsScale = image.scale
        layer.rasterizationScale = image.scale
        let imageSize = image.size
        let insets = image.capInsets

        let halfPixelFudge: CGFloat = 0.49
        let otherPixelFudge: CGFloat = 0.02
        var contentsCenter = CGRect(x: 0, y: 0, width: 1, height: 1)
        if insets.left > 0 || insets.right > 0 {
            contentsCenter.origin.x = (insets.left + halfPixelFudge) / imageSize.width
            contentsCenter.size.width = (imageSize.width - (insets.left + insets.right + 1) + otherPixelFudge)
                / imageSize.width
        }
        if insets.top > 0 || insets.bottom > 0 {
            contentsCenter.origin.y = (insets.top + halfPixelFudge) / imageSize.height
            contentsCenter.size.height = (imageSize.height - (insets.top + insets.bottom + 1) + otherPixelFudge)
                / imageSize.height
        }
        layer.contentsGravity = .resize
        layer.contentsCenter = contentsCenter
    }

    /// Resizable image of a filled rounded rect with a 1-pixel stretchable centre.
    package static func resizableRoundedImage(
        cornerRadius: CGFloat,
        cornerColor: UIColor?,
        fillColor: UIColor,
        borderColor: UIColor? = nil,
        borderWidth: CGFloat = 0,
        roundedCorners: UIRectCorner = .allCorners,
        scale: CGFloat
    ) -> UIImage {
        let cornerColor = cornerColor == .clear ? nil : cornerColor
        let dimension = cornerRadius * 2 + 1
        let bounds = CGRect(x: 0, y: 0, width: dimension, height: dimension)
        let cornerRadii = CGSize(width: cornerRadius, height: cornerRadius)
        let path = UIBezierPath(roundedRect: bounds, byRoundingCorners: roundedCorners, cornerRadii: cornerRadii)

        let result = NodeGraphics.makeImage(size: bounds.size, opaque: cornerColor != nil, scale: scale) { _ in
            var contextIsClean = true
            if let cornerColor {
                contextIsClean = false
                cornerColor.setFill()
                UIRectFillUsingBlendMode(bounds, .copy)
            }

            let canUseCopy = contextIsClean || fillColor.cgColor.alpha == 1
            fillColor.setFill()
            path.fill(with: canUseCopy ? .copy : .normal, alpha: 1)

            if let borderColor {
                borderColor.setStroke()
                let strokeRect = bounds.insetBy(dx: borderWidth / 2, dy: borderWidth / 2)
                let strokePath = UIBezierPath(
                    roundedRect: strokeRect,
                    byRoundingCorners: roundedCorners,
                    cornerRadii: cornerRadii
                )
                strokePath.lineWidth = borderWidth
                strokePath.stroke(with: borderColor.cgColor.alpha == 1 ? .copy : .normal, alpha: 1)
            }
        } ?? UIImage()

        let capInsets = UIEdgeInsets(top: cornerRadius, left: cornerRadius, bottom: cornerRadius, right: cornerRadius)
        return result.resizableImage(withCapInsets: capInsets, resizingMode: .stretch)
    }

    /// Whether `layer` currently has any animations attached.
    @MainActor package static func layerHasAnimations(_ layer: CALayer) -> Bool {
        !(layer.animationKeys() ?? []).isEmpty
    }
}

/// Delegate for clip-corner layers that suppresses implicit Core Animation actions.
package final class CornerLayerDelegate: NSObject, CALayerDelegate, Sendable {
    package static let shared = CornerLayerDelegate()

    package func action(for layer: CALayer, forKey event: String) -> (any CAAction)? {
        NSNull()
    }
}
