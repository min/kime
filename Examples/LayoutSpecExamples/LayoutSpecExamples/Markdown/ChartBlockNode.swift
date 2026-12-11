import Kime
import UIKit

/// The node the document screen's `blockNodeProvider` returns for a ` ```chart ` code block: one bar
/// per `label value` line, laid out with layout specs. Created off the main thread.
final class ChartBlockNode: Node {
    nonisolated private let bars: [Node]
    nonisolated private let labels: [TextNode]
    nonisolated private let values: [CGFloat]

    nonisolated init(source: String) {
        let entries = source.split(separator: "\n").compactMap { line -> (String, CGFloat)? in
            let parts = line.split(separator: " ")
            guard parts.count == 2, let value = Double(parts[1]) else { return nil }
            return (String(parts[0]), CGFloat(value))
        }
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        values = entries.map(\.1)
        bars = entries.map { _ in
            let bar = Node()
            bar.backgroundColor = .systemTeal
            bar.cornerRadius = 4
            return bar
        }
        labels = entries.map { label, value in
            let text = TextNode()
            text.attributedText = AttributedText(string: "\(label)\n\(Int(value))", attributes: [
                .font: UIFont.preferredFont(forTextStyle: .caption1),
                .foregroundColor: UIColor.secondaryLabel,
                .paragraphStyle: centered,
            ])
            return text
        }
        super.init()
        managesSubnodes = true
        backgroundColor = .secondarySystemBackground
        cornerRadius = 10
        isAccessibilityElement = true
        accessibilityLabel = "Bar chart: " + entries.map { "\($0.0) \(Int($0.1))" }.joined(separator: ", ")
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        let maximum = max(values.max() ?? 1, 1)
        let columns: [any LayoutElement] = zip(zip(bars, labels), values).map { pair, value in
            let (bar, label) = pair
            bar.style.preferredSize = CGSize(width: 28, height: max(4, 96 * value / maximum))
            let column = StackLayout.vertical()
            column.spacing = 6
            column.justifyContent = .end
            column.alignItems = .center
            column.children = [bar, label]
            column.style.flexGrow = 1
            return column
        }
        let row = StackLayout.horizontal()
        row.alignItems = .end
        row.children = columns
        return InsetLayout(insets: LayoutInsets(top: 16, left: 12, bottom: 12, right: 12), child: row)
    }
}
