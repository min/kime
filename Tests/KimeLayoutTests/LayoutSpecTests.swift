import CoreGraphics
import KimeCore
@testable import KimeLayout
import KimeTestSupport
import Testing

// Third-party style extension, the Swift replacement for upstream's ASDK_STYLE_PROP_* macros:
// a primitive (extendedWidth), a struct (extendedDimension) and an object (extendedName).

private enum ExtendedWidthKey: LayoutStyleKey {
    static let defaultValue: CGFloat = 0
}

private enum ExtendedDimensionKey: LayoutStyleKey {
    static let defaultValue = Dimension.auto
}

private enum ExtendedNameKey: LayoutStyleKey {
    static let defaultValue: String? = nil
}

private extension LayoutStyle {
    var extendedWidth: CGFloat {
        get { self[ExtendedWidthKey.self] }
        set { self[ExtendedWidthKey.self] = newValue }
    }

    var extendedDimension: Dimension {
        get { self[ExtendedDimensionKey.self] }
        set { self[ExtendedDimensionKey.self] = newValue }
    }

    var extendedName: String? {
        get { self[ExtendedNameKey.self] }
        set { self[ExtendedNameKey.self] = newValue }
    }
}

/// A custom spec using the extended style properties of its children (upstream `ASDKExtendedLayoutContainer`).
private final class ExtendedLayoutContainer: LayoutContainer {
    let core = LayoutContainerCore()

    func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        ComputedLayout(element: self, size: sizeRange.min)
    }

    func doSetSomeStyleValuesToChildren() {
        for child in children {
            child.style.extendedWidth = 100
            child.style.extendedDimension = Dimension(points: 100)
            child.style.extendedName = "ASDK"
        }
    }

    func doUseSomeStyleValuesFromChildren() -> [(CGFloat, Dimension, String?)] {
        children.map { ($0.style.extendedWidth, $0.style.extendedDimension, $0.style.extendedName) }
    }
}

@Suite struct LayoutContainerTests {
    // upstream: ASLayoutContainerTests.testSetPrimitiveToExtendedStyle
    @Test func setPrimitiveToExtendedStyle() {
        let node = TestNode(.red)
        node.style.extendedWidth = 100
        #expect(node.style.extendedWidth == 100, "Primitive value should be set on extended style")
    }

    // upstream: ASLayoutContainerTests.testSetStructToExtendedStyle
    @Test func setStructToExtendedStyle() {
        let node = TestNode(.red)
        node.style.extendedDimension = Dimension(points: 100)
        #expect(node.style.extendedDimension == Dimension(points: 100), "Struct should be set on extended style")
    }

    // upstream: ASLayoutContainerTests.testSetObjectToExtendedStyle
    @Test func setObjectToExtendedStyle() {
        let extendedName = "ASDK"
        let node = TestNode(.red)
        node.style.extendedName = extendedName
        #expect(node.style.extendedName == extendedName, "Object should be set on extended style")
    }

    // upstream: ASLayoutContainerTests.testUseOfExtendedStyleProperties
    @Test func useOfExtendedStyleProperties() {
        let spec = ExtendedLayoutContainer()
        spec.children = [TestNode(.red), TestNode(.blue)]
        spec.doSetSomeStyleValuesToChildren()
        let values = spec.doUseSomeStyleValuesFromChildren()
        #expect(values.count == 2)
        for (width, dimension, name) in values {
            #expect(width == 100)
            #expect(dimension == Dimension(points: 100))
            #expect(name == "ASDK")
        }
    }

    // MARK: - New tests

    // new: unset extension keys read their default value
    @Test func unsetExtensionReadsDefault() {
        let style = LayoutStyle()
        #expect(style.extendedWidth == 0)
        #expect(style.extendedDimension == .auto)
        #expect(style.extendedName == nil)
    }

    // new: base spec children / child storage (ASLayoutContainer setChild:, setChildren:, sublayoutElements)
    @Test func childAndChildren() {
        let spec = EmptyLayout()
        let red = TestNode(.red)
        let blue = TestNode(.blue)
        #expect(spec.child == nil)
        spec.child = red
        #expect(spec.child === red)
        spec.child = nil
        #expect(spec.children.isEmpty)
        spec.children = [red, blue]
        #expect(spec.children.map(ObjectIdentifier.init) == [ObjectIdentifier(red), ObjectIdentifier(blue)])
        #expect(spec.sublayoutElements.count == 2)
        #expect(spec.layoutElementType == .layoutContainer)
    }

    // new: set(child:_:at:) fills gaps with null placeholders (ASLayoutContainer+Subclasses)
    @Test func setChildAtIndexFillsGaps() {
        let spec = EmptyLayout()
        let red = TestNode(.red)
        spec.set(child: red, index: 2)
        #expect(spec.children.count == 3)
        #expect(spec.child(index: 2) === red)
        #expect(spec.child(index: 5) == nil)
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // new: mutating an immutable spec asserts
        @Test func mutatingImmutableSpecAsserts() async {
            await #expect(processExitsWith: .failure) {
                let spec = EmptyLayout()
                spec.isMutable = false
                spec.children = [TestNode(.red)]
            }
        }
    #endif

    // new: a plain spec sizes itself to the minimum constrained size (ASLayoutContainer -calculateLayoutThatFits:)
    @Test func emptySpecUsesMinimumSize() {
        let spec = EmptyLayout()
        let layout = spec.measure(sizeRange: SizeRange(min: size(10, 20), max: size(100, 200)))
        #expect(layout.size == size(10, 20))
        #expect(layout.sublayouts.isEmpty)
        #expect(layout.type == .layoutContainer)
    }

    // new: styled(_:) runs the body with the element's style and returns the element (styledWithBlock:)
    @Test func styledReturnsSelf() {
        let spec = EmptyLayout()
        let returned = spec.styled { $0.flexGrow = 1 }
        #expect(returned === spec)
        #expect(spec.style.flexGrow == 1)
    }

    // new: default calculate chain resolves style.size against the parent size (ASLayoutElementLayoutCalculationDefaults)
    @Test func defaultChainResolvesStyleSize() {
        let spec = EmptyLayout()
        spec.style.width = Dimension(fraction: 0.5)
        spec.style.height = Dimension(points: 30)
        let layout = spec.measure(sizeRange: SizeRange(min: .zero, max: size(200, 200)), parentSize: size(100, 100))
        #expect(layout.size == size(50, 30))
    }

    // new: trait collection propagation reaches every element of the tree (ASTraitCollectionPropagateDown)
    @Test func traitCollectionPropagatesDown() {
        let leaf = TestNode(.red)
        let inner = WrapperLayout(element: leaf)
        let outer = WrapperLayout(elements: [inner])
        var traits = TraitCollection()
        traits.displayScale = 3
        traits.horizontalSizeClass = .compact
        outer.propagate(traitCollection: traits)
        #expect(outer.traitCollection == traits)
        #expect(inner.traitCollection == traits)
        #expect(leaf.traitCollection == traits)
    }

    // new: duplicate elements in a spec tree are found (AS_DEDUPE_LAYOUT_SPEC_TREE)
    @Test func findsDuplicatedElements() {
        let red = TestNode(.red)
        let blue = TestNode(.blue)
        let unique = StackLayout(children: [red, WrapperLayout(element: blue)])
        #expect(unique.findDuplicatedElementsInSubtree() == nil)
        let duplicated = StackLayout(children: [red, WrapperLayout(element: red), blue])
        let duplicates = duplicated.findDuplicatedElementsInSubtree() ?? []
        #expect(duplicates.map(ObjectIdentifier.init) == [ObjectIdentifier(red)])
    }

    // new: a stack measuring its children concurrently (isConcurrent) produces the serial layout,
    // including pixel rounding at the caller's screen scale
    @Test func concurrentStackMatchesSerialStack() {
        func makeStack(concurrent: Bool) -> StackLayout {
            let children = (0..<8).map { index -> TestNode in
                let node = TestNode(.red, size: size(CGFloat(10 + index * 7), CGFloat(5 + index)))
                node.style.flexShrink = CGFloat(index % 3)
                node.style.flexGrow = CGFloat(index % 2)
                node.style.alignSelf = index % 4 == 0 ? .center : .auto
                return node
            }
            let stack = StackLayout(direction: .horizontal, spacing: 1.5, flexWrap: .wrap, children: children)
            stack.isConcurrent = concurrent
            return stack
        }
        let range = SizeRange(min: size(0, 50), max: size(100.3, 200))
        let serial = ScreenScale.withValue(3) { makeStack(concurrent: false).measure(sizeRange: range) }
        let concurrent = ScreenScale.withValue(3) { makeStack(concurrent: true).measure(sizeRange: range) }
        #expect(serial.size == concurrent.size)
        #expect(serial.sublayouts.map(\.frame) == concurrent.sublayouts.map(\.frame))
    }

    // new: specs can be built and measured off the main thread concurrently (Sendable specs)
    @Test func measuringSpecsConcurrently() async {
        await withTaskGroup(of: CGSize.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    let spec = WrapperLayout(element: TestNode(.red, size: size(10, 20)))
                    return spec.measure(sizeRange: .unconstrained).size
                }
            }
            for await result in group {
                #expect(result == size(10, 20))
            }
        }
    }
}
