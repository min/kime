import CoreGraphics
import KimeLayout
import KimeTestSupport
import Testing

@Suite struct ScopedLayoutTests {
    @Test func framesAreIndependentAndPreserveTheLeaf() {
        let leaf = TestNode(.red, size: CGSize(width: 20, height: 10), name: "title")
        let originalWidth = leaf.style.width
        let compact = leaf.scoped().frame(width: 80).flex(grow: 1, shrink: 1)
        let expanded = leaf.scoped().frame(width: 180, minHeight: 30)
        let range = SizeRange(min: .zero, max: CGSize(width: 240, height: 100))
        #expect(compact.measure(in: range).size.width == 80)
        #expect(expanded.measure(in: range).size.width == 180)
        #expect(expanded.measure(in: range).size.height == 30)
        #expect(compact.child === leaf)
        #expect(leaf.style.width == originalWidth)
        #expect(compact.style.flexGrow == 1)
        #expect(compact.style.flexShrink == 1)
        #expect(leaf.padding(.horizontal, 12).insets.left == 12)
        #expect(leaf.padding(8).insets.top == 8)
        #expect(leaf.aspectRatio(2).ratio == 0.5)
    }
}
