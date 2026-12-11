import KimeCore
import QuartzCore
import UIKit

// Upstream: Details/ASHighlightOverlayLayer.h/.mm
//
// Upstream's `CALayer.as_allowsHighlightDrawing` category used associated objects. Kime replaces it
// with the `HighlightOverlayHost` protocol, adopted by the layer classes that should receive
// highlight overlays.

/// Draws rounded highlight rects (pressed links) above text. Ignores touches and has no implicit
/// animations.
package final class HighlightOverlayLayer: CALayer {
    /// The highlight rects, in `targetLayer`'s space (or the receiver's when there is no target).
    package private(set) var rects: [CGRect] = []

    /// The layer the rects are relative to; they are converted into the receiver's space when drawing.
    package weak var targetLayer: CALayer?

    /// Fill color. Defaults to black at 25% opacity.
    package var highlightColor: CGColor = .init(gray: 0, alpha: 0.25) {
        didSet { setNeedsDisplay() }
    }

    /// Padding around each rect (top 2, left 4, bottom 1.5, right 4).
    static let padding = UIEdgeInsets(top: 2, left: 4, bottom: 1.5, right: 4)
    /// Corner radius of each highlight.
    static let cornerRadius: CGFloat = 2.5

    /// A layer highlighting `rects`, given in `targetLayer`'s space (or the receiver's when `nil`).
    /// Its `contentsScale` defaults to `ScreenScale.current`.
    package init(rects: [CGRect], targetLayer: CALayer? = nil) {
        self.rects = rects
        self.targetLayer = targetLayer
        super.init()
        contentsScale = ScreenScale.current
    }

    /// Copies the rects, target and color (used by Core Animation for presentation layers).
    package override init(layer: Any) {
        if let other = layer as? HighlightOverlayLayer {
            rects = other.rects
            targetLayer = other.targetLayer
            highlightColor = other.highlightColor
        }
        super.init(layer: layer)
    }

    @available(*, unavailable) package required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Redraws when bounds change.
    package override class func needsDisplay(forKey key: String) -> Bool {
        key == "bounds" || super.needsDisplay(forKey: key)
    }

    /// No implicit animations.
    package override class func defaultAction(forKey event: String) -> (any CAAction)? {
        nil
    }

    /// Fills the padded, rounded, pixel-rounded rects (empty rects skipped) with `highlightColor`.
    package override func draw(in ctx: CGContext) {
        super.draw(in: ctx)

        let padding = Self.padding
        let radius = Self.cornerRadius
        let path = CGMutablePath()
        let target = targetLayer
        for var rect in rects {
            // Don't highlight empty rects.
            guard !rect.isEmpty else { continue }
            if let target {
                rect = convert(rect, from: target)
            }
            rect = CGRect(
                x: rect.origin.x.rounded(), y: rect.origin.y.rounded(),
                width: rect.size.width.rounded(), height: rect.size.height.rounded()
            )

            let minX = rect.minX - padding.left
            let maxX = rect.maxX + padding.right
            let midX = (maxX - minX) / 2 + minX
            let minY = rect.minY - padding.top
            let maxY = rect.maxY + padding.bottom
            let midY = (maxY - minY) / 2 + minY

            path.move(to: CGPoint(x: minX, y: midY))
            path.addArc(tangent1End: CGPoint(x: minX, y: maxY), tangent2End: CGPoint(x: midX, y: maxY), radius: radius)
            path.addArc(tangent1End: CGPoint(x: maxX, y: maxY), tangent2End: CGPoint(x: maxX, y: midY), radius: radius)
            path.addArc(tangent1End: CGPoint(x: maxX, y: minY), tangent2End: CGPoint(x: midX, y: minY), radius: radius)
            path.addArc(tangent1End: CGPoint(x: minX, y: minY), tangent2End: CGPoint(x: minX, y: midY), radius: radius)
            path.closeSubpath()
        }

        ctx.addPath(path)
        ctx.setFillColor(highlightColor)
        ctx.drawPath(using: .fill)
    }

    /// Never handles taps.
    package override func hitTest(_ p: CGPoint) -> CALayer? {
        nil
    }
}

/// A layer that wants highlight overlays added to it (rather than to a sublayer that might clip
/// them). Text nodes walk up from their layer to the first host that allows highlight drawing.
package protocol HighlightOverlayHost: CALayer {
    var allowsHighlightDrawing: Bool { get }
}
