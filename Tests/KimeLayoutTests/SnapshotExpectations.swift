import CoreGraphics
import KimeCore
@testable import KimeLayout
import KimeTestSupport
import Testing

// Shared assertion for the translated snapshot suites. Expected frames come from the upstream
// reference images (Docs/Porting/tools/extract-boxes.swift), never from running this module.

/// Shorthand for frames in points.
func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
    CGRect(x: x, y: y, width: width, height: height)
}

/// Shorthand for sizes in points.
func size(_ width: CGFloat, _ height: CGFloat) -> CGSize {
    CGSize(width: width, height: height)
}

/// Lays out `spec` at @3x the way upstream's `ASLayoutContainerSnapshotTestCase` does and checks the host
/// size and the frame of every subnode against values read from the reference image.
///
/// - Parameters:
///   - frames: Expected frame per subnode name. Every subnode must be listed; `nil` means the
///     subnode must not be in the layout.
func expectSnapshotLayout(
    _ spec: any LayoutContainer,
    sizeRange: SizeRange,
    subnodes: [TestNode],
    reference: SnapshotReference,
    size expectedSize: CGSize,
    frames expected: KeyValuePairs<String, CGRect?>,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(reference.imageURL != nil, "missing reference image \(reference)", sourceLocation: sourceLocation)
    let tree = ScreenScale.withValue(3) {
        LayoutSnapshot.layout(spec, sizeRange: sizeRange, subnodes: subnodes, reference: reference)
    }
    #expect(
        approximatelyEqual(tree.size, expectedSize),
        "size of \(reference)\n\(tree)",
        sourceLocation: sourceLocation
    )
    #expect(
        Set(expected.map(\.0)) == Set(subnodes.map(\.name)),
        "every subnode needs an expectation",
        sourceLocation: sourceLocation
    )
    for (name, frame) in expected {
        let actual = tree[name]
        let matches: Bool = switch (actual, frame) {
        case (nil, nil): true
        case (let actual?, let frame?): approximatelyEqual(actual, frame)
        default: false
        }
        #expect(
            matches,
            "frame of \(name) in \(reference): expected \(String(describing: frame)), got \(String(describing: actual))",
            sourceLocation: sourceLocation
        )
    }
}

private let tolerance: CGFloat = 0.0001

func approximatelyEqual(_ a: CGSize, _ b: CGSize) -> Bool {
    abs(a.width - b.width) < tolerance && abs(a.height - b.height) < tolerance
}

func approximatelyEqual(_ a: CGRect, _ b: CGRect) -> Bool {
    abs(a.origin.x - b.origin.x) < tolerance && abs(a.origin.y - b.origin.y) < tolerance
        && approximatelyEqual(a.size, b.size)
}
