import Kime
import SwiftUI
import UIKit

// Compile-time check of Kime's naming rule: public names resolve unqualified alongside SwiftUI and
// UIKit. This file imports SwiftUI, UIKit and Kime and uses every builder container, alignment,
// track, helper, and collision-hardened engine type (`ComputedLayout`, `LayoutInsets`,
// `TraitCollection`, `DebugTip`, `KimeConfiguration`) unqualified; if any collided, the build gate
// would fail.

/// A SwiftUI view next to a Kime node in the same file, to make sure both vocabularies resolve.
struct LayoutNamesSwiftUIView: View {
    var body: some View {
        HStack {
            Text("SwiftUI")
            Spacer()
        }
    }
}

/// A node that uses every builder container and helper unqualified.
final class LayoutNamesNode: Node, HasLayoutBody {
    let title = TextNode(text: "Title")
    let subtitle = TextNode(text: "Subtitle")
    let icon = ImageNode(image: nil)
    let badge = ImageNode(image: nil)
    let cells: [TextNode] = (0..<6).map { TextNode(text: "\($0)") }

    nonisolated override init() {
        super.init()
        managesSubnodes = true
    }

    nonisolated var body: LayoutBody {
        let rowAlignment: RowAlignment = .firstBaseline
        let columnAlignment: ColumnAlignment = .leading
        let tracks: [GridTrack] = [.fixed(points: 40), .flexible(weight: 2), .fraction(value: 0.25)]
        let alignment = LayoutAlignment(horizontal: .center, vertical: .stretch)
        let edges: PaddingEdges = [.horizontal, .top]
        let options = GridCellOptions(alignment: .topLeading, columnSpan: 1)
        let span = options.columnSpan
        return Column(alignment: columnAlignment, spacing: 8, justify: .start) {
            Row(alignment: rowAlignment, spacing: 4) {
                title.flex(shrink: 1)
                Space()
                Space(length: 8)
                Space(minLength: 4)
                subtitle
            }
            Stack(direction: .horizontal, alignItems: .center) { icon }
            FlowRow(itemAlignment: .center, itemSpacing: 4, lineSpacing: 4) { for cell in cells.prefix(2) {
                cell
            } }
            FlowColumn(itemAlignment: .leading) { cells[2] }
            Layers { icon.frame(size: CGSize(width: 20, height: 20)) }
            Layers(alignment: .bottomTrailing) { badge }
            AbsoluteLayout(sizing: .sizeToFit) { cells[3].position(x: 0, y: 0) }
            GridLayout(columns: tracks, spacing: 4, alignment: alignment) {
                CellRow { cells[4].gridCell(alignment: .center) }
                cells[5].grid(columnSpan: span)
            }
            GridLayout(columnCount: 2) {}
        }
        .padding(edges: edges, length: 12)
        .frame(minWidth: 100)
        .resizable()
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        bodyContainer
    }
}

/// The builder and its result types, unqualified.
@LayoutBuilder func layoutNamesSpec(_ node: TextNode) -> (any LayoutContainer)? {
    node.aspectRatio(widthOverHeight: 2)
        .overlay { node.centered() }
        .background { node.aligned(horizontal: .end, vertical: .start) }
}

/// The spec classes behind the containers, unqualified.
func layoutNamesSpecs(_ node: TextNode) -> [any LayoutContainer] {
    let grid = GridLayout(columns: [.flexible()], rows: [[node]])
    let layers = LayersLayout(alignment: .center, children: [node])
    let row = CellRow { node }
    let component: GridLayoutBuilder.Component = GridLayoutBuilder.buildExpression(row)
    let body: LayoutBody = LayoutBuilder.container(body: node)
    return [
        grid,
        layers,
        GridLayout(columns: [.fixed(points: 10)], children: component.cells),
        LayoutBuilder.container(body: body),
    ]
}

/// Verifies collision-hardened engine types resolve unqualified alongside SwiftUI.
func engineNamesUnqualified(_ node: TextNode) -> (ComputedLayout, LayoutInsets, TraitCollection, KimeConfiguration) {
    let insets = LayoutInsets(all: 8)
    let sizeClass: TraitCollection.SizeClass = .regular
    let weight: TraitCollection.LegibilityWeight = .regular
    let category: TraitCollection.ContentSizeCategory = .unspecified
    var traits = TraitCollection()
    traits.horizontalSizeClass = sizeClass
    traits.legibilityWeight = weight
    traits.preferredContentSizeCategory = category
    let layout = ComputedLayout(element: node, size: .zero)
    let tip = DebugTip(kind: .enableLayerBacking, node: node, text: "Enable layer backing")
    _ = tip.kind
    return (layout, insets, traits, KimeConfiguration.default)
}
