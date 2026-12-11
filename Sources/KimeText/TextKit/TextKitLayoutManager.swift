import UIKit

// Upstream: TextKit/ASLayoutManager.h/.mm

/// Layout manager that honours `.foregroundColor` for links (NSLayoutManager otherwise draws links
/// in a hard-coded color).
final class TextKitLayoutManager: NSLayoutManager {
    override func showCGGlyphs(
        _ glyphs: UnsafePointer<CGGlyph>,
        positions: UnsafePointer<CGPoint>,
        count glyphCount: Int,
        font: UIFont,
        textMatrix: CGAffineTransform,
        attributes: [NSAttributedString.Key: Any] = [:],
        in graphicsContext: CGContext
    ) {
        // Force the context's fill color to the run's foreground color.
        if let foregroundColor = attributes[.foregroundColor] as? UIColor {
            graphicsContext.setFillColor(foregroundColor.cgColor)
        }
        super.showCGGlyphs(
            glyphs, positions: positions, count: glyphCount, font: font,
            textMatrix: textMatrix, attributes: attributes, in: graphicsContext
        )
    }
}
