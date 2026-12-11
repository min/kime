import Kime
import SwiftUI
import UIKit

private struct ConformanceFeedItem: Identifiable, Equatable, Sendable {
    let id: Int
    let title: String
}

private final class ConformanceFeedCell: CellNode {
    private let titleNode: TextNode

    nonisolated init(title: String) {
        titleNode = TextNode(text: title)
        super.init()
        managesSubnodes = true
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        Row {
            titleNode.flex(shrink: 1)
        }
        .padding(length: 12)
    }
}

/// Verifies `KimeView`, `KimeCollectionView`, `KimeMarkdownView`, `KimeCollectionLayout`,
/// `KimeSection`, `KimeScrollProxy`, and `KimeSizing` compile cleanly alongside SwiftUI and UIKit
/// with Swift 6 strict concurrency and no unsafe escapes.
struct KimeSwiftUIConformanceScreen: View {
    let title: String
    let markdown: String
    let isStreaming: Bool
    let existingNode: TextNode
    let snapshot: ListSnapshot<String, Int>

    @State private var selectedID: Int?
    @State private var scrollProxy = KimeScrollProxy<Int>()

    private var items: [ConformanceFeedItem] {
        [ConformanceFeedItem(id: 1, title: title)]
    }

    private var sections: [KimeSection<String, ConformanceFeedItem>] {
        [KimeSection("Featured", items: items)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            KimeView(
                value: title,
                sizing: .fillWidth,
                make: { TextNode(text: title) },
                update: { node, nextTitle in
                    node.attributedText = AttributedText(string: nextTitle)
                }
            )
            .hidesPlaceholders()

            KimeView(value: title, sizing: .fillWidth) { nextTitle in
                Row(spacing: 8) {
                    TextNode(text: nextTitle).flex(shrink: 1)
                    Space()
                }
                .padding(length: 12)
            }

            KimeView(existingNode, updateWithContext: { node, _ in
                node.lineLimit = 2
            })
            .kimeSizing(horizontal: .fill, vertical: .fit)
            .adjustsRangeMode(false)
            .displayTraits { traits in
                TraitCollection(uiTraitCollection: traits)
            }

            KimeMarkdownView(markdown, isStreaming: isStreaming)
                .onCopyCode { _, _ in }

            // CellNode overload with selection binding, scroll proxy, load more, and refreshable
            KimeCollectionView(
                items,
                layout: .list(spacing: 8),
                selection: $selectedID,
                scrollProxy: scrollProxy
            ) { item in
                ConformanceFeedCell(title: item.title)
            }
            .contentInsets(top: 8, bottom: 16)
            .pinsToEnd()
            .onSelect { item in
                scrollProxy.scrollTo(item.id, anchor: .top)
            }
            .onLoadMore {
                // Pagination
            }
            .refreshable {
                // Pull-to-refresh
            }

            // Inline @LayoutBuilder cells in a 2-column grid with declarative sections and headers
            KimeCollectionView(sections: sections, layout: .grid(columns: 2, spacing: 8)) { item in
                Row {
                    TextNode(text: item.title).flex(shrink: 1)
                }
                .padding(length: 12)
            }
            .sectionHeader { sectionTitle in
                Row {
                    TextNode(text: sectionTitle)
                }
                .padding(length: 8)
            }

            KimeCollectionView(snapshot: snapshot) { itemID in
                ConformanceFeedCell(title: "Item \(itemID)")
            }
        }
    }
}
