import KimeCore
import KimeDisplay
import KimeLayout
import UIKit

public extension ImageModification {
    /// Clips the image to an ellipse and optionally strokes a border of `borderWidth` in `borderColor`.
    static func roundBorder(borderWidth: CGFloat, borderColor: UIColor?) -> ImageModification {
        ImageModification { originalImage, traitCollection in
            NodeGraphics.makeImage(
                traitCollection: traitCollection,
                size: originalImage.size,
                opaque: false,
                scale: originalImage.scale,
                sourceImage: originalImage
            ) { _ in
                let roundOutline = UIBezierPath(ovalIn: CGRect(origin: .zero, size: originalImage.size))

                // Make the image round.
                roundOutline.addClip()

                // Draw the original image.
                originalImage.draw(at: .zero, blendMode: .copy, alpha: 1)

                // Draw a border on top.
                if borderWidth > 0 {
                    borderColor?.setStroke()
                    roundOutline.lineWidth = borderWidth
                    roundOutline.stroke()
                }
            }
        }
    }

    /// Tints the image like a template image rendered with `color`. Resolves dynamic colours against the
    /// traits.
    static func tint(color: UIColor) -> ImageModification {
        ImageModification { originalImage, traitCollection in
            var modifiedImage = NodeGraphics.makeImage(
                traitCollection: traitCollection,
                size: originalImage.size,
                opaque: false,
                scale: originalImage.scale,
                sourceImage: originalImage
            ) { _ in
                // Set the colour and render the template.
                color.setFill()
                let templateImage = originalImage.withRenderingMode(.alwaysTemplate)
                templateImage.draw(at: .zero, blendMode: .copy, alpha: 1)
            }

            // If the original image was stretchy, keep it stretchy.
            if originalImage.capInsets != .zero {
                modifiedImage = modifiedImage?.resizableImage(
                    withCapInsets: originalImage.capInsets,
                    resizingMode: originalImage.resizingMode
                )
            }
            return modifiedImage
        }
    }
}
