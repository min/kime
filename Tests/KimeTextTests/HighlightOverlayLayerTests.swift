import Foundation
@testable import KimeText
import Testing
import UIKit

@Suite struct HighlightOverlayLayerTests {
    // new: ASHighlightOverlayLayer defaults: rects, target, no hit-testing, no implicit animations
    @MainActor
    @Test func configuration() {
        let target = CALayer()
        let rects = [CGRect(x: 0, y: 0, width: 10, height: 10)]
        let layer = HighlightOverlayLayer(rects: rects, targetLayer: target)
        #expect(layer.rects == rects)
        #expect(layer.targetLayer === target)
        #expect(layer.hitTest(CGPoint(x: 5, y: 5)) == nil)
        #expect(HighlightOverlayLayer.defaultAction(forKey: "position") == nil)
        #expect(HighlightOverlayLayer.needsDisplay(forKey: "bounds"))
        #expect(layer.highlightColor.alpha == 0.25)
    }

    // new: -[ASHighlightOverlayLayer drawInContext:] fills each rect with padding and skips empty rects
    @MainActor
    @Test func drawsPaddedRects() {
        let rect = CGRect(x: 20, y: 20, width: 30, height: 10)
        let layer = HighlightOverlayLayer(rects: [rect, .zero])
        layer.highlightColor = UIColor.red.cgColor
        layer.frame = CGRect(x: 0, y: 0, width: 100, height: 60)
        let bitmap = Bitmap.render(size: CGSize(width: 100, height: 60)) { layer.draw(in: $0) }
        let padded = rect.inset(by: UIEdgeInsets(top: -2, left: -4, bottom: -1.5, right: -4))
        #expect(bitmap.hasInk(in: rect))
        #expect(bitmap.hasInk(in: CGRect(x: padded.minX, y: rect.midY, width: 3, height: 1)))
        let ink = bitmap.inkBounds
        #expect(ink.map { padded.insetBy(dx: -1, dy: -1).contains($0) } == true)
    }

    // new: -[ASHighlightOverlayLayer initWithLayer:] copies rects and color for presentation layers
    @MainActor
    @Test func initWithLayerCopiesState() {
        let layer = HighlightOverlayLayer(rects: [CGRect(x: 1, y: 2, width: 3, height: 4)])
        layer.highlightColor = UIColor.blue.cgColor
        let copy = HighlightOverlayLayer(layer: layer)
        #expect(copy.rects == layer.rects)
        #expect(copy.highlightColor == layer.highlightColor)
    }
}
