import KimeData
import KimeDisplay
import KimeLayout
import KimeLists
import KimeNodes
import KimeSwiftUI
import KimeText
import KimeUITestSupport
import SwiftUI
import Testing
import UIKit

@Suite("KimeCollectionViewTests")
@MainActor struct KimeCollectionViewTests {
    @Test func refreshesNonEquatableItemsWithStableIDs() async throws {
        struct Item: Identifiable, Sendable {
            let id: Int
            let title: String
        }
        func feed(_ title: String) -> some View {
            KimeCollectionView([Item(id: 1, title: title)], animatingDifferences: false) { item in
                FeedItemCellNode(item: FeedItem(id: item.id, title: item.title))
            }
        }
        let controller = UIHostingController(rootView: feed("Before"))
        let window = host(controller)
        defer { tearDown(window) }
        window.layoutIfNeeded()
        let collection = try #require(findCollectionHostView(in: controller.view)?.hostedNode)
        for title in ["Before", "After"] {
            controller.rootView = feed(title)
            let updated = await waitUntil(timeout: 2) {
                window.layoutIfNeeded()
                collection.waitForUpdates()
                guard collection.itemCount(section: 0) == 1 else { return false }
                let cell = collection.node(indexPath: IndexPath(item: 0, section: 0)) as? FeedItemCellNode
                return cell?.title == title
            }
            #expect(updated)
        }
    }

    @Test func rendersSingleSectionIdentifiableItemsAndDiffsUpdates() async {
        let model = FeedModel(items: [
            FeedItem(id: 1, title: "First"),
            FeedItem(id: 2, title: "Second"),
        ])
        let hostingController = UIHostingController(rootView: FeedItemsScreen(model: model))
        let window = host(hostingController)
        defer { tearDown(window) }
        window.layoutIfNeeded()

        guard let hostView = findCollectionHostView(in: hostingController.view) else {
            Issue.record("Expected KimeHostView<CollectionNode> in hierarchy")
            return
        }
        let collectionNode = hostView.hostedNode

        let loadedInitial = await waitUntil(timeout: 2) {
            collectionNode.waitForUpdates()
            return collectionNode.itemCount(section: 0) == 2
        }
        #expect(loadedInitial)

        model.items = [
            FeedItem(id: 2, title: "Second"),
            FeedItem(id: 1, title: "First updated"),
            FeedItem(id: 3, title: "Third"),
        ]

        let appliedUpdate = await waitUntil(timeout: 2) {
            window.layoutIfNeeded()
            collectionNode.waitForUpdates()
            guard collectionNode.itemCount(section: 0) == 3,
                  let secondCell = collectionNode.node(indexPath: IndexPath(item: 1, section: 0)) as? FeedItemCellNode else { return false }
            return secondCell.title == "First updated"
        }
        #expect(appliedUpdate)
    }

    @Test func rendersInlineLayoutBuilderCellsWithoutCellNodeSubclass() async {
        let items = [
            FeedItem(id: 1, title: "Declarative row one"),
            FeedItem(id: 2, title: "Declarative row two"),
        ]
        let hostingController = UIHostingController(
            rootView: KimeCollectionView(items, layout: .list(spacing: 8), animatingDifferences: false) { item in
                Row(spacing: 8) {
                    TextNode(text: item.title, font: .systemFont(ofSize: 16)).flex(shrink: 1)
                }
                .padding(length: 12)
            }
        )
        let window = host(hostingController)
        defer { tearDown(window) }
        window.layoutIfNeeded()

        guard let hostView = findCollectionHostView(in: hostingController.view) else {
            Issue.record("Expected KimeHostView<CollectionNode> in hierarchy")
            return
        }
        let collectionNode = hostView.hostedNode

        let loaded = await waitUntil(timeout: 2) {
            collectionNode.waitForUpdates()
            guard collectionNode.itemCount(section: 0) == 2,
                  let firstCell = collectionNode.node(indexPath: IndexPath(item: 0, section: 0)) else { return false }
            return firstCell.measuredSize.height > 20
        }
        #expect(loaded)
    }

    @Test func rendersDeclarativeSectionsWithInlineHeaders() async {
        let sections = [
            KimeSection("Pinned", items: [FeedItem(id: 1, title: "Announcement")]),
            KimeSection("Recent", items: [FeedItem(id: 2, title: "Post A"), FeedItem(id: 3, title: "Post B")]),
        ]
        let hostingController = UIHostingController(
            rootView: KimeCollectionView(sections: sections, animatingDifferences: false) { item in
                FeedItemCellNode(item: item)
            }
            .sectionHeader { title in
                Row {
                    TextNode(text: title, font: .boldSystemFont(ofSize: 14))
                }
                .padding(length: 8)
            }
        )
        let window = host(hostingController)
        defer { tearDown(window) }
        window.layoutIfNeeded()

        guard let hostView = findCollectionHostView(in: hostingController.view) else {
            Issue.record("Expected KimeHostView<CollectionNode> in hierarchy")
            return
        }
        let collectionNode = hostView.hostedNode

        let loaded = await waitUntil(timeout: 2) {
            collectionNode.waitForUpdates()
            return collectionNode.sectionCount == 2
                && collectionNode.itemCount(section: 0) == 1
                && collectionNode.itemCount(section: 1) == 2
        }
        #expect(loaded)
        #expect(collectionNode.headerSizeRange != nil)
    }

    @Test func diffsDynamicSectionAddRemoveReorderAndCrossSectionItemMoves() async {
        let model = DynamicSectionsModel(sections: [
            KimeSection("Pinned", items: [FeedItem(id: 1, title: "Announcement")]),
            KimeSection("Recent", items: [FeedItem(id: 2, title: "Post A"), FeedItem(id: 3, title: "Post B")]),
        ])
        let hostingController = UIHostingController(rootView: DynamicSectionsScreen(model: model))
        let window = host(hostingController)
        defer { tearDown(window) }
        window.layoutIfNeeded()

        guard let hostView = findCollectionHostView(in: hostingController.view) else {
            Issue.record("Expected KimeHostView<CollectionNode> in hierarchy")
            return
        }
        let collectionNode = hostView.hostedNode

        let loadedInitial = await waitUntil(timeout: 2) {
            collectionNode.waitForUpdates()
            return collectionNode.sectionCount == 2
                && collectionNode.itemCount(section: 0) == 1
                && collectionNode.itemCount(section: 1) == 2
        }
        #expect(loadedInitial)

        // Mutate a section's items array in place (verifying `var items` + CoW invalidation).
        model.sections[0].items.append(FeedItem(id: 4, title: "Pinned 2"))
        let appendedInPlace = await waitUntil(timeout: 2) {
            window.layoutIfNeeded()
            collectionNode.waitForUpdates()
            return collectionNode.sectionCount == 2 && collectionNode.itemCount(section: 0) == 2
        }
        #expect(appendedInPlace)

        // Reorder sections, move item 2 across sections with an edited title, drop "Recent", and add "Archived".
        model.sections = [
            KimeSection("Archived", items: [FeedItem(id: 3, title: "Post B")]),
            KimeSection("Pinned", items: [
                FeedItem(id: 2, title: "Post A (pinned)"),
                FeedItem(id: 1, title: "Announcement"),
            ]),
        ]
        let reorderedAndMoved = await waitUntil(timeout: 2) {
            window.layoutIfNeeded()
            collectionNode.waitForUpdates()
            guard collectionNode.sectionCount == 2,
                  collectionNode.itemCount(section: 0) == 1,
                  collectionNode.itemCount(section: 1) == 2,
                  let movedCell = collectionNode.node(indexPath: IndexPath(item: 0, section: 1)) as? FeedItemCellNode else { return false }
            return movedCell.title == "Post A (pinned)"
        }
        #expect(reorderedAndMoved)

        // Clear all sections.
        model.sections = []
        let cleared = await waitUntil(timeout: 2) {
            window.layoutIfNeeded()
            collectionNode.waitForUpdates()
            return collectionNode.sectionCount == 0
        }
        #expect(cleared)
    }

    @Test func rendersMultiSectionSnapshot() async {
        var snapshot = ListSnapshot<String, Int>()
        snapshot.append(sections: ["pinned", "recent"])
        snapshot.append(items: [10], section: "pinned")
        snapshot.append(items: [20, 21, 22], section: "recent")

        let hostingController = UIHostingController(
            rootView: KimeCollectionView(snapshot: snapshot, animatingDifferences: false) { itemID in
                FeedItemCellNode(item: FeedItem(id: itemID, title: "Item \(itemID)"))
            }
        )
        let window = host(hostingController)
        defer { tearDown(window) }
        window.layoutIfNeeded()

        guard let hostView = findCollectionHostView(in: hostingController.view) else {
            Issue.record("Expected KimeHostView<CollectionNode> in hierarchy")
            return
        }
        let collectionNode = hostView.hostedNode

        let loaded = await waitUntil(timeout: 2) {
            collectionNode.waitForUpdates()
            return collectionNode.sectionCount == 2
                && collectionNode.itemCount(section: 0) == 1
                && collectionNode.itemCount(section: 1) == 3
        }
        #expect(loaded)
    }

    @Test func passesItemToOnSelectSyncsSelectionBindingAndAppliesModifiers() async {
        let model = SelectionFeedModel(items: [
            FeedItem(id: 101, title: "Alpha"),
            FeedItem(id: 202, title: "Beta"),
        ])
        var selectedTitles: [String] = []
        let proxy = KimeScrollProxy<Int>()

        let hostingController = UIHostingController(
            rootView: SelectionFeedScreen(
                model: model,
                scrollProxy: proxy,
                onSelect: { item in
                    selectedTitles.append(item.title)
                }
            )
        )
        let window = host(hostingController)
        defer { tearDown(window) }
        window.layoutIfNeeded()

        guard let hostView = findCollectionHostView(in: hostingController.view) else {
            Issue.record("Expected KimeHostView<CollectionNode> in hierarchy")
            return
        }
        let collectionNode = hostView.hostedNode

        let loaded = await waitUntil(timeout: 2) {
            collectionNode.waitForUpdates()
            return collectionNode.itemCount(section: 0) == 2
        }
        #expect(loaded)
        #expect(collectionNode.contentInset == UIEdgeInsets(top: 12, left: 8, bottom: 24, right: 8))
        #expect(collectionNode.pinsToEnd)
        #expect(collectionNode.maintainsVisibleContentPosition)
        #expect(collectionNode.leadingScreensForBatching == 3)

        collectionNode.onSelectItem?(IndexPath(item: 1, section: 0))
        #expect(selectedTitles == ["Beta"])
        #expect(model.selectedID == 202)

        // Programmatic scroll proxy calls should execute cleanly against the live collection.
        proxy.scrollTo(101, anchor: .top, animated: false)
        proxy.scrollToBottom(animated: false)
        proxy.scrollToTop(animated: false)
    }

    @Test func layoutPresetsConfigureHorizontalAndGridGeometry() {
        let horizontalController = UIHostingController(
            rootView: KimeCollectionView(
                [FeedItem(id: 1, title: "H")],
                layout: .horizontal(spacing: 16),
                animatingDifferences: false
            ) { item in
                FeedItemCellNode(item: item)
            }
        )
        let horizontalWindow = host(horizontalController)
        defer { tearDown(horizontalWindow) }
        horizontalWindow.layoutIfNeeded()

        let horizontalHost = findCollectionHostView(in: horizontalController.view)
        let horizontalFlow = horizontalHost?.hostedNode.collectionViewLayout as? UICollectionViewFlowLayout
        #expect(horizontalFlow?.scrollDirection == .horizontal)
        #expect(horizontalFlow?.minimumLineSpacing == 16)

        let gridController = UIHostingController(
            rootView: KimeCollectionView(
                [FeedItem(id: 1, title: "A"), FeedItem(id: 2, title: "B"), FeedItem(id: 3, title: "C")],
                layout: .grid(
                    columns: 3,
                    spacing: 10,
                    insets: EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
                ),
                animatingDifferences: false
            ) { item in
                FeedItemCellNode(item: item)
            }
            .frame(width: 340, height: 400)
        )
        let gridWindow = host(gridController)
        defer { tearDown(gridWindow) }
        gridWindow.layoutIfNeeded()

        guard let gridHost = findCollectionHostView(in: gridController.view) else {
            Issue.record("Expected grid KimeHostView<CollectionNode>")
            return
        }
        let gridNode = gridHost.hostedNode
        let range = gridNode.itemSizeRange?(IndexPath(item: 0, section: 0))
        // Available width: 340 - 20 insets - 20 inter-column spacing = 300 -> 100 pt per column
        #expect(range?.min.width == 100)
        #expect(range?.max.width == 100)
    }

    @Test func bridgesSwiftUIRefreshableAndScrollDisabledEnvironment() {
        let hostingController = UIHostingController(
            rootView: KimeCollectionView(
                [FeedItem(id: 1, title: "Row")],
                animatingDifferences: false
            ) { item in
                FeedItemCellNode(item: item)
            }
            .scrollDisabled(true)
            .refreshable {
                // Pull-to-refresh action
            }
        )
        let window = host(hostingController)
        defer { tearDown(window) }
        window.layoutIfNeeded()

        guard let hostView = findCollectionHostView(in: hostingController.view) else {
            Issue.record("Expected KimeHostView<CollectionNode>")
            return
        }
        let collectionView = hostView.hostedNode.collectionView
        #expect(!collectionView.isScrollEnabled)
        #if !os(tvOS)
            #expect(collectionView.refreshControl != nil)
        #endif
    }

    private func findCollectionHostView(in root: UIView) -> KimeHostView<CollectionNode>? {
        if let hostView = root as? KimeHostView<CollectionNode> {
            return hostView
        }
        for subview in root.subviews {
            if let found = findCollectionHostView(in: subview) {
                return found
            }
        }
        return nil
    }
}

private struct FeedItem: Identifiable, Equatable, Sendable {
    let id: Int
    let title: String
}

private final class FeedItemCellNode: CellNode {
    nonisolated let title: String
    private let titleNode: TextNode

    nonisolated init(item: FeedItem) {
        title = item.title
        titleNode = TextNode(text: item.title, font: .systemFont(ofSize: 16))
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

@Observable
@MainActor private final class FeedModel {
    var items: [FeedItem]

    init(items: [FeedItem]) {
        self.items = items
    }
}

private struct FeedItemsScreen: View {
    let model: FeedModel

    var body: some View {
        KimeCollectionView(model.items, animatingDifferences: false) { item in
            FeedItemCellNode(item: item)
        }
    }
}

@Observable
@MainActor private final class DynamicSectionsModel {
    var sections: [KimeSection<String, FeedItem>]

    init(sections: [KimeSection<String, FeedItem>]) {
        self.sections = sections
    }
}

private struct DynamicSectionsScreen: View {
    let model: DynamicSectionsModel

    var body: some View {
        KimeCollectionView(sections: model.sections, animatingDifferences: false) { item in
            FeedItemCellNode(item: item)
        }
    }
}

@Observable
@MainActor private final class SelectionFeedModel {
    var items: [FeedItem]
    var selectedID: Int?

    init(items: [FeedItem], selectedID: Int? = nil) {
        self.items = items
        self.selectedID = selectedID
    }
}

private struct SelectionFeedScreen: View {
    @Bindable var model: SelectionFeedModel
    let scrollProxy: KimeScrollProxy<Int>
    let onSelect: @MainActor (FeedItem) -> Void

    var body: some View {
        KimeCollectionView(
            model.items,
            selection: $model.selectedID,
            scrollProxy: scrollProxy,
            animatingDifferences: false
        ) { item in
            FeedItemCellNode(item: item)
        }
        .contentInsets(top: 12, leading: 8, bottom: 24, trailing: 8)
        .pinsToEnd()
        .maintainsVisibleContentPosition()
        .onLoadMore(threshold: 3) {
            // Pagination
        }
        .onSelect(onSelect)
    }
}
