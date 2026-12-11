import KimeDisplay
import KimeLayout
import Synchronization
import UIKit

/// A node of a fixed size that counts how often it computes a layout (cache misses).
final class CountingNode: Node {
    nonisolated let computations = Atomic<Int>(0)
    nonisolated let fixedSize: CGSize

    nonisolated init(size: CGSize) {
        fixedSize = size
        super.init()
    }

    nonisolated override func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        computations.add(1, ordering: .relaxed)
        return ComputedLayout(element: self, size: sizeRange.clamp(size: fixedSize), sublayouts: [])
    }
}
