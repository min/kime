import CoreGraphics
import KimeCore
import KimeLayout
import KimeTestSupport
import Testing

/// A canonical description of a spec tree: each spec's type and configuration, each element's
/// style, and the leaves by name. Two trees with the same signature are the same object graph
/// up to the identity of the spec objects themselves.
func specSignature(_ element: any LayoutElement, indent: String = "") -> String {
    var line = indent
    switch element {
    case let node as TestNode:
        line += "Node(\(node.name))"
    case let spec as StackLayout:
        line += "Stack(\(spec.direction), spacing: \(spec.spacing), justify: \(spec.justifyContent), align: \(spec.alignItems), "
            + "wrap: \(spec.flexWrap), alignContent: \(spec.alignContent), lineSpacing: \(spec.lineSpacing), concurrent: \(spec.isConcurrent))"
    case let spec as InsetLayout:
        line += "Inset(\(spec.insets))"
    case let spec as RatioLayout:
        line += "Ratio(\(spec.ratio))"
    case let spec as CenterLayout:
        line += "Center(\(spec.centeringOptions.rawValue), \(spec.sizingOptions.rawValue))"
    case let spec as RelativeLayout:
        line += "Relative(\(spec.horizontalPosition), \(spec.verticalPosition), \(spec.sizingOption.rawValue))"
    case let spec as AbsoluteLayout:
        line += "Absolute(\(spec.sizing))"
    case let spec as GridLayout:
        line += "Grid(\(spec.columns), rowSpacing: \(spec.rowSpacing), columnSpacing: \(spec.columnSpacing), "
            + "alignment: \(spec.alignment), rowStarts: \(spec.rowStarts))"
    case let spec as LayersLayout:
        line += "Layers(\(spec.alignment))"
    case let spec as CornerLayout:
        line += "Corner(\(spec.cornerLocation), offset: \(spec.offset), wraps: \(spec.wrapsCorner))"
    case is OverlayLayout:
        line += "Overlay"
    case is BackgroundLayout:
        line += "Background"
    case is WrapperLayout:
        line += "Wrapper"
    case is EmptyLayout:
        line += "Empty"
    default:
        line += "Unknown(\(type(of: element)))"
    }
    line += " " + styleSignature(element.style)
    var lines = [line]
    if let spec = element as? any LayoutContainer {
        for child in spec.children {
            lines.append(specSignature(child, indent: indent + "  "))
        }
    }
    return lines.joined(separator: "\n")
}

private func styleSignature(_ style: LayoutStyle) -> String {
    let size = style.size
    return "[size: \(size), grow: \(style.flexGrow), shrink: \(style.flexShrink), basis: \(style.flexBasis), "
        + "alignSelf: \(style.alignSelf), before: \(style.spacingBefore), after: \(style.spacingAfter), "
        + "position: \(style.layoutPosition), asc: \(style.ascender), desc: \(style.descender), grid: \(style.gridCell)]"
}

/// The leaves' frames after laying `spec` out in `range`, in depth-first order, and the root size.
func leafFrames(_ spec: any LayoutContainer, in range: SizeRange) -> (CGSize, [String]) {
    let layout = TestHost(spec: spec).measure(sizeRange: range)
    let frames = layout.sublayouts.map { sublayout -> String in
        let name = (sublayout.element as? TestNode)?.name ?? "?"
        return "\(name) \(sublayout.frame)"
    }
    return (layout.size, frames)
}

@Suite struct LayoutBuilderTests {
    // new: each fixture's builder tree is the hand-written spec tree (same spec types, same
    // configuration, same styles, same leaves in the same order).
    @Test(arguments: LayoutBuilderFixtures.all.map(\.name))
    func builderProducesTheHandWrittenTree(_ name: String) throws {
        let fixture = try #require(LayoutBuilderFixtures.all.first { $0.name == name })
        let handWritten = fixture.handWritten(LeafBag(sizes: fixture.sizes), fixture.constrainedSize)
        let built = fixture.builder(LeafBag(sizes: fixture.sizes), fixture.constrainedSize)
        #expect(specSignature(built) == specSignature(handWritten))
    }

    // new: each fixture's builder tree lays out exactly like the hand-written one.
    @Test(arguments: LayoutBuilderFixtures.all.map(\.name))
    func builderProducesTheHandWrittenLayout(_ name: String) throws {
        let fixture = try #require(LayoutBuilderFixtures.all.first { $0.name == name })
        ScreenScale.withValue(3) {
            let handWritten = leafFrames(
                fixture.handWritten(LeafBag(sizes: fixture.sizes), fixture.constrainedSize),
                in: fixture.constrainedSize
            )
            let built = leafFrames(
                fixture.builder(LeafBag(sizes: fixture.sizes), fixture.constrainedSize),
                in: fixture.constrainedSize
            )
            #expect(built.0 == handWritten.0)
            #expect(built.1 == handWritten.1)
            #expect(!built.1.isEmpty)
        }
    }

    // new: the builder reuses the very element objects it is given (no copies or proxies).
    @Test func childrenAreTheGivenElements() {
        let a = TestNode(.red, name: "a")
        let b = TestNode(.blue, name: "b")
        let stack = Row { a; b }
        #expect(stack.children.count == 2)
        #expect(stack.children[0] === a)
        #expect(stack.children[1] === b)
    }

    // new: control flow in a builder block.
    @Test func controlFlow() {
        let nodes = (0..<5).map { TestNode(.red, name: "n\($0)") }
        let optional: TestNode? = nil
        let present: TestNode? = nodes[4]
        let flag = false
        let stack = Column {
            nodes[0]
            if flag {
                nodes[1]
            } else {
                nodes[2]
            }
            if !flag {
                nodes[3]
            }
            optional
            present
            for node in nodes.prefix(2) {
                node
            }
            [nodes[0], nodes[1]]
            if let present {
                present
            }
        }
        let names = stack.children.map { ($0 as? TestNode)?.name ?? "?" }
        #expect(names == ["n0", "n2", "n3", "n4", "n0", "n1", "n0", "n1", "n4"])
    }

    // new: blocks of every length keep their order (the accumulated array grows past its initial capacity).
    @Test func longBlocks() {
        let n = (0..<12).map { TestNode(.red, name: "\($0)") }
        let stack = Row {
            n[0]; n[1]; n[2]; n[3]; n[4]; n[5]; n[6]; n[7]; n[8]; n[9]; n[10]; n[11]
        }
        #expect(stack.children.map { ($0 as! TestNode).name } == (0..<12).map(String.init))
        let empty = Row {}
        #expect(empty.children.isEmpty)
    }

    // new: the `(any LayoutContainer)?` result used by an annotated `layoutSpecThatFits`.
    @Test func layoutSpecResult() {
        @LayoutBuilder func spec(_ kind: Int, node: TestNode) -> (any LayoutContainer)? {
            switch kind {
            case 0: Row { node }
            case 1: node
            case 2: node; node
            default: []
            }
        }
        let node = TestNode(.red)
        #expect(spec(0, node: node) is StackLayout)
        #expect((spec(1, node: node) as? WrapperLayout)?.children.first === node)
        #expect((spec(2, node: node) as? WrapperLayout)?.children.count == 2)
        #expect(spec(3, node: node) == nil)
    }

    // new: a `LayoutBody` result and `LayoutBuilder.container(body:)`.
    @Test func layoutBodyResult() {
        let node = TestNode(.red)
        @LayoutBuilder func body() -> LayoutBody {
            node
        }
        #expect(body() === node)
        #expect((LayoutBuilder.container(body: node) as? WrapperLayout)?.children.first === node)
        let stack = Row { node }
        #expect(LayoutBuilder.container(body: stack) === stack)
    }

    // new: alignment and edge mappings.
    @Test func mappings() {
        #expect(Row(alignment: .top) {}.alignItems == .start)
        #expect(Row {}.alignItems == .center)
        #expect(Row(alignment: .firstBaseline) {}.alignItems == .baselineFirst)
        #expect(Column(alignment: .trailing) {}.alignItems == .end)
        #expect(Column(alignment: .stretch) {}.direction == .vertical)
        #expect(LayoutInsets(edges: .horizontal, length: 5) == LayoutInsets(top: 0, left: 5, bottom: 0, right: 5))
        #expect(LayoutInsets(edges: .all, length: 2) == LayoutInsets(all: 2))
        #expect(LayoutInsets(edges: [.top, .trailing], length: 3) == LayoutInsets(top: 3, left: 0, bottom: 0, right: 3))
        let node = TestNode(.red)
        #expect(node.aspectRatio(widthOverHeight: 2).ratio == 0.5)
        #expect(node.aspectRatio(size: CGSize(width: 4, height: 3)).ratio == 0.75)
        let flow = FlowRow(itemSpacing: 3, lineSpacing: 4) { node }
        #expect(flow.flexWrap == .wrap && flow.spacing == 3 && flow.lineSpacing == 4)
    }

    // new: style modifiers set the style and return the element itself.
    @Test func styleModifiers() {
        let node = TestNode(.red)
        let result = node
            .flex(grow: 2).flex(shrink: 0.5).flex(basis: Dimension(fraction: 0.5)).alignSelf(alignment: .end)
            .spacing(before: 1).spacing(after: 2).position(x: 3, y: 4)
            .frame(width: 10, height: Dimension(fraction: 0.5))
            .frame(minWidth: 5, maxHeight: 100)
        #expect(result === node)
        #expect(node.style.flexGrow == 2)
        #expect(node.style.flexShrink == 0.5)
        #expect(node.style.flexBasis == Dimension(fraction: 0.5))
        #expect(node.style.alignSelf == .end)
        #expect(node.style.spacingBefore == 1 && node.style.spacingAfter == 2)
        #expect(node.style.layoutPosition == CGPoint(x: 3, y: 4))
        #expect(node.style.width == Dimension(points: 10) && node.style.height == Dimension(fraction: 0.5))
        #expect(node.style.minWidth == Dimension(points: 5) && node.style.maxHeight == Dimension(points: 100))
        #expect(node.style.maxWidth == .auto)
        let resizable = TestNode(.blue).resizable()
        #expect(resizable.style.flexGrow == 1 && resizable.style.flexShrink == 1 && resizable.style
            .alignSelf == .stretch)
        let spacer = Space(length: 8)
        #expect(spacer.style.flexBasis == Dimension(points: 8) && spacer.style.flexGrow == 0)
        #expect(Space().style.flexGrow == 1)
        #expect(Row {}.debug(name: "bar").debugName == "bar")
    }

    // new: a flexible spacer pushes its siblings apart; a fixed spacer adds its length.
    @Test func spacers() {
        let a = TestNode(.red, size: CGSize(width: 20, height: 10), name: "a")
        let b = TestNode(.blue, size: CGSize(width: 30, height: 10), name: "b")
        let c = TestNode(.green, size: CGSize(width: 10, height: 10), name: "c")
        let spec = Row { a; Space(); b; Space(length: 5); c }
        let range = SizeRange(min: CGSize(width: 200, height: 0), max: CGSize(width: 200, height: 100))
        let frames = leafFrames(spec, in: range).1
        #expect(frames == [
            "a \(CGRect(x: 0, y: 0, width: 20, height: 10))",
            "b \(CGRect(x: 155, y: 0, width: 30, height: 10))",
            "c \(CGRect(x: 190, y: 0, width: 10, height: 10))",
        ])
    }

    // new: builders run off the main thread and concurrently (the layout specs are Sendable).
    @Test func concurrentUse() async {
        await withTaskGroup(of: Int.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    let bag = LeafBag(sizes: LayoutBuilderFixtures.feedCellSizes)
                    let spec = LayoutBuilderFixtures.feedCellBuilder(bag)
                    return spec.children.count
                }
            }
            for await count in group {
                #expect(count == 1)
            }
        }
    }
}
