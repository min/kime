import Foundation
@testable import KimeDisplay
import KimeLayout
import KimeUITestSupport

// Group L test helpers.

/// Upstream `ASDisplayNodeSizeToFitSizeRange` exactly: measures `node` within `sizeRange` and sets
/// its bounds to the result at the origin `.zero`. Unlike `KimeUITestSupport.sizeToFit`, it never
/// reads `bounds`, so it may be called off the main thread on a loaded node (the write goes through
/// the pending state, as upstream).
/// The leaf half of upstream `-[ASTLayoutFixture apply]`: sets each leaf node's `testSize` to its
/// size in `fixture.layout` (which calls `setNeedsLayout` on the leaves whose size changes), without
/// reinstalling layout spec blocks. Upstream's `apply` skipped a node whose block was already
/// installed; `LayoutFixture.apply()` cannot compare Swift closures and always reinstalls them
/// (calling `setNeedsLayout` on the parents). For fixtures without returned-size overrides.
func applyLeafTestSizes(of fixture: LayoutFixture) {
    func visit(_ layout: ComputedLayout) {
        guard let node = layout.element as? LayoutTestNode else { return }
        if layout.sublayouts.isEmpty {
            node.testSize = layout.size
        } else {
            layout.sublayouts.forEach(visit)
        }
    }
    if let layout = fixture.layout {
        visit(layout)
    }
}

func sizeToFitAtOrigin(_ node: Node, _ sizeRange: SizeRange) {
    let size = node.measure(sizeRange: sizeRange).size
    node.bounds = CGRect(origin: .zero, size: size)
}
