import CoreGraphics
import KimeCore
@testable import KimeLayout
import KimeTestSupport
import Testing

// new: LayersLayout and `Layers` (no upstream equivalent). Expected frames are worked out by hand
// from the rules documented on `LayersLayout`.

/// a 20×10, b 40×30, c 10×50: the container is 40×50 when unconstrained.
private func layers() -> [TestNode] {
    [
        TestNode(.red, size: CGSize(width: 20, height: 10), name: "a"),
        TestNode(.green, size: CGSize(width: 40, height: 30), name: "b"),
        TestNode(.blue, size: CGSize(width: 10, height: 50), name: "c"),
    ]
}

private let unconstrained = SizeRange(min: .zero, max: CGSize(width: CGFloat.infinity, height: CGFloat.infinity))

@Suite struct LayersLayoutTests {
    // new: centred layers in the largest child's size.
    @Test func center() {
        let nodes = layers()
        let (size, frames) = gridFrames(
            Layers(alignment: .center) { nodes[0]; nodes[1]; nodes[2] },
            unconstrained,
            nodes
        )
        #expect(size == CGSize(width: 40, height: 50))
        #expect(frames == [rect(10, 20, 20, 10), rect(0, 10, 40, 30), rect(15, 0, 10, 50)])
    }

    // new: every position of the nine, in a 100×100 minimum (b is 40×30: free space 60 × 70).
    @Test(arguments: [
        (LayoutAlignment.topLeading, CGPoint(x: 0, y: 0)), (.top, CGPoint(x: 30, y: 0)), (
            .topTrailing,
            CGPoint(x: 60, y: 0)
        ),
        (.leading, CGPoint(x: 0, y: 35)), (.center, CGPoint(x: 30, y: 35)), (.trailing, CGPoint(x: 60, y: 35)),
        (.bottomLeading, CGPoint(x: 0, y: 70)), (.bottom, CGPoint(x: 30, y: 70)), (
            .bottomTrailing,
            CGPoint(x: 60, y: 70)
        ),
    ]) func ninePositions(_ alignment: LayoutAlignment, _ origin: CGPoint) {
        let node = TestNode(.green, size: CGSize(width: 40, height: 30), name: "b")
        let range = SizeRange(min: CGSize(width: 100, height: 100), max: CGSize(width: 200, height: 200))
        let (size, frames) = gridFrames(LayersLayout(alignment: alignment, children: [node]), range, [node])
        #expect(size == CGSize(width: 100, height: 100))
        #expect(frames == [CGRect(origin: origin, size: CGSize(width: 40, height: 30))])
    }

    // new: bottom-trailing in a range whose minimum is larger than every child.
    @Test func bottomTrailingInMinimum() {
        let nodes = layers()
        let range = SizeRange(min: CGSize(width: 100, height: 80), max: CGSize(width: 200, height: 200))
        let (size, frames) = gridFrames(
            Layers(alignment: .bottomTrailing) { nodes[0]; nodes[1]; nodes[2] },
            range,
            nodes
        )
        #expect(size == CGSize(width: 100, height: 80))
        #expect(frames == [rect(80, 70, 20, 10), rect(60, 50, 40, 30), rect(90, 30, 10, 50)])
    }

    // new: stretch on both axes makes every layer the container's size.
    @Test func stretch() {
        let nodes = layers()
        let (size, frames) = gridFrames(
            Layers(alignment: .stretch) { nodes[0]; nodes[1]; nodes[2] },
            unconstrained,
            nodes
        )
        #expect(size == CGSize(width: 40, height: 50))
        #expect(frames == [rect(0, 0, 40, 50), rect(0, 0, 40, 50), rect(0, 0, 40, 50)])
    }

    // new: stretch on one axis only, aligned on the other.
    @Test func perAxisStretch() {
        let nodes = layers()
        let alignment = LayoutAlignment(horizontal: .stretch, vertical: .bottom)
        let (_, frames) = gridFrames(
            Layers(alignment: alignment) { nodes[0]; nodes[1]; nodes[2] },
            unconstrained,
            nodes
        )
        #expect(frames == [rect(0, 40, 40, 10), rect(0, 20, 40, 30), rect(0, 0, 40, 50)])
        let tall = layers()
        let vertical = LayoutAlignment(horizontal: .trailing, vertical: .stretch)
        let (_, tallFrames) = gridFrames(Layers(alignment: vertical) { tall[0]; tall[1]; tall[2] }, unconstrained, tall)
        #expect(tallFrames == [rect(20, 0, 20, 50), rect(0, 0, 40, 50), rect(30, 0, 10, 50)])
    }

    // new: children larger than the maximum are measured within it; the container is clamped.
    @Test func tooSmall() {
        let nodes = layers()
        let range = SizeRange(min: .zero, max: CGSize(width: 30, height: 30))
        let (size, frames) = gridFrames(Layers(alignment: .center) { nodes[0]; nodes[1]; nodes[2] }, range, nodes)
        #expect(size == CGSize(width: 30, height: 30))
        #expect(frames == [rect(5, 10, 20, 10), rect(0, 0, 30, 30), rect(10, 0, 10, 30)])
    }

    // new: an empty spec takes the minimum size.
    @Test func empty() {
        let range = SizeRange(min: CGSize(width: 12, height: 7), max: CGSize(width: 100, height: 100))
        let layout = LayersLayout(alignment: .center).measure(sizeRange: range)
        #expect(layout.size == CGSize(width: 12, height: 7))
        #expect(layout.sublayouts.isEmpty)
    }

    // new: `Layers {}` without an alignment is still the merged WrapperLayout (children get the
    // whole range); top-leading `Layers(alignment:)` differs only when the range has a minimum.
    @Test func withoutAlignmentIsTheWrapper() {
        let plain = Layers { TestNode(.red) }
        #expect(type(of: plain) == WrapperLayout.self)
        #expect(Layers(alignment: .center) {}.alignment == .center)

        let unboundedWrapper = layers()
        let unboundedLayers = layers()
        let wrapperFrames = gridFrames(Layers { for n in unboundedWrapper {
            n
        } }, unconstrained, unboundedWrapper)
        let layersFrames = gridFrames(
            Layers(alignment: .topLeading) { for n in unboundedLayers {
                n
            } },
            unconstrained,
            unboundedLayers
        )
        #expect(wrapperFrames.0 == layersFrames.0)
        #expect(wrapperFrames.1 == layersFrames.1)

        let minimum = SizeRange(min: CGSize(width: 100, height: 100), max: CGSize(width: 200, height: 200))
        let wrapped = layers()
        let aligned = layers()
        // The wrapper passes the 100×100 minimum to each child; the layers spec measures from zero.
        #expect(gridFrames(Layers { for n in wrapped {
            n
        } }, minimum, wrapped).1 == [
            rect(0, 0, 100, 100),
            rect(0, 0, 100, 100),
            rect(0, 0, 100, 100),
        ])
        #expect(gridFrames(Layers(alignment: .topLeading) { for n in aligned {
            n
        } }, minimum, aligned).1 == [
            rect(0, 0, 20, 10),
            rect(0, 0, 40, 30),
            rect(0, 0, 10, 50),
        ])
    }

    // new: a centred badge over a photo, in a row: the badge is centred in the photo.
    @Test func nestedInRow() {
        let photo = TestNode(.green, size: CGSize(width: 60, height: 60), name: "photo")
        let badge = TestNode(.red, size: CGSize(width: 20, height: 20), name: "badge")
        let label = TestNode(.blue, size: CGSize(width: 50, height: 20), name: "label")
        let spec = Row(spacing: 10) {
            Layers(alignment: .center) { photo; badge }
            label
        }
        let (size, frames) = gridFrames(spec, unconstrained, [photo, badge, label])
        #expect(size == CGSize(width: 120, height: 60))
        #expect(frames == [rect(0, 0, 60, 60), rect(20, 20, 20, 20), rect(70, 20, 50, 20)])
    }

    // new: the alignment accessor and the shared alignment type.
    @Test func alignmentValues() {
        let spec = LayersLayout()
        #expect(spec.alignment == .center)
        spec.alignment = .bottomLeading
        #expect(spec.alignment == LayoutAlignment(horizontal: .leading, vertical: .bottom))
        #expect(LayoutAlignment.stretch.description == "(stretch, stretch)")
        #expect(LayoutAlignment.Horizontal.trailing.proportion == 1 && LayoutAlignment.Vertical.center
            .proportion == 0.5)
    }
}
