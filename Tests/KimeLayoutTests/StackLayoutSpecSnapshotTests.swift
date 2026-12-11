import CoreGraphics
import KimeCore
@testable import KimeLayout
import KimeTestSupport
import Testing

// Translation of Texture's ASStackLayoutSnapshotTests. Expected frames are read from the upstream
// reference images (Docs/Porting/tools/extract-boxes.swift).
//
// Like upstream's `testStackLayout:sizeRange:subnodes:identifier:`, most tests wrap the stack in a
// background spec with a white node, so the "white" frame is always the stack's bounds (= the host
// size). The white node is drawn first, so where children cover it entirely its frame comes from the
// background spec semantics rather than the image.
//
// The baseline tests (testBaselineAlignment, testNestedBaselineAlignments,
// testBaselineAlignmentWithSpaceBetween, testBaselineAlignmentWithStretchedItem) use ASTextNode and
// moved to KimeNodes.

@Suite struct StackLayoutSnapshotTests {
    // MARK: - Helpers

    private static let suite = "ASStackLayoutSpecSnapshotTests"

    /// Upstream `ASStackLayoutStyle`: a zero-initialized C struct, so unset fields are vertical,
    /// start, alignItems start, no wrap.
    private struct Style {
        var direction: Axis = .vertical
        var spacing: CGFloat = 0
        var justifyContent: JustifyContent = .start
        var alignItems: AlignItems = .start
        var flexWrap: FlexWrap = .noWrap
        var alignContent: AlignContent = .start
        var lineSpacing: CGFloat = 0
    }

    private func reference(_ test: String, _ identifier: String?) -> SnapshotReference {
        SnapshotReference(suite: Self.suite, test: test, identifier: identifier)
    }

    private func range(
        _ minWidth: CGFloat,
        _ minHeight: CGFloat,
        _ maxWidth: CGFloat,
        _ maxHeight: CGFloat
    ) -> SizeRange {
        SizeRange(min: size(minWidth, minHeight), max: size(maxWidth, maxHeight))
    }

    /// Upstream `defaultSubnodesWithSameSize`: red, blue, green with flexGrow = flexShrink = `flex`.
    private func defaultSubnodes(size: CGSize = .zero, flex: CGFloat = 0) -> [TestNode] {
        let subnodes = [TestNode(.red, size: size), TestNode(.blue, size: size), TestNode(.green, size: size)]
        for subnode in subnodes {
            subnode.style.flexGrow = flex
            subnode.style.flexShrink = flex
        }
        return subnodes
    }

    /// Upstream `setCGSizeToNode`.
    private func setSize(_ size: CGSize, _ node: TestNode) {
        node.style.width = Dimension(points: size.width)
        node.style.height = Dimension(points: size.height)
    }

    /// Upstream `testStackLayoutWithStyle:children:sizeRange:subnodes:identifier:`.
    private func makeStack(_ style: Style, children: [any LayoutElement]) -> StackLayout {
        StackLayout(
            direction: style.direction, spacing: style.spacing, justifyContent: style.justifyContent,
            alignItems: style.alignItems, flexWrap: style.flexWrap, alignContent: style.alignContent,
            lineSpacing: style.lineSpacing, children: children
        )
    }

    /// Upstream `testStackLayout:sizeRange:subnodes:identifier:`: backs the stack with a white node
    /// (subnode "white", drawn first).
    private func expectStack(
        _ stack: StackLayout,
        sizeRange: SizeRange,
        subnodes: [TestNode],
        test: String,
        identifier: String? = nil,
        size expectedSize: CGSize,
        frames: KeyValuePairs<String, CGRect?>,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let white = TestNode(.white)
        expectSnapshotLayout(
            BackgroundLayout(child: stack, background: white), sizeRange: sizeRange,
            subnodes: [white] + subnodes, reference: reference(test, identifier), size: expectedSize,
            frames: frames, sourceLocation: sourceLocation
        )
    }

    /// Upstream `testStackLayoutWithStyle:sizeRange:subnodes:identifier:`.
    private func expectStack(
        style: Style,
        sizeRange: SizeRange,
        subnodes: [TestNode],
        test: String,
        identifier: String? = nil,
        size expectedSize: CGSize,
        frames: KeyValuePairs<String, CGRect?>,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        expectStack(
            makeStack(style, children: subnodes), sizeRange: sizeRange, subnodes: subnodes, test: test,
            identifier: identifier, size: expectedSize, frames: frames, sourceLocation: sourceLocation
        )
    }

    /// Upstream `testStackLayoutWithJustify:flexFactor:sizeRange:identifier:`.
    private func expectJustify(
        _ justify: JustifyContent,
        flex: CGFloat,
        sizeRange: SizeRange,
        test: String,
        identifier: String?,
        size expectedSize: CGSize,
        frames: KeyValuePairs<String, CGRect?>,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        expectStack(
            style: Style(direction: .horizontal, justifyContent: justify), sizeRange: sizeRange,
            subnodes: defaultSubnodes(size: size(50, 50), flex: flex), test: test, identifier: identifier,
            size: expectedSize, frames: frames, sourceLocation: sourceLocation
        )
    }

    /// Upstream `testStackLayoutWithDirection:itemsHorizontalAlignment:itemsVerticalAlignment:identifier:`.
    private func expectAlignments(
        direction: Axis,
        horizontal: StackHorizontalAlignment,
        vertical: StackVerticalAlignment,
        identifier: String,
        frames: KeyValuePairs<String, CGRect?>,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let subnodes = defaultSubnodes(size: size(50, 50))
        let stack = StackLayout()
        stack.direction = direction
        stack.children = subnodes
        stack.horizontalAlignment = horizontal
        stack.verticalAlignment = vertical
        expectStack(
            stack, sizeRange: SizeRange(size: size(200, 200)), subnodes: subnodes,
            test: "testHorizontalAndVerticalAlignments", identifier: identifier, size: size(200, 200),
            frames: frames, sourceLocation: sourceLocation
        )
    }

    /// Upstream `testStackLayoutWithAlignContent:lineSpacing:sizeRange:identifier:`: six 50x50 nodes
    /// (red, yellow, blue, magenta, green, cyan) in a wrapping horizontal stack.
    private func expectAlignContent(
        _ alignContent: AlignContent,
        lineSpacing: CGFloat = 0,
        sizeRange: SizeRange,
        test: String,
        identifier: String?,
        size expectedSize: CGSize,
        frames: KeyValuePairs<String, CGRect?>,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let subnodes = [
            TestNode(.red, size: size(50, 50)), TestNode(.yellow, size: size(50, 50)),
            TestNode(.blue, size: size(50, 50)), TestNode(.magenta, size: size(50, 50)),
            TestNode(.green, size: size(50, 50)), TestNode(.cyan, size: size(50, 50)),
        ]
        expectStack(
            style: Style(direction: .horizontal, flexWrap: .wrap, alignContent: alignContent, lineSpacing: lineSpacing),
            sizeRange: sizeRange, subnodes: subnodes, test: test, identifier: identifier, size: expectedSize,
            frames: frames, sourceLocation: sourceLocation
        )
    }

    /// Frames of the align-content nodes laid out two per line, lines at `y0`, `y1`, `y2`.
    private func twoPerLine(
        _ y0: CGFloat,
        _ y1: CGFloat,
        _ y2: CGFloat,
        host: CGSize
    ) -> KeyValuePairs<String, CGRect?> {
        [
            "white": rect(0, 0, host.width, host.height),
            "red": rect(0, y0, 50, 50), "yellow": rect(50, y0, 50, 50),
            "blue": rect(0, y1, 50, 50), "magenta": rect(50, y1, 50, 50),
            "green": rect(0, y2, 50, 50), "cyan": rect(50, y2, 50, 50),
        ]
    }

    // unconfirmed: the 50pt widths are clipped to 40pt, and boxes that cross the top or bottom edge
    // are clipped too; widths, heights and off-host origins come from the fixed 50x50 size. The white
    // background is fully covered.
    /// Frames of the align-content nodes laid out one per line in a 40pt wide host.
    private func onePerLine(_ ys: [CGFloat], host: CGSize) -> KeyValuePairs<String, CGRect?> {
        [
            "white": rect(0, 0, host.width, host.height),
            "red": rect(0, ys[0], 50, 50), "yellow": rect(0, ys[1], 50, 50),
            "blue": rect(0, ys[2], 50, 50), "magenta": rect(0, ys[3], 50, 50),
            "green": rect(0, ys[4], 50, 50), "cyan": rect(0, ys[5], 50, 50),
        ]
    }

    // MARK: - Tests

    // upstream: ASStackLayoutSnapshotTests.testDefaultStackLayoutElementFlexProperties
    @Test func defaultStackLayoutElementFlexProperties() {
        let style = LayoutStyle()
        #expect(style.flexShrink == 0)
        #expect(style.flexGrow == 0)
        #expect(style.flexBasis == .auto)
    }

    // upstream: ASStackLayoutSnapshotTests.testUnderflowBehaviors
    @Test func underflowBehaviors() {
        let test = "testUnderflowBehaviors"
        let sizeRange = range(300, 0, 300, 300)
        expectJustify(
            .start,
            flex: 0,
            sizeRange: sizeRange,
            test: test,
            identifier: "justifyStart",
            size: size(300, 50),
            frames: [
                "white": rect(0, 0, 300, 50),
                "red": rect(0, 0, 50, 50), "blue": rect(50, 0, 50, 50), "green": rect(100, 0, 50, 50),
            ]
        )
        expectJustify(
            .center,
            flex: 0,
            sizeRange: sizeRange,
            test: test,
            identifier: "justifyCenter",
            size: size(300, 50),
            frames: [
                "white": rect(0, 0, 300, 50),
                "red": rect(75, 0, 50, 50), "blue": rect(125, 0, 50, 50), "green": rect(175, 0, 50, 50),
            ]
        )
        expectJustify(
            .end,
            flex: 0,
            sizeRange: sizeRange,
            test: test,
            identifier: "justifyEnd",
            size: size(300, 50),
            frames: [
                "white": rect(0, 0, 300, 50),
                "red": rect(150, 0, 50, 50), "blue": rect(200, 0, 50, 50), "green": rect(250, 0, 50, 50),
            ]
        )
        expectJustify(
            .start,
            flex: 1,
            sizeRange: sizeRange,
            test: test,
            identifier: "flex",
            size: size(300, 50),
            frames: [
                "white": rect(0, 0, 300, 50), // unconfirmed: fully covered; background spans the stack
                "red": rect(0, 0, 100, 50), "blue": rect(100, 0, 100, 50), "green": rect(200, 0, 100, 50),
            ]
        )
        expectJustify(
            .spaceBetween,
            flex: 0,
            sizeRange: sizeRange,
            test: test,
            identifier: "justifySpaceBetween",
            size: size(300, 50),
            frames: [
                "white": rect(0, 0, 300, 50),
                "red": rect(0, 0, 50, 50), "blue": rect(125, 0, 50, 50), "green": rect(250, 0, 50, 50),
            ]
        )
        expectJustify(
            .spaceAround,
            flex: 0,
            sizeRange: sizeRange,
            test: test,
            identifier: "justifySpaceAround",
            size: size(300, 50),
            frames: [
                "white": rect(0, 0, 300, 50),
                "red": rect(25, 0, 50, 50), "blue": rect(125, 0, 50, 50), "green": rect(225, 0, 50, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testOverflowBehaviors
    @Test func overflowBehaviors() {
        let test = "testOverflowBehaviors"
        let sizeRange = range(110, 0, 110, 300)
        // unconfirmed (all cases): the white background is fully covered; boxes crossing the host
        // edge are clipped, so their off-host extent comes from the fixed 50pt width.
        expectJustify(
            .start,
            flex: 0,
            sizeRange: sizeRange,
            test: test,
            identifier: "justifyStart",
            size: size(110, 50),
            frames: [
                "white": rect(0, 0, 110, 50),
                "red": rect(0, 0, 50, 50), "blue": rect(50, 0, 50, 50), "green": rect(100, 0, 50, 50),
            ]
        )
        expectJustify(
            .center,
            flex: 0,
            sizeRange: sizeRange,
            test: test,
            identifier: "justifyCenter",
            size: size(110, 50),
            frames: [
                "white": rect(0, 0, 110, 50),
                "red": rect(-20, 0, 50, 50), "blue": rect(30, 0, 50, 50), "green": rect(80, 0, 50, 50),
            ]
        )
        expectJustify(
            .end,
            flex: 0,
            sizeRange: sizeRange,
            test: test,
            identifier: "justifyEnd",
            size: size(110, 50),
            frames: [
                "white": rect(0, 0, 110, 50),
                "red": rect(-40, 0, 50, 50), "blue": rect(10, 0, 50, 50), "green": rect(60, 0, 50, 50),
            ]
        )
        expectJustify(
            .start,
            flex: 1,
            sizeRange: sizeRange,
            test: test,
            identifier: "flex",
            size: size(110, 50),
            frames: [
                "white": rect(0, 0, 110, 50),
                "red": rect(0, 0, 110.0 / 3, 50), "blue": rect(110.0 / 3, 0, 110.0 / 3, 50),
                "green": rect(220.0 / 3, 0, 110.0 / 3, 50),
            ]
        )
        // On overflow, space-between behaves like start and space-around like center (same images).
        expectJustify(
            .spaceBetween,
            flex: 0,
            sizeRange: sizeRange,
            test: test,
            identifier: "justifyStart",
            size: size(110, 50),
            frames: [
                "white": rect(0, 0, 110, 50),
                "red": rect(0, 0, 50, 50), "blue": rect(50, 0, 50, 50), "green": rect(100, 0, 50, 50),
            ]
        )
        expectJustify(
            .spaceAround,
            flex: 0,
            sizeRange: sizeRange,
            test: test,
            identifier: "justifyCenter",
            size: size(110, 50),
            frames: [
                "white": rect(0, 0, 110, 50),
                "red": rect(-20, 0, 50, 50), "blue": rect(30, 0, 50, 50), "green": rect(80, 0, 50, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testOverflowBehaviorsWhenAllFlexShrinkChildrenHaveBeenClampedToZeroButViolationStillExists
    @Test func overflowBehaviorsWhenAllFlexShrinkChildrenHaveBeenClampedToZeroButViolationStillExists() {
        let subnodes = defaultSubnodes(size: size(50, 50))
        subnodes[1].style.flexShrink = 1
        expectStack(
            style: Style(direction: .horizontal), sizeRange: range(75, 0, 75, 150), subnodes: subnodes,
            test: "testOverflowBehaviorsWhenAllFlexShrinkChildrenHaveBeenClampedToZeroButViolationStillExists",
            size: size(75, 50), frames: [
                "white": rect(0, 0, 75, 50), // unconfirmed: fully covered; background spans the stack
                "red": rect(0, 0, 50, 50),
                "blue": rect(50, 0, 0, 50), // unconfirmed: shrunk to zero width, invisible
                "green": rect(50, 0, 50, 50), // unconfirmed: clipped to 25pt; width from fixed size
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testFlexWithUnequalIntrinsicSizes
    @Test func flexWithUnequalIntrinsicSizes() {
        let test = "testFlexWithUnequalIntrinsicSizes"
        let subnodes = defaultSubnodes(size: size(50, 50), flex: 1)
        setSize(size(150, 150), subnodes[1])
        expectStack(
            style: Style(direction: .horizontal), sizeRange: range(300, 0, 300, 150), subnodes: subnodes,
            test: test, identifier: "underflow", size: size(300, 150), frames: [
                "white": rect(0, 0, 300, 150),
                "red": rect(0, 0, 68, 50), "blue": rect(68, 0, 166, 150), "green": rect(234, 0, 66, 50),
            ]
        )
        expectStack(
            style: Style(direction: .horizontal), sizeRange: range(200, 0, 200, 150), subnodes: subnodes,
            test: test, identifier: "overflow", size: size(200, 150), frames: [
                "white": rect(0, 0, 200, 150),
                "red": rect(0, 0, 40, 50), "blue": rect(40, 0, 120, 150), "green": rect(160, 0, 40, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testCrossAxisSizeBehaviors
    @Test func crossAxisSizeBehaviors() {
        let test = "testCrossAxisSizeBehaviors"
        let subnodes = defaultSubnodes()
        setSize(size(50, 50), subnodes[0])
        setSize(size(100, 50), subnodes[1])
        setSize(size(150, 50), subnodes[2])
        expectStack(
            style: Style(direction: .vertical), sizeRange: range(0, 300, 300, 300), subnodes: subnodes,
            test: test, identifier: "variableHeight", size: size(150, 300), frames: [
                "white": rect(0, 0, 150, 300),
                "red": rect(0, 0, 50, 50), "blue": rect(0, 50, 100, 50), "green": rect(0, 100, 150, 50),
            ]
        )
        expectStack(
            style: Style(direction: .vertical), sizeRange: range(300, 300, 300, 300), subnodes: subnodes,
            test: test, identifier: "fixedHeight", size: size(300, 300), frames: [
                "white": rect(0, 0, 300, 300),
                "red": rect(0, 0, 50, 50), "blue": rect(0, 50, 100, 50), "green": rect(0, 100, 150, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testStackSpacing
    @Test func stackSpacing() {
        let subnodes = defaultSubnodes()
        setSize(size(50, 50), subnodes[0])
        setSize(size(100, 50), subnodes[1])
        setSize(size(150, 50), subnodes[2])
        expectStack(
            style: Style(direction: .vertical, spacing: 10), sizeRange: range(0, 300, 300, 300),
            subnodes: subnodes, test: "testStackSpacing", identifier: "variableHeight", size: size(150, 300),
            frames: [
                "white": rect(0, 0, 150, 300),
                "red": rect(0, 0, 50, 50), "blue": rect(0, 60, 100, 50), "green": rect(0, 120, 150, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testStackSpacingWithChildrenHavingNilObjects
    @Test func stackSpacingWithChildrenHavingNilObjects() {
        let background = TestNode(.blue)
        let spec = InsetLayout(
            insets: LayoutInsets(top: 10, left: 10, bottom: 10, right: 10),
            child: BackgroundLayout(
                child: StackLayout(
                    direction: .vertical, spacing: 10, justifyContent: .start, alignItems: .stretch, children: []
                ),
                background: background
            )
        )
        expectSnapshotLayout(
            spec, sizeRange: range(300, 0, 300, 300), subnodes: [background],
            reference: reference("testStackSpacingWithChildrenHavingNilObjects", "variableHeight"),
            size: size(300, 20), frames: [
                "blue": rect(10, 10, 280, 0), // unconfirmed: zero height (empty stack), nothing drawn
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testChildSpacing
    @Test func childSpacing() {
        let test = "testChildSpacing"
        let anySize = range(0, 0, .infinity, .infinity)
        var style = Style(direction: .vertical)
        let subnodes = defaultSubnodes()
        setSize(size(50, 50), subnodes[0])
        setSize(size(100, 70), subnodes[1])
        setSize(size(150, 90), subnodes[2])

        subnodes[1].style.spacingBefore = 10
        subnodes[2].style.spacingBefore = 20
        expectStack(
            style: style, sizeRange: anySize, subnodes: subnodes, test: test, identifier: "spacingBefore",
            size: size(150, 240), frames: [
                "white": rect(0, 0, 150, 240),
                "red": rect(0, 0, 50, 50), "blue": rect(0, 60, 100, 70), "green": rect(0, 150, 150, 90),
            ]
        )

        subnodes[1].style.spacingBefore = 0
        subnodes[2].style.spacingBefore = 0
        subnodes[1].style.spacingAfter = 10
        subnodes[2].style.spacingAfter = 20
        expectStack(
            style: style, sizeRange: anySize, subnodes: subnodes, test: test, identifier: "spacingAfter",
            size: size(150, 240), frames: [
                "white": rect(0, 0, 150, 240),
                "red": rect(0, 0, 50, 50), "blue": rect(0, 50, 100, 70), "green": rect(0, 130, 150, 90),
            ]
        )

        subnodes[1].style.spacingAfter = 0
        subnodes[2].style.spacingAfter = 0
        style.spacing = 10
        subnodes[1].style.spacingBefore = -10
        subnodes[1].style.spacingAfter = -10
        expectStack(
            style: style, sizeRange: anySize, subnodes: subnodes, test: test, identifier: "spacingBalancedOut",
            size: size(150, 210), frames: [
                "white": rect(0, 0, 150, 210),
                "red": rect(0, 0, 50, 50), "blue": rect(0, 50, 100, 70), "green": rect(0, 120, 150, 90),
            ]
        )
    }

    /// Red 50x50, blue 100x70, green 150x90 with spacingBefore 0 / 20 / 30.
    private func spacedSubnodes() -> [TestNode] {
        let subnodes = defaultSubnodes()
        setSize(size(50, 50), subnodes[0])
        setSize(size(100, 70), subnodes[1])
        setSize(size(150, 90), subnodes[2])
        subnodes[0].style.spacingBefore = 0
        subnodes[1].style.spacingBefore = 20
        subnodes[2].style.spacingBefore = 30
        return subnodes
    }

    // upstream: ASStackLayoutSnapshotTests.testJustifiedCenterWithChildSpacing
    @Test func justifiedCenterWithChildSpacing() {
        expectStack(
            style: Style(direction: .vertical, justifyContent: .center), sizeRange: range(0, 300, 300, 300),
            subnodes: spacedSubnodes(), test: "testJustifiedCenterWithChildSpacing", identifier: "variableHeight",
            size: size(150, 300), frames: [
                "white": rect(0, 0, 150, 300),
                "red": rect(0, 20, 50, 50), "blue": rect(0, 90, 100, 70), "green": rect(0, 190, 150, 90),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testJustifiedSpaceBetweenWithOneChild
    @Test func justifiedSpaceBetweenWithOneChild() {
        expectStack(
            style: Style(direction: .horizontal, justifyContent: .spaceBetween),
            sizeRange: range(300, 0, 300, .infinity), subnodes: [TestNode(.red, size: size(50, 50))],
            test: "testJustifiedSpaceBetweenWithOneChild", size: size(300, 50), frames: [
                "white": rect(0, 0, 300, 50),
                "red": rect(0, 0, 50, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testJustifiedSpaceAroundWithOneChild
    @Test func justifiedSpaceAroundWithOneChild() {
        expectStack(
            style: Style(direction: .horizontal, justifyContent: .spaceAround),
            sizeRange: range(300, 0, 300, .infinity), subnodes: [TestNode(.red, size: size(50, 50))],
            test: "testJustifiedSpaceAroundWithOneChild", size: size(300, 50), frames: [
                "white": rect(0, 0, 300, 50),
                "red": rect(125, 0, 50, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testJustifiedSpaceBetweenWithRemainingSpace
    @Test func justifiedSpaceBetweenWithRemainingSpace() {
        expectJustify(
            .spaceBetween, flex: 0, sizeRange: range(301, 0, 301, 300),
            test: "testJustifiedSpaceBetweenWithRemainingSpace", identifier: nil, size: size(301, 50), frames: [
                "white": rect(0, 0, 301, 50),
                "red": rect(0, 0, 50, 50), "blue": rect(377.0 / 3, 0, 50, 50), "green": rect(251, 0, 50, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testJustifiedSpaceAroundWithRemainingSpace
    @Test func justifiedSpaceAroundWithRemainingSpace() {
        expectJustify(
            .spaceAround, flex: 0, sizeRange: range(305, 0, 305, 300),
            test: "testJustifiedSpaceAroundWithRemainingSpace", identifier: nil, size: size(305, 50), frames: [
                "white": rect(0, 0, 305, 50),
                "red": rect(26, 0, 50, 50), "blue": rect(383.0 / 3, 0, 50, 50),
                "green": rect(688.0 / 3, 0, 50, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testChildThatChangesCrossSizeWhenMainSizeIsFlexed
    @Test func childThatChangesCrossSizeWhenMainSizeIsFlexed() {
        let blue = TestNode(.blue)
        let red = TestNode(.red, size: size(50, 50))
        let ratio = RatioLayout(ratio: 1.5, child: blue)
        ratio.style.flexBasis = Dimension(fraction: 1)
        ratio.style.flexGrow = 1
        ratio.style.flexShrink = 1
        expectStack(
            makeStack(Style(direction: .horizontal), children: [ratio, red]), sizeRange: range(150, 0, 150, .infinity),
            subnodes: [blue, red], test: "testChildThatChangesCrossSizeWhenMainSizeIsFlexed", size: size(150, 150),
            frames: [
                "white": rect(0, 0, 150, 150),
                "blue": rect(0, 0, 100, 150), "red": rect(100, 0, 50, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testAlignCenterWithFlexedMainDimension
    @Test func alignCenterWithFlexedMainDimension() {
        let subnodes = [TestNode(.red, size: size(100, 100)), TestNode(.blue, size: size(50, 50))]
        subnodes[0].style.flexShrink = 1
        subnodes[1].style.flexShrink = 1
        expectStack(
            style: Style(direction: .vertical, alignItems: .center), sizeRange: range(150, 0, 150, 100),
            subnodes: subnodes, test: "testAlignCenterWithFlexedMainDimension", size: size(150, 100), frames: [
                "white": rect(0, 0, 150, 100),
                "red": rect(25, 0, 100, 200.0 / 3), "blue": rect(50, 200.0 / 3, 50, 100.0 / 3),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testAlignCenterWithIndefiniteCrossDimension
    @Test func alignCenterWithIndefiniteCrossDimension() {
        let red = TestNode(.red, size: size(100, 100))
        let blue = TestNode(.blue, size: size(50, 50))
        blue.style.alignSelf = .center
        expectStack(
            style: Style(direction: .horizontal), sizeRange: range(150, 0, 150, .infinity), subnodes: [red, blue],
            test: "testAlignCenterWithIndefiniteCrossDimension", size: size(150, 100), frames: [
                "white": rect(0, 0, 150, 100),
                "red": rect(0, 0, 100, 100), "blue": rect(100, 25, 50, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testAlignedStart
    @Test func alignedStart() {
        expectStack(
            style: Style(direction: .vertical, justifyContent: .center, alignItems: .start),
            sizeRange: SizeRange(size: size(300, 300)), subnodes: spacedSubnodes(), test: "testAlignedStart",
            size: size(300, 300), frames: [
                "white": rect(0, 0, 300, 300),
                "red": rect(0, 20, 50, 50), "blue": rect(0, 90, 100, 70), "green": rect(0, 190, 150, 90),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testAlignedEnd
    @Test func alignedEnd() {
        expectStack(
            style: Style(direction: .vertical, justifyContent: .center, alignItems: .end),
            sizeRange: SizeRange(size: size(300, 300)), subnodes: spacedSubnodes(), test: "testAlignedEnd",
            size: size(300, 300), frames: [
                "white": rect(0, 0, 300, 300),
                "red": rect(250, 20, 50, 50), "blue": rect(200, 90, 100, 70), "green": rect(150, 190, 150, 90),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testAlignedCenter
    @Test func alignedCenter() {
        expectStack(
            style: Style(direction: .vertical, justifyContent: .center, alignItems: .center),
            sizeRange: SizeRange(size: size(300, 300)), subnodes: spacedSubnodes(), test: "testAlignedCenter",
            size: size(300, 300), frames: [
                "white": rect(0, 0, 300, 300),
                "red": rect(125, 20, 50, 50), "blue": rect(100, 90, 100, 70), "green": rect(75, 190, 150, 90),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testAlignedStretchNoChildExceedsMin
    @Test func alignedStretchNoChildExceedsMin() {
        expectStack(
            style: Style(direction: .vertical, justifyContent: .center, alignItems: .stretch),
            sizeRange: range(200, 200, 300, 300), subnodes: spacedSubnodes(),
            test: "testAlignedStretchNoChildExceedsMin",
            size: size(200, 260), frames: [
                "white": rect(0, 0, 200, 260),
                "red": rect(0, 0, 50, 50), "blue": rect(0, 70, 100, 70), "green": rect(0, 170, 150, 90),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testAlignedStretchOneChildExceedsMin
    @Test func alignedStretchOneChildExceedsMin() {
        expectStack(
            style: Style(direction: .vertical, justifyContent: .center, alignItems: .stretch),
            sizeRange: range(50, 50, 300, 300), subnodes: spacedSubnodes(),
            test: "testAlignedStretchOneChildExceedsMin",
            size: size(150, 260), frames: [
                "white": rect(0, 0, 150, 260),
                "red": rect(0, 0, 50, 50), "blue": rect(0, 70, 100, 70), "green": rect(0, 170, 150, 90),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testEmptyStack
    @Test func emptyStack() {
        expectStack(
            style: Style(), sizeRange: range(50, 50, 300, 300), subnodes: [], test: "testEmptyStack",
            size: size(50, 50), frames: [
                "white": rect(0, 0, 50, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testFixedFlexBasisAppliedWhenFlexingItems
    @Test func fixedFlexBasisAppliedWhenFlexingItems() {
        let test = "testFixedFlexBasisAppliedWhenFlexingItems"
        let subnodes = defaultSubnodes(size: size(50, 50))
        setSize(size(150, 150), subnodes[1])
        for subnode in subnodes {
            subnode.style.flexGrow = 1
            subnode.style.flexBasis = Dimension(points: 10)
        }
        expectStack(
            style: Style(direction: .horizontal), sizeRange: range(300, 0, 300, 150), subnodes: subnodes,
            test: test, identifier: "underflow", size: size(300, 150), frames: [
                "white": rect(0, 0, 300, 150),
                "red": rect(0, 0, 100, 50), "blue": rect(100, 0, 100, 150), "green": rect(200, 0, 100, 50),
            ]
        )
        expectStack(
            style: Style(direction: .horizontal), sizeRange: range(200, 0, 200, 150), subnodes: subnodes,
            test: test, identifier: "overflow", size: size(200, 150), frames: [
                "white": rect(0, 0, 200, 150),
                "red": rect(0, 0, 68, 50), "blue": rect(68, 0, 66, 150), "green": rect(134, 0, 66, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testFractionalFlexBasisResolvesAgainstParentSize
    @Test func fractionalFlexBasisResolvesAgainstParentSize() {
        let subnodes = defaultSubnodes(size: size(50, 50))
        for subnode in subnodes {
            subnode.style.flexGrow = 1
        }
        subnodes[0].style.flexBasis = Dimension(fraction: 0.5)
        expectStack(
            style: Style(direction: .horizontal), sizeRange: range(200, 0, 200, .infinity), subnodes: subnodes,
            test: "testFractionalFlexBasisResolvesAgainstParentSize", size: size(200, 50), frames: [
                "white": rect(0, 0, 200, 50), // unconfirmed: fully covered; background spans the stack
                "red": rect(0, 0, 100, 50), "blue": rect(100, 0, 50, 50), "green": rect(150, 0, 50, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testFixedFlexBasisOverridesIntrinsicSizeForNonFlexingChildren
    @Test func fixedFlexBasisOverridesIntrinsicSizeForNonFlexingChildren() {
        let subnodes = defaultSubnodes()
        setSize(size(50, 50), subnodes[0])
        setSize(size(150, 150), subnodes[1])
        setSize(size(150, 50), subnodes[2])
        for subnode in subnodes {
            subnode.style.flexBasis = Dimension(points: 20)
        }
        expectStack(
            style: Style(direction: .horizontal), sizeRange: range(300, 0, 300, 150), subnodes: subnodes,
            test: "testFixedFlexBasisOverridesIntrinsicSizeForNonFlexingChildren", size: size(300, 150), frames: [
                "white": rect(0, 0, 300, 150),
                "red": rect(0, 0, 20, 50), "blue": rect(20, 0, 20, 150), "green": rect(40, 0, 20, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testCrossAxisStretchingOccursAfterStackAxisFlexing
    @Test func crossAxisStretchingOccursAfterStackAxisFlexing() {
        let green = TestNode(.green)
        let blue = TestNode(.blue)
        let red = TestNode(.red, size: size(500, 500))
        blue.style.width = Dimension(points: 10)
        red.style.flexGrow = 1
        red.style.flexShrink = 1
        let spec = BackgroundLayout(
            child: InsetLayout(
                insets: LayoutInsets(top: 10, left: 10, bottom: 10, right: 10),
                child: StackLayout(
                    direction: .horizontal, spacing: 0, justifyContent: .start, alignItems: .stretch,
                    children: [blue, red]
                )
            ),
            background: green
        )
        expectSnapshotLayout(
            spec, sizeRange: range(300, 0, 300, .infinity), subnodes: [green, blue, red],
            reference: reference("testCrossAxisStretchingOccursAfterStackAxisFlexing", nil), size: size(300, 520),
            frames: [
                "green": rect(0, 0, 300, 520),
                "blue": rect(10, 10, 10, 500), "red": rect(20, 10, 270, 500),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testPositiveViolationIsDistributedEqually
    @Test func positiveViolationIsDistributedEqually() {
        let subnodes = defaultSubnodes(size: size(50, 50))
        subnodes[0].style.flexGrow = 1
        subnodes[2].style.flexGrow = 1
        expectStack(
            style: Style(direction: .horizontal), sizeRange: SizeRange(size: size(350, 350)), subnodes: subnodes,
            test: "testPositiveViolationIsDistributedEqually", size: size(350, 350), frames: [
                "white": rect(0, 0, 350, 350),
                "red": rect(0, 0, 150, 50), "blue": rect(150, 0, 50, 50), "green": rect(200, 0, 150, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testPositiveViolationIsDistributedEquallyWithArbitraryFloats
    @Test func positiveViolationIsDistributedEquallyWithArbitraryFloats() {
        let subnodes = defaultSubnodes(size: size(50, 50))
        subnodes[0].style.flexGrow = 0.5
        subnodes[2].style.flexGrow = 0.5
        expectStack(
            style: Style(direction: .horizontal), sizeRange: SizeRange(size: size(350, 350)), subnodes: subnodes,
            test: "testPositiveViolationIsDistributedEquallyWithArbitraryFloats", size: size(350, 350), frames: [
                "white": rect(0, 0, 350, 350),
                "red": rect(0, 0, 150, 50), "blue": rect(150, 0, 50, 50), "green": rect(200, 0, 150, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testPositiveViolationIsDistributedProportionally
    @Test func positiveViolationIsDistributedProportionally() {
        let subnodes = defaultSubnodes(size: size(50, 50))
        subnodes[0].style.flexGrow = 1
        subnodes[1].style.flexGrow = 2
        subnodes[2].style.flexGrow = 1
        expectStack(
            style: Style(direction: .vertical), sizeRange: SizeRange(size: size(350, 350)), subnodes: subnodes,
            test: "testPositiveViolationIsDistributedProportionally", size: size(350, 350), frames: [
                "white": rect(0, 0, 350, 350),
                "red": rect(0, 0, 50, 100), "blue": rect(0, 100, 50, 150), "green": rect(0, 250, 50, 100),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testPositiveViolationIsDistributedProportionallyWithArbitraryFloats
    @Test func positiveViolationIsDistributedProportionallyWithArbitraryFloats() {
        let subnodes = defaultSubnodes(size: size(50, 50))
        subnodes[0].style.flexGrow = 0.25
        subnodes[1].style.flexGrow = 0.50
        subnodes[2].style.flexGrow = 0.25
        expectStack(
            style: Style(direction: .vertical), sizeRange: SizeRange(size: size(350, 350)), subnodes: subnodes,
            test: "testPositiveViolationIsDistributedProportionallyWithArbitraryFloats", size: size(350, 350), frames: [
                "white": rect(0, 0, 350, 350),
                "red": rect(0, 0, 50, 100), "blue": rect(0, 100, 50, 150), "green": rect(0, 250, 50, 100),
            ]
        )
    }

    /// Red, blue, green, yellow, all of `size`, flex factors zero.
    private func fourSubnodes(size: CGSize) -> [TestNode] {
        defaultSubnodes(size: size) + [TestNode(.yellow, size: size)]
    }

    // upstream: ASStackLayoutSnapshotTests.testPositiveViolationIsDistributedEquallyAmongMixedChildren
    @Test func positiveViolationIsDistributedEquallyAmongMixedChildren() {
        let subnodes = fourSubnodes(size: size(50, 50))
        subnodes[0].style.flexShrink = 1
        subnodes[1].style.flexGrow = 1
        subnodes[2].style.flexShrink = 0
        subnodes[3].style.flexGrow = 1
        expectStack(
            style: Style(direction: .horizontal), sizeRange: SizeRange(size: size(400, 400)), subnodes: subnodes,
            test: "testPositiveViolationIsDistributedEquallyAmongMixedChildren", size: size(400, 400), frames: [
                "white": rect(0, 0, 400, 400),
                "red": rect(0, 0, 50, 50), "blue": rect(50, 0, 150, 50),
                "green": rect(200, 0, 50, 50), "yellow": rect(250, 0, 150, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testPositiveViolationIsDistributedEquallyAmongMixedChildrenWithArbitraryFloats
    @Test func positiveViolationIsDistributedEquallyAmongMixedChildrenWithArbitraryFloats() {
        let subnodes = fourSubnodes(size: size(50, 50))
        subnodes[0].style.flexShrink = 1.0
        subnodes[1].style.flexGrow = 0.5
        subnodes[2].style.flexShrink = 0.0
        subnodes[3].style.flexGrow = 0.5
        expectStack(
            style: Style(direction: .horizontal), sizeRange: SizeRange(size: size(400, 400)), subnodes: subnodes,
            test: "testPositiveViolationIsDistributedEquallyAmongMixedChildrenWithArbitraryFloats", size: size(
                400,
                400
            ),
            frames: [
                "white": rect(0, 0, 400, 400),
                "red": rect(0, 0, 50, 50), "blue": rect(50, 0, 150, 50),
                "green": rect(200, 0, 50, 50), "yellow": rect(250, 0, 150, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testPositiveViolationIsDistributedProportionallyAmongMixedChildren
    @Test func positiveViolationIsDistributedProportionallyAmongMixedChildren() {
        let subnodes = fourSubnodes(size: size(50, 50))
        subnodes[0].style.flexShrink = 1
        subnodes[1].style.flexGrow = 3
        subnodes[2].style.flexShrink = 0
        subnodes[3].style.flexGrow = 1
        expectStack(
            style: Style(direction: .vertical), sizeRange: SizeRange(size: size(400, 400)), subnodes: subnodes,
            test: "testPositiveViolationIsDistributedProportionallyAmongMixedChildren", size: size(400, 400), frames: [
                "white": rect(0, 0, 400, 400),
                "red": rect(0, 0, 50, 50), "blue": rect(0, 50, 50, 200),
                "green": rect(0, 250, 50, 50), "yellow": rect(0, 300, 50, 100),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testPositiveViolationIsDistributedProportionallyAmongMixedChildrenWithArbitraryFloats
    @Test func positiveViolationIsDistributedProportionallyAmongMixedChildrenWithArbitraryFloats() {
        let subnodes = fourSubnodes(size: size(50, 50))
        subnodes[0].style.flexShrink = 1.0
        subnodes[1].style.flexGrow = 0.75
        subnodes[2].style.flexShrink = 0.0
        subnodes[3].style.flexGrow = 0.25
        expectStack(
            style: Style(direction: .vertical), sizeRange: SizeRange(size: size(400, 400)), subnodes: subnodes,
            test: "testPositiveViolationIsDistributedProportionallyAmongMixedChildrenWithArbitraryFloats",
            size: size(400, 400), frames: [
                "white": rect(0, 0, 400, 400),
                "red": rect(0, 0, 50, 50), "blue": rect(0, 50, 50, 200),
                "green": rect(0, 250, 50, 50), "yellow": rect(0, 300, 50, 100),
            ]
        )
    }

    /// Green 50x25, blue 50x0, red 50x100.
    private func remainingViolationSubnodes(grow: (CGFloat, CGFloat, CGFloat)) -> [TestNode] {
        let subnodes = [
            TestNode(.green, size: size(50, 25)), TestNode(.blue, size: size(50, 0)), TestNode(
                .red,
                size: size(50, 100)
            ),
        ]
        subnodes[0].style.flexGrow = grow.0
        subnodes[1].style.flexGrow = grow.1
        subnodes[2].style.flexGrow = grow.2
        return subnodes
    }

    // upstream: ASStackLayoutSnapshotTests.testRemainingViolationIsAppliedProperlyToFirstFlexibleChild
    @Test func remainingViolationIsAppliedProperlyToFirstFlexibleChild() {
        expectStack(
            style: Style(direction: .vertical), sizeRange: SizeRange(size: size(300, 300)),
            subnodes: remainingViolationSubnodes(grow: (0, 1, 1)),
            test: "testRemainingViolationIsAppliedProperlyToFirstFlexibleChild", size: size(300, 300), frames: [
                "white": rect(0, 0, 300, 300),
                "green": rect(0, 0, 50, 25), "blue": rect(0, 25, 50, 88), "red": rect(0, 113, 50, 187),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testRemainingViolationIsAppliedProperlyToFirstFlexibleChildWithArbitraryFloats
    @Test func remainingViolationIsAppliedProperlyToFirstFlexibleChildWithArbitraryFloats() {
        expectStack(
            style: Style(direction: .vertical), sizeRange: SizeRange(size: size(300, 300)),
            subnodes: remainingViolationSubnodes(grow: (0.0, 0.5, 0.5)),
            test: "testRemainingViolationIsAppliedProperlyToFirstFlexibleChildWithArbitraryFloats", size: size(
                300,
                300
            ),
            frames: [
                "white": rect(0, 0, 300, 300),
                "green": rect(0, 0, 50, 25), "blue": rect(0, 25, 50, 88), "red": rect(0, 113, 50, 187),
            ]
        )
    }

    /// Green, blue, red with the given sizes and flexShrink factors.
    private func shrinkSubnodes(_ sizes: [CGSize], shrink: [CGFloat]) -> [TestNode] {
        let subnodes = [
            TestNode(.green, size: sizes[0]),
            TestNode(.blue, size: sizes[1]),
            TestNode(.red, size: sizes[2]),
        ]
        for (subnode, factor) in zip(subnodes, shrink) {
            subnode.style.flexShrink = factor
        }
        return subnodes
    }

    // upstream: ASStackLayoutSnapshotTests.testNegativeViolationIsDistributedBasedOnSize
    @Test func negativeViolationIsDistributedBasedOnSize() {
        expectStack(
            style: Style(direction: .horizontal), sizeRange: SizeRange(size: size(400, 400)),
            subnodes: shrinkSubnodes([size(300, 50), size(100, 50), size(200, 50)], shrink: [1, 0, 1]),
            test: "testNegativeViolationIsDistributedBasedOnSize", size: size(400, 400), frames: [
                "white": rect(0, 0, 400, 400),
                "green": rect(0, 0, 180, 50), "blue": rect(180, 0, 100, 50), "red": rect(280, 0, 120, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testNegativeViolationIsDistributedBasedOnSizeWithArbitraryFloats
    @Test func negativeViolationIsDistributedBasedOnSizeWithArbitraryFloats() {
        expectStack(
            style: Style(direction: .horizontal), sizeRange: SizeRange(size: size(400, 400)),
            subnodes: shrinkSubnodes([size(300, 50), size(100, 50), size(200, 50)], shrink: [0.5, 0.0, 0.5]),
            test: "testNegativeViolationIsDistributedBasedOnSizeWithArbitraryFloats", size: size(400, 400), frames: [
                "white": rect(0, 0, 400, 400),
                "green": rect(0, 0, 180, 50), "blue": rect(180, 0, 100, 50), "red": rect(280, 0, 120, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testNegativeViolationIsDistributedBasedOnSizeAndFlexFactor
    @Test func negativeViolationIsDistributedBasedOnSizeAndFlexFactor() {
        expectStack(
            style: Style(direction: .vertical), sizeRange: SizeRange(size: size(400, 400)),
            subnodes: shrinkSubnodes([size(50, 300), size(50, 100), size(50, 200)], shrink: [2, 1, 2]),
            test: "testNegativeViolationIsDistributedBasedOnSizeAndFlexFactor", size: size(400, 400), frames: [
                "white": rect(0, 0, 400, 400),
                "green": rect(0, 0, 50, 191), "blue": rect(0, 191, 50, 82),
                // 382/3: the box overflows the 400pt host by one pixel, which the image clips to 127.
                "red": rect(0, 273, 50, 382.0 / 3),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testNegativeViolationIsDistributedBasedOnSizeAndFlexFactorWithArbitraryFloats
    @Test func negativeViolationIsDistributedBasedOnSizeAndFlexFactorWithArbitraryFloats() {
        expectStack(
            style: Style(direction: .vertical), sizeRange: SizeRange(size: size(400, 400)),
            subnodes: shrinkSubnodes([size(50, 300), size(50, 100), size(50, 200)], shrink: [0.4, 0.2, 0.4]),
            test: "testNegativeViolationIsDistributedBasedOnSizeAndFlexFactorWithArbitraryFloats", size: size(400, 400),
            frames: [
                "white": rect(0, 0, 400, 400),
                "green": rect(0, 0, 50, 191), "blue": rect(0, 191, 50, 82),
                // 382/3: the box overflows the 400pt host by one pixel, which the image clips to 127.
                "red": rect(0, 273, 50, 382.0 / 3),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testNegativeViolationIsDistributedBasedOnSizeAmongMixedChildrenChildren
    @Test func negativeViolationIsDistributedBasedOnSizeAmongMixedChildrenChildren() {
        let subnodes = fourSubnodes(size: size(150, 50))
        subnodes[0].style.flexGrow = 1
        subnodes[1].style.flexShrink = 1
        subnodes[2].style.flexGrow = 0
        subnodes[3].style.flexShrink = 1
        expectStack(
            style: Style(direction: .horizontal), sizeRange: SizeRange(size: size(400, 400)), subnodes: subnodes,
            test: "testNegativeViolationIsDistributedBasedOnSizeAmongMixedChildrenChildren", size: size(400, 400),
            frames: [
                "white": rect(0, 0, 400, 400),
                "red": rect(0, 0, 150, 50), "blue": rect(150, 0, 50, 50),
                "green": rect(200, 0, 150, 50), "yellow": rect(350, 0, 50, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testNegativeViolationIsDistributedBasedOnSizeAmongMixedChildrenWithArbitraryFloats
    @Test func negativeViolationIsDistributedBasedOnSizeAmongMixedChildrenWithArbitraryFloats() {
        let subnodes = fourSubnodes(size: size(150, 50))
        subnodes[0].style.flexGrow = 1.0
        subnodes[1].style.flexShrink = 0.5
        subnodes[2].style.flexGrow = 0.0
        subnodes[3].style.flexShrink = 0.5
        expectStack(
            style: Style(direction: .horizontal), sizeRange: SizeRange(size: size(400, 400)), subnodes: subnodes,
            test: "testNegativeViolationIsDistributedBasedOnSizeAmongMixedChildrenWithArbitraryFloats",
            size: size(400, 400), frames: [
                "white": rect(0, 0, 400, 400),
                "red": rect(0, 0, 150, 50), "blue": rect(150, 0, 50, 50),
                "green": rect(200, 0, 150, 50), "yellow": rect(350, 0, 50, 50),
            ]
        )
    }

    /// Green 50x150, blue 50x100, red 50x150, yellow 50x200.
    private func mixedFlexFactorSubnodes() -> [TestNode] {
        [
            TestNode(.green, size: size(50, 150)), TestNode(.blue, size: size(50, 100)),
            TestNode(.red, size: size(50, 150)), TestNode(.yellow, size: size(50, 200)),
        ]
    }

    // upstream: ASStackLayoutSnapshotTests.testNegativeViolationIsDistributedBasedOnSizeAndFlexFactorAmongMixedChildren
    @Test func negativeViolationIsDistributedBasedOnSizeAndFlexFactorAmongMixedChildren() {
        let subnodes = mixedFlexFactorSubnodes()
        subnodes[0].style.flexGrow = 1
        subnodes[1].style.flexShrink = 1
        subnodes[2].style.flexGrow = 0
        subnodes[3].style.flexShrink = 3
        expectStack(
            style: Style(direction: .vertical), sizeRange: SizeRange(size: size(400, 400)), subnodes: subnodes,
            test: "testNegativeViolationIsDistributedBasedOnSizeAndFlexFactorAmongMixedChildren", size: size(400, 400),
            frames: [
                "white": rect(0, 0, 400, 400),
                "green": rect(0, 0, 50, 150), "blue": rect(0, 150, 50, 215.0 / 3),
                "red": rect(0, 665.0 / 3, 50, 150),
                // 86/3: the box overflows the 400pt host by one pixel, which the image clips to 85/3.
                "yellow": rect(0, 1115.0 / 3, 50, 86.0 / 3),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testNegativeViolationIsDistributedBasedOnSizeAndFlexFactorAmongMixedChildrenArbitraryFloats
    @Test func negativeViolationIsDistributedBasedOnSizeAndFlexFactorAmongMixedChildrenArbitraryFloats() {
        let subnodes = mixedFlexFactorSubnodes()
        subnodes[0].style.flexGrow = 1.0
        subnodes[1].style.flexShrink = 0.25
        subnodes[2].style.flexGrow = 0.0
        subnodes[3].style.flexShrink = 0.75
        expectStack(
            style: Style(direction: .vertical), sizeRange: SizeRange(size: size(400, 400)), subnodes: subnodes,
            test: "testNegativeViolationIsDistributedBasedOnSizeAndFlexFactorAmongMixedChildrenArbitraryFloats",
            size: size(400, 400), frames: [
                "white": rect(0, 0, 400, 400),
                "green": rect(0, 0, 50, 150), "blue": rect(0, 150, 50, 215.0 / 3),
                "red": rect(0, 665.0 / 3, 50, 150),
                // 86/3: the box overflows the 400pt host by one pixel, which the image clips to 85/3.
                "yellow": rect(0, 1115.0 / 3, 50, 86.0 / 3),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testNegativeViolationIsDistributedBasedOnSizeAndFlexFactorDoesNotShrinkToZero
    @Test func negativeViolationIsDistributedBasedOnSizeAndFlexFactorDoesNotShrinkToZero() {
        expectStack(
            style: Style(direction: .horizontal), sizeRange: SizeRange(size: size(400, 400)),
            subnodes: shrinkSubnodes([size(300, 50), size(100, 50), size(200, 50)], shrink: [1, 2, 1]),
            test: "testNegativeViolationIsDistributedBasedOnSizeAndFlexFactorDoesNotShrinkToZero", size: size(400, 400),
            frames: [
                "white": rect(0, 0, 400, 400),
                "green": rect(0, 0, 643.0 / 3, 50), "blue": rect(643.0 / 3, 0, 43, 50),
                // 143: the box overflows the 400pt host by one pixel, which the image clips to 428/3.
                "red": rect(772.0 / 3, 0, 143, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testNegativeViolationIsDistributedBasedOnSizeAndFlexFactorDoesNotShrinkToZeroWithArbitraryFloats
    @Test func negativeViolationIsDistributedBasedOnSizeAndFlexFactorDoesNotShrinkToZeroWithArbitraryFloats() {
        expectStack(
            style: Style(direction: .horizontal), sizeRange: SizeRange(size: size(400, 400)),
            subnodes: shrinkSubnodes([size(300, 50), size(100, 50), size(200, 50)], shrink: [0.25, 0.50, 0.25]),
            test: "testNegativeViolationIsDistributedBasedOnSizeAndFlexFactorDoesNotShrinkToZeroWithArbitraryFloats",
            size: size(400, 400), frames: [
                "white": rect(0, 0, 400, 400),
                "green": rect(0, 0, 643.0 / 3, 50), "blue": rect(643.0 / 3, 0, 43, 50),
                // 143: the box overflows the 400pt host by one pixel, which the image clips to 428/3.
                "red": rect(772.0 / 3, 0, 143, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testNegativeViolationAndFlexFactorIsNotRespected
    @Test func negativeViolationAndFlexFactorIsNotRespected() {
        let subnodes = [TestNode(.red, size: size(50, 50)), TestNode(.yellow)]
        subnodes[0].style.flexShrink = 0
        subnodes[1].style.flexShrink = 1
        expectStack(
            style: Style(direction: .horizontal), sizeRange: SizeRange(size: size(40, 50)), subnodes: subnodes,
            test: "testNegativeViolationAndFlexFactorIsNotRespected", size: size(40, 50), frames: [
                "white": rect(0, 0, 40, 50), // unconfirmed: fully covered; background spans the stack
                "red": rect(0, 0, 50, 50), // unconfirmed: clipped to 40pt; flexShrink 0 keeps the fixed 50pt
                "yellow": rect(50, 0, 0, 0), // unconfirmed: zero size, outside the host
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testNestedStackLayoutStretchDoesNotViolateWidth
    @Test func nestedStackLayoutStretchDoesNotViolateWidth() {
        let stack = StackLayout()
        stack.direction = .horizontal
        stack.alignItems = .stretch
        stack.style.width = Dimension(points: 100)
        stack.style.height = Dimension(points: 100)
        let child = TestNode(.red, size: size(50, 50))
        stack.children = [child]
        expectStack(
            stack, sizeRange: range(0, 0, 300, .infinity), subnodes: [child],
            test: "testNestedStackLayoutStretchDoesNotViolateWidth", size: size(100, 100), frames: [
                "white": rect(0, 0, 100, 100),
                "red": rect(0, 0, 50, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testHorizontalAndVerticalAlignments
    @Test func horizontalAndVerticalAlignments() {
        expectAlignments(
            direction: .horizontal,
            horizontal: .left,
            vertical: .top,
            identifier: "horizontalTopLeft",
            frames: [
                "white": rect(0, 0, 200, 200),
                "red": rect(0, 0, 50, 50), "blue": rect(50, 0, 50, 50), "green": rect(100, 0, 50, 50),
            ]
        )
        expectAlignments(
            direction: .horizontal,
            horizontal: .middle,
            vertical: .center,
            identifier: "horizontalCenter",
            frames: [
                "white": rect(0, 0, 200, 200),
                "red": rect(25, 75, 50, 50), "blue": rect(75, 75, 50, 50), "green": rect(125, 75, 50, 50),
            ]
        )
        expectAlignments(
            direction: .horizontal,
            horizontal: .right,
            vertical: .bottom,
            identifier: "horizontalBottomRight",
            frames: [
                "white": rect(0, 0, 200, 200),
                "red": rect(50, 150, 50, 50), "blue": rect(100, 150, 50, 50), "green": rect(150, 150, 50, 50),
            ]
        )
        expectAlignments(
            direction: .vertical,
            horizontal: .left,
            vertical: .top,
            identifier: "verticalTopLeft",
            frames: [
                "white": rect(0, 0, 200, 200),
                "red": rect(0, 0, 50, 50), "blue": rect(0, 50, 50, 50), "green": rect(0, 100, 50, 50),
            ]
        )
        expectAlignments(
            direction: .vertical,
            horizontal: .middle,
            vertical: .center,
            identifier: "verticalCenter",
            frames: [
                "white": rect(0, 0, 200, 200),
                "red": rect(75, 25, 50, 50), "blue": rect(75, 75, 50, 50), "green": rect(75, 125, 50, 50),
            ]
        )
        expectAlignments(
            direction: .vertical,
            horizontal: .right,
            vertical: .bottom,
            identifier: "verticalBottomRight",
            frames: [
                "white": rect(0, 0, 200, 200),
                "red": rect(150, 50, 50, 50), "blue": rect(150, 100, 50, 50), "green": rect(150, 150, 50, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testDirectionChangeAfterSettingHorizontalAndVerticalAlignments
    @Test func directionChangeAfterSettingHorizontalAndVerticalAlignments() {
        let stack = StackLayout() // Default direction is horizontal
        stack.horizontalAlignment = .right
        stack.verticalAlignment = .center
        #expect(stack.alignItems == .center)
        #expect(stack.justifyContent == .end)

        stack.direction = .vertical
        #expect(stack.alignItems == .end)
        #expect(stack.justifyContent == .center)
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // upstream: ASStackLayoutSnapshotTests.testAlignItemsAndJustifyContentRestrictionsIfHorizontalAndVerticalAlignmentsAreUsed
        @Test func alignItemsAndJustifyContentRestrictionsIfHorizontalAndVerticalAlignmentsAreUsed() async {
            let stack = StackLayout()

            // No assertions should be thrown here because alignments are not used
            stack.alignItems = .end
            stack.justifyContent = .end

            // Set alignments and assert that assertions are thrown
            stack.horizontalAlignment = .middle
            stack.verticalAlignment = .center
            await #expect(processExitsWith: .failure) {
                let stack = StackLayout()
                stack.horizontalAlignment = .middle
                stack.verticalAlignment = .center
                stack.alignItems = .end
            }
            await #expect(processExitsWith: .failure) {
                let stack = StackLayout()
                stack.horizontalAlignment = .middle
                stack.verticalAlignment = .center
                stack.justifyContent = .end
            }

            // Unset alignments. alignItems and justifyContent should not be changed
            stack.horizontalAlignment = .none
            stack.verticalAlignment = .none
            #expect(stack.alignItems == .center)
            #expect(stack.justifyContent == .center)

            // Now that alignments are none, setting alignItems and justifyContent should be allowed again
            stack.alignItems = .end
            stack.justifyContent = .end
            #expect(stack.alignItems == .end)
            #expect(stack.justifyContent == .end)
        }
    #endif

    // upstream: ASStackLayoutSnapshotTests.testFlexWrapWithItemSpacings
    @Test func flexWrapWithItemSpacings() {
        let subnodes = [
            TestNode(.red, size: size(50, 50)), TestNode(.yellow, size: size(50, 50)), TestNode(
                .blue,
                size: size(50, 50)
            ),
        ]
        for subnode in subnodes {
            subnode.style.spacingBefore = 5
            subnode.style.spacingAfter = 5
        }
        expectStack(
            style: Style(direction: .horizontal, spacing: 50, flexWrap: .wrap, alignContent: .start, lineSpacing: 5),
            sizeRange: SizeRange(size: size(230, 300)), subnodes: subnodes, test: "testFlexWrapWithItemSpacings",
            size: size(230, 300), frames: [
                "white": rect(0, 0, 230, 300),
                "red": rect(5, 0, 50, 50), "yellow": rect(115, 0, 50, 50), "blue": rect(5, 55, 50, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testFlexWrapWithItemSpacingsBeingResetOnNewLines
    @Test func flexWrapWithItemSpacingsBeingResetOnNewLines() {
        let colors: [TestColor] = [.red, .yellow, .blue, .magenta, .green, .cyan, .brown, .orange, .purple]
        let subnodes = colors.map { TestNode($0, size: size(50, 50)) }
        for subnode in subnodes {
            subnode.style.spacingBefore = 5
            subnode.style.spacingAfter = 5
        }
        expectStack(
            style: Style(direction: .horizontal, spacing: 5, flexWrap: .wrap, alignContent: .start, lineSpacing: 5),
            sizeRange: SizeRange(size: size(190, 300)), subnodes: subnodes,
            test: "testFlexWrapWithItemSpacingsBeingResetOnNewLines", size: size(190, 300), frames: [
                "white": rect(0, 0, 190, 300),
                "red": rect(5, 0, 50, 50), "yellow": rect(70, 0, 50, 50), "blue": rect(135, 0, 50, 50),
                "magenta": rect(5, 55, 50, 50), "green": rect(70, 55, 50, 50), "cyan": rect(135, 55, 50, 50),
                "brown": rect(5, 110, 50, 50), "orange": rect(70, 110, 50, 50), "purple": rect(135, 110, 50, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testAlignContentUnderflow
    @Test func alignContentUnderflow() {
        let test = "testAlignContentUnderflow"
        let sizeRange = SizeRange(size: size(110, 300))
        let host = size(110, 300)
        expectAlignContent(
            .start,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentStart",
            size: host,
            frames: twoPerLine(0, 50, 100, host: host)
        )
        expectAlignContent(
            .center,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentCenter",
            size: host,
            frames: twoPerLine(75, 125, 175, host: host)
        )
        expectAlignContent(
            .end,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentEnd",
            size: host,
            frames: twoPerLine(150, 200, 250, host: host)
        )
        expectAlignContent(
            .spaceBetween,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentSpaceBetween",
            size: host,
            frames: twoPerLine(0, 125, 250, host: host)
        )
        expectAlignContent(
            .spaceAround,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentSpaceAround",
            size: host,
            frames: twoPerLine(25, 125, 225, host: host)
        )
        expectAlignContent(
            .stretch,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentStretch",
            size: host,
            frames: twoPerLine(0, 100, 200, host: host)
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testAlignContentOverflow
    @Test func alignContentOverflow() {
        let test = "testAlignContentOverflow"
        let sizeRange = SizeRange(size: size(40, 260))
        let host = size(40, 260)
        expectAlignContent(
            .start,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentStart",
            size: host,
            frames: onePerLine([0, 50, 100, 150, 200, 250], host: host)
        )
        expectAlignContent(
            .center,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentCenter",
            size: host,
            frames: onePerLine([-20, 30, 80, 130, 180, 230], host: host)
        )
        expectAlignContent(
            .end,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentEnd",
            size: host,
            frames: onePerLine([-40, 10, 60, 110, 160, 210], host: host)
        )
        expectAlignContent(
            .spaceBetween,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentSpaceBetween",
            size: host,
            frames: onePerLine([0, 50, 100, 150, 200, 250], host: host)
        )
        expectAlignContent(
            .spaceAround,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentSpaceAround",
            size: host,
            frames: onePerLine([-20, 30, 80, 130, 180, 230], host: host)
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testAlignContentWithUnconstrainedCrossSize
    @Test func alignContentWithUnconstrainedCrossSize() {
        // Every alignment produces the same image (no cross size violation).
        let test = "testAlignContentWithUnconstrainedCrossSize"
        let sizeRange = range(110, 0, 110, .greatestFiniteMagnitude)
        let host = size(110, 150)
        for alignContent: AlignContent in [.start, .center, .end, .spaceBetween, .spaceAround, .stretch] {
            expectAlignContent(
                alignContent,
                sizeRange: sizeRange,
                test: test,
                identifier: nil,
                size: host,
                frames: twoPerLine(0, 50, 100, host: host)
            )
        }
    }

    // upstream: ASStackLayoutSnapshotTests.testAlignContentStretchAndOtherAlignments
    @Test func alignContentStretchAndOtherAlignments() {
        let colors: [TestColor] = [.red, .yellow, .blue, .magenta, .green, .cyan]
        let subnodes = colors.map { TestNode($0, size: size(50, 50)) }
        subnodes[1].style.alignSelf = .start
        subnodes[3].style.alignSelf = .center
        subnodes[5].style.alignSelf = .end
        expectStack(
            style: Style(direction: .horizontal, alignItems: .start, flexWrap: .wrap, alignContent: .stretch),
            sizeRange: SizeRange(size: size(110, 300)), subnodes: subnodes,
            test: "testAlignContentStretchAndOtherAlignments", size: size(110, 300), frames: [
                "white": rect(0, 0, 110, 300),
                "red": rect(0, 0, 50, 50), "yellow": rect(50, 0, 50, 50),
                "blue": rect(0, 100, 50, 50), "magenta": rect(50, 125, 50, 50),
                "green": rect(0, 200, 50, 50), "cyan": rect(50, 250, 50, 50),
            ]
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testAlignContentAndLineSpacingUnderflow
    @Test func alignContentAndLineSpacingUnderflow() {
        let test = "testAlignContentAndLineSpacingUnderflow"
        let sizeRange = SizeRange(size: size(110, 320))
        let host = size(110, 320)
        expectAlignContent(
            .start,
            lineSpacing: 10,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentStart",
            size: host,
            frames: twoPerLine(0, 60, 120, host: host)
        )
        expectAlignContent(
            .center,
            lineSpacing: 10,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentCenter",
            size: host,
            frames: twoPerLine(75, 135, 195, host: host)
        )
        expectAlignContent(
            .end,
            lineSpacing: 10,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentEnd",
            size: host,
            frames: twoPerLine(150, 210, 270, host: host)
        )
        expectAlignContent(
            .spaceBetween,
            lineSpacing: 10,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentSpaceBetween",
            size: host,
            frames: twoPerLine(
                0,
                135,
                270,
                host: host
            )
        )
        expectAlignContent(
            .spaceAround,
            lineSpacing: 10,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentSpaceAround",
            size: host,
            frames: twoPerLine(
                25,
                135,
                245,
                host: host
            )
        )
        expectAlignContent(
            .stretch,
            lineSpacing: 10,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentStretch",
            size: host,
            frames: twoPerLine(0, 110, 220, host: host)
        )
    }

    // upstream: ASStackLayoutSnapshotTests.testAlignContentAndLineSpacingOverflow
    @Test func alignContentAndLineSpacingOverflow() {
        let test = "testAlignContentAndLineSpacingOverflow"
        let sizeRange = SizeRange(size: size(40, 310))
        let host = size(40, 310)
        expectAlignContent(
            .start,
            lineSpacing: 10,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentStart",
            size: host,
            frames: onePerLine([0, 60, 120, 180, 240, 300], host: host)
        )
        expectAlignContent(
            .center,
            lineSpacing: 10,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentCenter",
            size: host,
            frames: onePerLine([-20, 40, 100, 160, 220, 280], host: host)
        )
        expectAlignContent(
            .end,
            lineSpacing: 10,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentEnd",
            size: host,
            frames: onePerLine([-40, 20, 80, 140, 200, 260], host: host)
        )
        expectAlignContent(
            .spaceBetween,
            lineSpacing: 10,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentSpaceBetween",
            size: host,
            frames: onePerLine([0, 60, 120, 180, 240, 300], host: host)
        )
        expectAlignContent(
            .spaceAround,
            lineSpacing: 10,
            sizeRange: sizeRange,
            test: test,
            identifier: "alignContentSpaceAround",
            size: host,
            frames: onePerLine([-20, 40, 100, 160, 220, 280], host: host)
        )
    }
}
