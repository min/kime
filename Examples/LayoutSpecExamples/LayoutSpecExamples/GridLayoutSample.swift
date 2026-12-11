import Kime
import UIKit

/// A swatch spans two columns while a badge overlays the first swatch.
final class GridLayoutSample: LayoutExampleNode {
    nonisolated let labelNodes: [TextNode]
    nonisolated let valueNodes: [TextNode]
    nonisolated let swatchNodes: [ImageNode]
    nonisolated let badgeNode = ImageNode()

    nonisolated private static let details = [
        ("Name", "Hannah Banana"),
        ("Location", "Sunset Beach, San Francisco, CA"),
        ("Joined", "2016"),
        ("Palette", "Ten colours in a four-column grid; the sixth spans two columns"),
    ]

    nonisolated private static let colors: [UIColor] = [
        .systemRed, .systemOrange, .systemYellow, .systemGreen, .systemMint,
        .systemTeal, .systemBlue, .systemIndigo, .systemPurple, .systemPink,
    ]

    /// The swatch that spans two columns.
    nonisolated static let wideSwatchIndex = 5

    nonisolated required init() {
        labelNodes = Self.details.map { label, _ in
            let node = TextNode()
            node.attributedText = .bold(label, fontSize: 14, color: .lightGray)
            node.lineLimit = 1
            return node
        }
        valueNodes = Self.details.map { _, value in
            let node = TextNode()
            node.attributedText = .bold(value, fontSize: 16, color: .darkBlue)
            return node
        }
        swatchNodes = Self.colors.map { color in
            let node = ImageNode()
            node.image = UIImage.resizableRoundedImage(cornerRadius: 8, cornerColor: .clear, fillColor: color)
            return node
        }
        super.init()
        badgeNode.image = UIImage.draw(size: CGSize(width: 18, height: 18), fillColor: .white) {
            UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: 18, height: 18))
        }
        badgeNode.style.preferredSize = CGSize(width: 18, height: 18)
    }

    nonisolated override class var title: String {
        "Grid layout"
    }

    nonisolated override class var descriptionTitle: String? {
        "Spans a swatch across two grid columns."
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        syntax == .builder ? gridLayoutBody(sizeRange) : gridLayoutSpec(sizeRange)
    }

    // MARK: Hand-written specs

    nonisolated func gridLayoutSpec(_ constrainedSize: SizeRange) -> any LayoutContainer {
        let details = GridLayout(
            columns: [.fixed(points: 90), .flexible()], rowSpacing: 10, columnSpacing: 12,
            alignment: LayoutAlignment(horizontal: .leading, vertical: .top),
            rows: zip(labelNodes, valueNodes).map { [$0, $1] }
        )

        var swatches: [any LayoutElement] = []
        for (index, swatch) in swatchNodes.enumerated() {
            let square = index == Self.wideSwatchIndex
                ? RatioLayout(ratio: 0.5, child: swatch) as any LayoutElement
                : RatioLayout(ratio: 1, child: swatch)
            if index == 0 {
                let badge = InsetLayout(insets: LayoutInsets(all: 6), child: badgeNode)
                swatches.append(LayersLayout(alignment: .topTrailing, children: [square, badge]))
            } else {
                if index == Self.wideSwatchIndex {
                    square.style.gridCell.columnSpan = 2
                }
                swatches.append(square)
            }
        }
        let palette = GridLayout(
            columns: [.flexible(), .flexible(), .flexible(), .flexible()], rowSpacing: 8, columnSpacing: 8,
            alignment: .stretch, children: swatches
        )

        let column = StackLayout(
            direction: .vertical,
            spacing: 24,
            alignItems: .stretch,
            children: [details, palette]
        )
        return InsetLayout(insets: LayoutInsets(all: 20), child: column)
    }

    // MARK: Layout builder

    @LayoutBuilder nonisolated func gridLayoutBody(_ constrainedSize: SizeRange) -> any LayoutContainer {
        Column(alignment: .stretch, spacing: 24) {
            GridLayout(
                columns: [.fixed(points: 90), .flexible()],
                rowSpacing: 10,
                columnSpacing: 12,
                alignment: .topLeading
            ) {
                for (label, value) in zip(labelNodes, valueNodes) {
                    CellRow { label; value }
                }
            }
            GridLayout(columnCount: 4, spacing: 8, alignment: .stretch) {
                for (index, swatch) in swatchNodes.enumerated() {
                    if index == 0 {
                        Layers(alignment: .topTrailing) {
                            swatch.ratio(heightOverWidth: 1)
                            badgeNode.padding(length: 6)
                        }
                    } else if index == Self.wideSwatchIndex {
                        swatch.ratio(heightOverWidth: 0.5).grid(columnSpan: 2)
                    } else {
                        swatch.ratio(heightOverWidth: 1)
                    }
                }
            }
        }
        .padding(length: 20)
    }
}
