import KimeCore
import KimeDisplay
import UIKit

/// The large triangular play button drawn over a video player.
public final class VideoPlayButtonNode: ButtonNode {
    nonisolated public override init() {
        super.init()
        isOpaque = false
    }

    nonisolated public override class var displayFunction: DisplayFunction? {
        .draw { VideoPlayButtonNode.draw($0) }
    }

    nonisolated public override func drawParameters() -> (any Sendable)? {
        threadSafeBounds.size
    }

    nonisolated static func draw(_ context: DrawingContext) {
        let bounds = context.bounds
        let cgContext = context.cgContext
        let widthHeight = min(bounds.width, bounds.height) / 2
        let originX = (bounds.width - widthHeight) / 2
        let buttonBounds = CGRect(
            x: originX,
            y: (bounds.height - widthHeight) / 2,
            width: widthHeight,
            height: widthHeight
        )

        cgContext.saveGState()
        cgContext.setFillColor(UIColor(white: 0, alpha: 0.5).cgColor)
        cgContext.fillEllipse(in: buttonBounds)

        let triangle = CGMutablePath()
        triangle.move(to: CGPoint(x: originX + widthHeight / 3, y: bounds.height / 4 + (bounds.height / 2) / 4))
        triangle.addLine(to: CGPoint(
            x: originX + widthHeight / 3,
            y: bounds.height - bounds.height / 4 - (bounds.height / 2) / 4
        ))
        triangle.addLine(to: CGPoint(x: bounds.width - originX - widthHeight / 4, y: bounds.height / 2))
        triangle.closeSubpath()
        cgContext.addPath(triangle)
        cgContext.setFillColor(UIColor(white: 0.9, alpha: 0.9).cgColor)
        cgContext.fillPath()
        cgContext.restoreGState()
    }
}
