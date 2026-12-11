import Foundation
@testable import KimeDisplay
import Testing
import UIKit

// Group: D (display). New: displayed contents are shown at the scale they were drawn at
// (`contentsScaleForDisplay`), so a contents mode that does not resize shows them at the node's size
// (upstream sets the layer's contentsScale to the node's own contentsScale, a no-op for a loaded node).

/// A node that fills its bounds.
private final class FillingNode: Node {
    override class var displayFunction: DisplayFunction? {
        .draw { context in
            context.cgContext.setFillColor(UIColor.red.cgColor)
            context.cgContext.fill(context.bounds)
        }
    }
}

@Suite @MainActor struct DisplayContentsScaleTests {
    // new: a node drawn at a scale other than its layer's shows its contents at its own size
    @Test(arguments: [UIView.ContentMode.topLeft, .center, .scaleToFill])
    func contentsAreShownAtTheDrawingScale(contentMode: UIView.ContentMode) throws {
        let node = FillingNode()
        node.displaysAsynchronously = false
        node.frame = CGRect(x: 0, y: 0, width: 30, height: 20)
        node.contentMode = contentMode
        _ = node.view
        let drawingScale: CGFloat = node.layer.contentsScale == 1 ? 2 : 1
        node.setNeedsDisplay(scale: drawingScale)
        node.ensureDisplay(synchronously: true)

        let contents = try #require(node.layer.contents)
        try #require(CFGetTypeID(contents as CFTypeRef) == CGImage.typeID)
        let image = contents as! CGImage // swiftlint:disable:this force_cast
        #expect(CGFloat(image.width) == 30 * drawingScale)
        #expect(node.layer.contentsScale == drawingScale)
        // The size the layer shows the contents at, without resizing them.
        #expect(CGFloat(image.width) / node.layer.contentsScale == node.bounds.width)
        #expect(CGFloat(image.height) / node.layer.contentsScale == node.bounds.height)
    }
}
