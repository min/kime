import Foundation
import KimeData
import KimeDisplay
import KimeLayout
import KimeLists
import SwiftUI
import UIKit

/// A SwiftUI collection backed by Kime's `CollectionNode` and `CollectionDiffableDataSource`.
///
/// Cells are constructed, measured, and rendered asynchronously off the main thread ahead of the
/// visible viewport. Supports inline `@LayoutBuilder` cells, custom `CellNode` subclasses,
/// declarative sections, `ListSnapshot`, selection bindings, `.refreshable`, `.scrollDisabled`,
/// layout presets (`.list`, `.horizontal`, `.grid`), and `KimeScrollProxy`.
public struct KimeCollectionView<
    SectionID: Hashable & Sendable,
    ItemID: Hashable & Sendable,
    Element: Sendable
>: View {
    public typealias CellProvider = CollectionDiffableDataSource<SectionID, ItemID>.CellProvider
    public typealias SupplementaryProvider = CollectionDiffableDataSource<SectionID, ItemID>.SupplementaryProvider

    @Environment(\.refresh) private var refreshAction
    @Environment(\.isScrollEnabled) private var isScrollEnabled
    @Environment(\.layoutDirection) private var layoutDirection

    private let source: KimeCollectionSource<SectionID, ItemID, Element>
    private let collectionLayout: KimeCollectionLayout
    private var selectionBinding: KimeCollectionSelection<ItemID>
    private let scrollProxy: KimeScrollProxy<ItemID>?
    private let animatingDifferences: Bool
    private let cellProvider: CellProvider

    private var sizingPolicy: KimeSizing = .fill
    private var hidesPlaceholdersEnabled = false
    private var adjustsRangeModeEnabled = true
    private var contentInsetsValue: EdgeInsets?
    private var allowsSelectionValue: Bool?
    private var alwaysBounceVerticalValue: Bool?
    private var alwaysBounceHorizontalValue: Bool?
    private var showsVerticalScrollIndicatorValue: Bool?
    private var showsHorizontalScrollIndicatorValue: Bool?
    private var invertedValue: Bool?
    private var pinsToEndValue: Bool?
    private var maintainsVisibleContentPositionValue: Bool?
    private var leadingScreensForBatchingValue: CGFloat?
    private var itemSizeRangeProvider: (@MainActor (IndexPath) -> SizeRange?)?
    private var headerSizeRangeProvider: (@MainActor (Int) -> SizeRange?)?
    private var footerSizeRangeProvider: (@MainActor (Int) -> SizeRange?)?
    private var sectionHeaderBuilder: (@Sendable (SectionID) -> CellNode)?
    private var sectionFooterBuilder: (@Sendable (SectionID) -> CellNode)?
    private var supplementaryKinds: [String] = []
    private var supplementaryProvider: SupplementaryProvider?
    private var supplementaryElementKindsProvider: (@MainActor (CollectionNode, Int, SectionID) -> [String])?
    private var selectHandler: (@MainActor (Element) -> Void)?
    private var deselectHandler: (@MainActor (Element) -> Void)?
    private var shouldFetchBatchHandler: (@MainActor () -> Bool)?
    private var fetchBatchHandler: (@MainActor (BatchContext) async throws -> Bool)?
    private var scrollHandler: (@MainActor (UIScrollView) -> Void)?
    private var willDisplayHandler: (@MainActor (CellNode) -> Void)?
    private var didEndDisplayingHandler: (@MainActor (CellNode) -> Void)?
    private var configureHandler: (@MainActor (CollectionNode) -> Void)?

    // MARK: - Snapshot initializers

    /// Creates a multi-section collection driven by a `ListSnapshot`, returning a `CellNode` per item.
    public init(
        snapshot: ListSnapshot<SectionID, ItemID>,
        layout: KimeCollectionLayout = .list(),
        selection: Binding<ItemID?>? = nil,
        scrollProxy: KimeScrollProxy<ItemID>? = nil,
        animatingDifferences: Bool = true,
        cell: @escaping @Sendable (ItemID) -> CellNode
    ) where Element == ItemID {
        source = .snapshot(snapshot)
        collectionLayout = layout
        selectionBinding = selection.map(KimeCollectionSelection.single) ?? .none
        self.scrollProxy = scrollProxy
        self.animatingDifferences = animatingDifferences
        cellProvider = { _, _, itemID in
            { cell(itemID) }
        }
    }

    /// Creates a multi-section collection driven by a `ListSnapshot`, composing each cell inline with `@LayoutBuilder`.
    @_disfavoredOverload public init(
        snapshot: ListSnapshot<SectionID, ItemID>,
        layout: KimeCollectionLayout = .list(),
        selection: Binding<ItemID?>? = nil,
        scrollProxy: KimeScrollProxy<ItemID>? = nil,
        animatingDifferences: Bool = true,
        @LayoutBuilder cell: @escaping @Sendable (ItemID) -> any LayoutContainer
    ) where Element == ItemID {
        self.init(
            snapshot: snapshot,
            layout: layout,
            selection: selection,
            scrollProxy: scrollProxy,
            animatingDifferences: animatingDifferences,
            cell: { itemID in
                InlineLayoutCellNode { _, _ in cell(itemID) }
            }
        )
    }

    /// Creates a multi-section collection driven by a `ListSnapshot` with multi-selection binding.
    public init(
        snapshot: ListSnapshot<SectionID, ItemID>,
        layout: KimeCollectionLayout = .list(),
        selection: Binding<Set<ItemID>>,
        scrollProxy: KimeScrollProxy<ItemID>? = nil,
        animatingDifferences: Bool = true,
        cell: @escaping @Sendable (ItemID) -> CellNode
    ) where Element == ItemID {
        self.init(
            snapshot: snapshot, layout: layout, scrollProxy: scrollProxy,
            animatingDifferences: animatingDifferences, cell: cell
        )
        selectionBinding = .multiple(selection)
    }

    /// Creates a multi-section collection driven by a `ListSnapshot` with a `@MainActor` cell factory provider.
    public init(
        snapshot: ListSnapshot<SectionID, ItemID>,
        layout: KimeCollectionLayout = .list(),
        selection: Binding<ItemID?>? = nil,
        scrollProxy: KimeScrollProxy<ItemID>? = nil,
        animatingDifferences: Bool = true,
        cellFactory: @escaping CellProvider
    ) where Element == ItemID {
        source = .snapshot(snapshot)
        collectionLayout = layout
        selectionBinding = selection.map(KimeCollectionSelection.single) ?? .none
        self.scrollProxy = scrollProxy
        self.animatingDifferences = animatingDifferences
        cellProvider = cellFactory
    }

    // MARK: - Declarative sections initializers

    /// Creates a multi-section collection from declarative `KimeSection` values, returning a `CellNode` per item.
    public init(
        sections: [KimeSection<SectionID, Element>],
        layout: KimeCollectionLayout = .list(),
        selection: Binding<ItemID?>? = nil,
        scrollProxy: KimeScrollProxy<ItemID>? = nil,
        animatingDifferences: Bool = true,
        content: @escaping @Sendable (Element) -> CellNode
    ) where Element: Identifiable, Element.ID == ItemID {
        let input = KimeTypedSectionsInput(sections: sections, buildCell: content)
        self.init(
            source: .sections(input),
            layout: layout,
            selection: selection.map(KimeCollectionSelection.single) ?? .none,
            scrollProxy: scrollProxy,
            animatingDifferences: animatingDifferences
        )
    }

    /// Creates a multi-section collection from declarative `KimeSection` values using inline `@LayoutBuilder` cells.
    @_disfavoredOverload public init(
        sections: [KimeSection<SectionID, Element>],
        layout: KimeCollectionLayout = .list(),
        selection: Binding<ItemID?>? = nil,
        scrollProxy: KimeScrollProxy<ItemID>? = nil,
        animatingDifferences: Bool = true,
        @LayoutBuilder content: @escaping @Sendable (Element) -> any LayoutContainer
    ) where Element: Identifiable, Element.ID == ItemID {
        self.init(
            sections: sections,
            layout: layout,
            selection: selection,
            scrollProxy: scrollProxy,
            animatingDifferences: animatingDifferences,
            content: { item in
                InlineLayoutCellNode { _, _ in content(item) }
            }
        )
    }

    /// Creates a multi-section collection from declarative `KimeSection` values with multi-selection binding.
    public init(
        sections: [KimeSection<SectionID, Element>],
        layout: KimeCollectionLayout = .list(),
        selection: Binding<Set<ItemID>>,
        scrollProxy: KimeScrollProxy<ItemID>? = nil,
        animatingDifferences: Bool = true,
        content: @escaping @Sendable (Element) -> CellNode
    ) where Element: Identifiable, Element.ID == ItemID {
        self.init(
            sections: sections, layout: layout, scrollProxy: scrollProxy,
            animatingDifferences: animatingDifferences, content: content
        )
        selectionBinding = .multiple(selection)
    }

    /// Creates a multi-section collection with multi-selection binding and inline `@LayoutBuilder` cells.
    @_disfavoredOverload public init(
        sections: [KimeSection<SectionID, Element>],
        layout: KimeCollectionLayout = .list(),
        selection: Binding<Set<ItemID>>,
        scrollProxy: KimeScrollProxy<ItemID>? = nil,
        animatingDifferences: Bool = true,
        @LayoutBuilder content: @escaping @Sendable (Element) -> any LayoutContainer
    ) where Element: Identifiable, Element.ID == ItemID {
        self.init(
            sections: sections, layout: layout, scrollProxy: scrollProxy,
            animatingDifferences: animatingDifferences, content: content
        )
        selectionBinding = .multiple(selection)
    }

    private init(
        source: KimeCollectionSource<SectionID, ItemID, Element>,
        layout: KimeCollectionLayout,
        selection: KimeCollectionSelection<ItemID>,
        scrollProxy: KimeScrollProxy<ItemID>?,
        animatingDifferences: Bool
    ) {
        self.source = source
        collectionLayout = layout
        selectionBinding = selection
        self.scrollProxy = scrollProxy
        self.animatingDifferences = animatingDifferences
        cellProvider = { _, _, _ in
            preconditionFailure("Typed KimeCollectionView uses its coordinator item table")
        }
    }

    public var body: some View {
        KimeCollectionRepresentable(
            source: source,
            collectionLayout: collectionLayout,
            selectionBinding: selectionBinding,
            scrollProxy: scrollProxy,
            animatingDifferences: animatingDifferences,
            cellProvider: cellProvider,
            refreshAction: refreshAction,
            isScrollEnabled: isScrollEnabled,
            layoutDirection: layoutDirection,
            sizing: sizingPolicy,
            hidesPlaceholders: hidesPlaceholdersEnabled,
            adjustsRangeMode: adjustsRangeModeEnabled,
            contentInsets: contentInsetsValue,
            allowsSelection: allowsSelectionValue,
            alwaysBounceVertical: alwaysBounceVerticalValue,
            alwaysBounceHorizontal: alwaysBounceHorizontalValue,
            showsVerticalScrollIndicator: showsVerticalScrollIndicatorValue,
            showsHorizontalScrollIndicator: showsHorizontalScrollIndicatorValue,
            inverted: invertedValue,
            pinsToEnd: pinsToEndValue,
            maintainsVisibleContentPosition: maintainsVisibleContentPositionValue,
            leadingScreensForBatching: leadingScreensForBatchingValue,
            itemSizeRange: itemSizeRangeProvider,
            headerSizeRange: headerSizeRangeProvider,
            footerSizeRange: footerSizeRangeProvider,
            sectionHeaderBuilder: sectionHeaderBuilder,
            sectionFooterBuilder: sectionFooterBuilder,
            supplementaryKinds: supplementaryKinds,
            supplementaryProvider: supplementaryProvider,
            supplementaryElementKindsProvider: supplementaryElementKindsProvider,
            onSelect: selectHandler,
            onDeselect: deselectHandler,
            shouldFetchBatch: shouldFetchBatchHandler,
            onFetchBatch: fetchBatchHandler,
            onScroll: scrollHandler,
            onWillDisplay: willDisplayHandler,
            onDidEndDisplaying: didEndDisplayingHandler,
            configure: configureHandler
        )
    }

    // MARK: - SwiftUI modifiers

    /// Bind one selected identifier independently of how the cells were constructed.
    public func selection(_ selection: Binding<ItemID?>) -> Self {
        var copy = self
        copy.selectionBinding = .single(selection)
        return copy
    }

    /// Bind a set of selected identifiers, including for inline snapshot cells.
    public func selection(_ selection: Binding<Set<ItemID>>) -> Self {
        var copy = self
        copy.selectionBinding = .multiple(selection)
        return copy
    }

    /// Sets how SwiftUI proposals map to `SizeRange` constraints. Defaults to `.fill`.
    public func kimeSizing(_ sizing: KimeSizing) -> Self {
        var copy = self
        copy.sizingPolicy = sizing
        return copy
    }

    /// Sets the collection's content insets using RTL-aware SwiftUI `EdgeInsets`.
    public func contentInsets(_ insets: EdgeInsets) -> Self {
        var copy = self
        copy.contentInsetsValue = insets
        return copy
    }

    /// Sets individual content inset edges.
    public func contentInsets(
        top: CGFloat = 0,
        leading: CGFloat = 0,
        bottom: CGFloat = 0,
        trailing: CGFloat = 0
    ) -> Self {
        contentInsets(EdgeInsets(top: top, leading: leading, bottom: bottom, trailing: trailing))
    }

    /// Controls visibility of vertical and horizontal scroll indicators.
    public func scrollIndicators(vertical: Bool = true, horizontal: Bool = true) -> Self {
        var copy = self
        copy.showsVerticalScrollIndicatorValue = vertical
        copy.showsHorizontalScrollIndicatorValue = horizontal
        return copy
    }

    /// Controls whether items can be selected.
    public func allowsSelection(_ enabled: Bool) -> Self {
        var copy = self
        copy.allowsSelectionValue = enabled
        return copy
    }

    /// Controls rubber-band bouncing along each axis.
    public func alwaysBounce(vertical: Bool? = nil, horizontal: Bool? = nil) -> Self {
        var copy = self
        if let vertical { copy.alwaysBounceVerticalValue = vertical }
        if let horizontal { copy.alwaysBounceHorizontalValue = horizontal }
        return copy
    }

    /// Flips the collection vertically for bottom-up feeds such as chat timelines.
    public func inverted(_ enabled: Bool = true) -> Self {
        var copy = self
        copy.invertedValue = enabled
        return copy
    }

    /// Keeps the list pinned to the end while the reader is at the end (e.g. streaming chat).
    public func pinsToEnd(_ enabled: Bool = true) -> Self {
        var copy = self
        copy.pinsToEndValue = enabled
        return copy
    }

    /// Keeps the first visible item anchored when items above it change size or are inserted.
    public func maintainsVisibleContentPosition(_ enabled: Bool = true) -> Self {
        var copy = self
        copy.maintainsVisibleContentPositionValue = enabled
        return copy
    }

    /// Supplies a `CellNode` header for each section.
    public func sectionHeader(_ content: @escaping @Sendable (SectionID) -> CellNode) -> Self {
        var copy = self
        copy.sectionHeaderBuilder = content
        return copy
    }

    /// Supplies an inline `@LayoutBuilder` header for each section.
    @_disfavoredOverload public func sectionHeader(
        @LayoutBuilder _ content: @escaping @Sendable (SectionID) -> any LayoutContainer
    ) -> Self {
        sectionHeader { sectionID in
            InlineLayoutCellNode { _, _ in content(sectionID) }
        }
    }

    /// Supplies a `CellNode` footer for each section.
    public func sectionFooter(_ content: @escaping @Sendable (SectionID) -> CellNode) -> Self {
        var copy = self
        copy.sectionFooterBuilder = content
        return copy
    }

    /// Supplies an inline `@LayoutBuilder` footer for each section.
    @_disfavoredOverload public func sectionFooter(
        @LayoutBuilder _ content: @escaping @Sendable (SectionID) -> any LayoutContainer
    ) -> Self {
        sectionFooter { sectionID in
            InlineLayoutCellNode { _, _ in content(sectionID) }
        }
    }

    /// Registers custom supplementary element kinds and supplies their cell factories.
    public func supplementary(
        kinds: [String],
        sectionKinds: (@MainActor (CollectionNode, Int, SectionID) -> [String])? = nil,
        provider: SupplementaryProvider?
    ) -> Self {
        var copy = self
        copy.supplementaryKinds = kinds
        copy.supplementaryElementKindsProvider = sectionKinds
        copy.supplementaryProvider = provider
        return copy
    }

    /// Handles item selection with the selected item (or `ItemID` for `ListSnapshot`-driven collections).
    public func onSelect(_ action: (@MainActor (Element) -> Void)?) -> Self {
        var copy = self
        copy.selectHandler = action
        return copy
    }

    /// Handles item deselection with the deselected item (or `ItemID` for `ListSnapshot`-driven collections).
    public func onDeselect(_ action: (@MainActor (Element) -> Void)?) -> Self {
        var copy = self
        copy.deselectHandler = action
        return copy
    }

    /// Triggers async pagination when scrolling within `threshold` screens of the end.
    public func onLoadMore(
        threshold: CGFloat = 2,
        _ action: (@MainActor () async throws -> Void)?
    ) -> Self {
        var copy = self
        copy.leadingScreensForBatchingValue = threshold
        if let action {
            copy.fetchBatchHandler = { _ in
                try await action()
                return true
            }
        } else {
            copy.fetchBatchHandler = nil
        }
        return copy
    }

    /// Controls whether batch fetching may begin when scrolling near the end.
    public func shouldFetchBatch(_ condition: (@MainActor () -> Bool)?) -> Self {
        var copy = self
        copy.shouldFetchBatchHandler = condition
        return copy
    }

    /// Low-level pagination hook receiving Kime's `BatchContext` directly.
    public func onFetchBatch(_ action: (@MainActor (BatchContext) async throws -> Bool)?) -> Self {
        var copy = self
        copy.fetchBatchHandler = action
        return copy
    }

    /// Sets how many screens ahead of the end batch fetching triggers.
    public func leadingScreensForBatching(_ screens: CGFloat) -> Self {
        var copy = self
        copy.leadingScreensForBatchingValue = screens
        return copy
    }

    /// Overrides the `SizeRange` used to measure individual items.
    public func itemSizeRange(_ provider: (@MainActor (IndexPath) -> SizeRange?)?) -> Self {
        var copy = self
        copy.itemSizeRangeProvider = provider
        return copy
    }

    /// Overrides the `SizeRange` used to measure section headers.
    public func headerSizeRange(_ provider: (@MainActor (Int) -> SizeRange?)?) -> Self {
        var copy = self
        copy.headerSizeRangeProvider = provider
        return copy
    }

    /// Overrides the `SizeRange` used to measure section footers.
    public func footerSizeRange(_ provider: (@MainActor (Int) -> SizeRange?)?) -> Self {
        var copy = self
        copy.footerSizeRangeProvider = provider
        return copy
    }

    /// Invoked as the underlying collection scroll view scrolls.
    public func onScroll(_ action: (@MainActor (UIScrollView) -> Void)?) -> Self {
        var copy = self
        copy.scrollHandler = action
        return copy
    }

    /// Invoked right before a cell node enters the visible viewport.
    public func onWillDisplay(_ action: (@MainActor (CellNode) -> Void)?) -> Self {
        var copy = self
        copy.willDisplayHandler = action
        return copy
    }

    /// Invoked after a cell node leaves the visible viewport.
    public func onDidEndDisplaying(_ action: (@MainActor (CellNode) -> Void)?) -> Self {
        var copy = self
        copy.didEndDisplayingHandler = action
        return copy
    }

    /// When enabled, blocks the first layout after entering a window until display completes.
    public func hidesPlaceholders(_ enabled: Bool = true) -> Self {
        var copy = self
        copy.hidesPlaceholdersEnabled = enabled
        return copy
    }

    /// Controls whether entering and leaving a window updates the collection node's range mode.
    public func adjustsRangeMode(_ enabled: Bool = true) -> Self {
        var copy = self
        copy.adjustsRangeModeEnabled = enabled
        return copy
    }

    /// Escape hatch to customize the underlying `CollectionNode` directly.
    public func configure(_ handler: (@MainActor (CollectionNode) -> Void)?) -> Self {
        var copy = self
        copy.configureHandler = handler
        return copy
    }
}

public extension KimeCollectionView where SectionID == Int, Element: Identifiable, Element.ID == ItemID {
    /// Creates a single-section collection from an array of identifiable items, returning a `CellNode` per item.
    init(
        _ items: [Element],
        layout: KimeCollectionLayout = .list(),
        selection: Binding<ItemID?>? = nil,
        scrollProxy: KimeScrollProxy<ItemID>? = nil,
        animatingDifferences: Bool = true,
        content: @escaping @Sendable (Element) -> CellNode
    ) {
        let input = KimeTypedItemsInput(items: items, buildCell: content)
        self.init(
            source: .singleSection(input),
            layout: layout,
            selection: selection.map(KimeCollectionSelection.single) ?? .none,
            scrollProxy: scrollProxy,
            animatingDifferences: animatingDifferences
        )
    }

    /// Creates a single-section collection from an array of identifiable items using inline `@LayoutBuilder` cells.
    @_disfavoredOverload init(
        _ items: [Element],
        layout: KimeCollectionLayout = .list(),
        selection: Binding<ItemID?>? = nil,
        scrollProxy: KimeScrollProxy<ItemID>? = nil,
        animatingDifferences: Bool = true,
        @LayoutBuilder content: @escaping @Sendable (Element) -> any LayoutContainer
    ) {
        self.init(
            items,
            layout: layout,
            selection: selection,
            scrollProxy: scrollProxy,
            animatingDifferences: animatingDifferences,
            content: { item in
                InlineLayoutCellNode { _, _ in content(item) }
            }
        )
    }

    /// Creates a single-section collection with a multi-selection binding, returning a `CellNode` per item.
    init(
        _ items: [Element],
        layout: KimeCollectionLayout = .list(),
        selection: Binding<Set<ItemID>>,
        scrollProxy: KimeScrollProxy<ItemID>? = nil,
        animatingDifferences: Bool = true,
        content: @escaping @Sendable (Element) -> CellNode
    ) {
        self.init(
            items, layout: layout, scrollProxy: scrollProxy,
            animatingDifferences: animatingDifferences, content: content
        )
        selectionBinding = .multiple(selection)
    }

    /// Creates a single-section collection with a multi-selection binding and inline `@LayoutBuilder` cells.
    @_disfavoredOverload init(
        _ items: [Element],
        layout: KimeCollectionLayout = .list(),
        selection: Binding<Set<ItemID>>,
        scrollProxy: KimeScrollProxy<ItemID>? = nil,
        animatingDifferences: Bool = true,
        @LayoutBuilder content: @escaping @Sendable (Element) -> any LayoutContainer
    ) {
        self.init(
            items, layout: layout, scrollProxy: scrollProxy,
            animatingDifferences: animatingDifferences, content: content
        )
        selectionBinding = .multiple(selection)
    }
}

// MARK: - Inline layout cell wrapper

/// Lightweight `CellNode` hosting a regenerated `@LayoutBuilder` container off the main thread.
private final class InlineLayoutCellNode: CellNode {
    nonisolated init(layout: @escaping @Sendable (Node, SizeRange) -> any LayoutContainer) {
        super.init()
        managesSubnodes = true
        layoutProvider = layout
    }
}

// MARK: - Selection & data sources

private enum KimeCollectionSelection<ItemID: Hashable & Sendable> {
    case none
    case single(Binding<ItemID?>)
    case multiple(Binding<Set<ItemID>>)

    var allowsMultipleSelection: Bool {
        if case .multiple = self { return true }
        return false
    }

    var currentIDs: Set<ItemID> {
        switch self {
        case .none:
            []
        case .single(let binding):
            binding.wrappedValue.map { [$0] } ?? []
        case .multiple(let binding):
            binding.wrappedValue
        }
    }

    func recordSelection(of itemID: ItemID) {
        switch self {
        case .none:
            break
        case .single(let binding):
            if binding.wrappedValue != itemID {
                binding.wrappedValue = itemID
            }
        case .multiple(let binding):
            if !binding.wrappedValue.contains(itemID) {
                binding.wrappedValue.insert(itemID)
            }
        }
    }

    func recordDeselection(of itemID: ItemID) {
        switch self {
        case .none:
            break
        case .single(let binding):
            if binding.wrappedValue == itemID {
                binding.wrappedValue = nil
            }
        case .multiple(let binding):
            if binding.wrappedValue.contains(itemID) {
                binding.wrappedValue.remove(itemID)
            }
        }
    }
}

private struct KimeCollectionDiff<SectionID: Hashable & Sendable, ItemID: Hashable & Sendable, Element: Sendable> {
    let sectionIDs: [SectionID]
    let itemIDsBySection: [[ItemID]]
    let itemsByID: [ItemID: Element]
    let changedIDs: [ItemID]
    let structureChanged: Bool
}

private protocol KimeTypedDataInput<SectionID, ItemID, Element> {
    associatedtype SectionID: Hashable & Sendable
    associatedtype ItemID: Hashable & Sendable
    associatedtype Element: Sendable

    var buildCell: @Sendable (Element) -> CellNode { get }

    func isUnchanged(comparedTo previous: any KimeTypedDataInput<SectionID, ItemID, Element>) -> Bool

    func diff(
        previousItemsByID: [ItemID: Element],
        previousSectionIDs: [SectionID],
        previousItemIDsBySection: [[ItemID]]
    ) -> KimeCollectionDiff<SectionID, ItemID, Element>
}

private struct KimeTypedItemsInput<Element: Identifiable & Sendable>: KimeTypedDataInput
    where Element.ID: Sendable {
    typealias SectionID = Int
    typealias ItemID = Element.ID

    let items: [Element]
    let buildCell: @Sendable (Element) -> CellNode

    func isUnchanged(comparedTo previous: any KimeTypedDataInput<Int, Element.ID, Element>) -> Bool {
        guard let previous = previous as? Self else { return false }
        let sameBuffer = items.withUnsafeBufferPointer { lhs in
            previous.items.withUnsafeBufferPointer { rhs in
                lhs.count == rhs.count && lhs.baseAddress == rhs.baseAddress
            }
        }
        if sameBuffer {
            return true
        }
        if items.count != previous.items.count {
            return false
        }
        return arrayValuesAreEqual(items, previous.items)
    }

    func diff(
        previousItemsByID: [Element.ID: Element],
        previousSectionIDs: [Int],
        previousItemIDsBySection: [[Element.ID]]
    ) -> KimeCollectionDiff<Int, Element.ID, Element> {
        var orderedIDs: [Element.ID] = []
        orderedIDs.reserveCapacity(items.count)
        var nextItemsByID: [Element.ID: Element] = [:]
        nextItemsByID.reserveCapacity(items.count)
        var changedIDs: [Element.ID] = []

        for item in items where nextItemsByID[item.id] == nil {
            orderedIDs.append(item.id)
            nextItemsByID[item.id] = item
            if let previousValue = previousItemsByID[item.id], !sendableValuesAreEqual(previousValue, item) {
                changedIDs.append(item.id)
            }
        }

        let sectionIDs = [0]
        let itemIDsBySection = [orderedIDs]
        return KimeCollectionDiff(
            sectionIDs: sectionIDs,
            itemIDsBySection: itemIDsBySection,
            itemsByID: nextItemsByID,
            changedIDs: changedIDs,
            structureChanged: previousSectionIDs != sectionIDs || previousItemIDsBySection != itemIDsBySection
        )
    }
}

private struct KimeTypedSectionsInput<
    SectionID: Hashable & Sendable,
    Element: Identifiable & Sendable
>: KimeTypedDataInput where Element.ID: Sendable {
    typealias ItemID = Element.ID

    let sections: [KimeSection<SectionID, Element>]
    let buildCell: @Sendable (Element) -> CellNode

    func isUnchanged(comparedTo previous: any KimeTypedDataInput<SectionID, Element.ID, Element>) -> Bool {
        guard let previous = previous as? Self else { return false }
        let sameBuffer = sections.withUnsafeBufferPointer { lhs in
            previous.sections.withUnsafeBufferPointer { rhs in
                lhs.count == rhs.count && lhs.baseAddress == rhs.baseAddress
            }
        }
        if sameBuffer {
            return true
        }
        if sections.count != previous.sections.count {
            return false
        }
        return arrayValuesAreEqual(sections, previous.sections)
    }

    func diff(
        previousItemsByID: [Element.ID: Element],
        previousSectionIDs: [SectionID],
        previousItemIDsBySection: [[Element.ID]]
    ) -> KimeCollectionDiff<SectionID, Element.ID, Element> {
        var sectionIDs: [SectionID] = []
        sectionIDs.reserveCapacity(sections.count)
        var seenSections: Set<SectionID> = []
        var itemIDsBySection: [[Element.ID]] = []
        itemIDsBySection.reserveCapacity(sections.count)
        var nextItemsByID: [Element.ID: Element] = [:]
        var changedIDs: [Element.ID] = []

        for section in sections where seenSections.insert(section.id).inserted {
            sectionIDs.append(section.id)
            var sectionItemIDs: [Element.ID] = []
            sectionItemIDs.reserveCapacity(section.items.count)
            for item in section.items where nextItemsByID[item.id] == nil {
                sectionItemIDs.append(item.id)
                nextItemsByID[item.id] = item
                if let previousValue = previousItemsByID[item.id], !sendableValuesAreEqual(previousValue, item) {
                    changedIDs.append(item.id)
                }
            }
            itemIDsBySection.append(sectionItemIDs)
        }

        return KimeCollectionDiff(
            sectionIDs: sectionIDs,
            itemIDsBySection: itemIDsBySection,
            itemsByID: nextItemsByID,
            changedIDs: changedIDs,
            structureChanged: previousSectionIDs != sectionIDs || previousItemIDsBySection != itemIDsBySection
        )
    }
}

private enum KimeCollectionSource<
    SectionID: Hashable & Sendable,
    ItemID: Hashable & Sendable,
    Element: Sendable
> {
    case snapshot(ListSnapshot<SectionID, ItemID>)
    case singleSection(any KimeTypedDataInput<SectionID, ItemID, Element>)
    case sections(any KimeTypedDataInput<SectionID, ItemID, Element>)
}

// MARK: - UIViewRepresentable bridge

private struct KimeCollectionRepresentable<
    SectionID: Hashable & Sendable,
    ItemID: Hashable & Sendable,
    Element: Sendable
>: UIViewRepresentable {
    @MainActor final class Coordinator: KimeScrollTarget {
        weak var collectionNode: CollectionNode?
        var dataSource: CollectionDiffableDataSource<SectionID, ItemID>?
        var cellProvider: KimeCollectionView<SectionID, ItemID, Element>.CellProvider
        var itemsByID: [ItemID: Element] = [:]
        var lastSectionIDs: [SectionID] = []
        var lastItemIDsBySection: [[ItemID]] = []
        var lastTypedInput: (any KimeTypedDataInput<SectionID, ItemID, Element>)?
        var typedCellBuilder: (@Sendable (Element) -> CellNode)?
        var lastSnapshot: ListSnapshot<SectionID, ItemID>?
        var lastLayoutSignature: KimeCollectionLayout.LayoutSignature?
        var lastLayoutDirection: LayoutDirection?
        var hasAppliedInitialSnapshot = false
        var hasSkippedInitialConfigure = false
        var registeredSupplementaryKinds: Set<String> = []

        var selectionBinding: KimeCollectionSelection<ItemID> = .none
        var lastSyncedSelection: Set<ItemID> = []
        var attachedScrollProxy: KimeScrollProxy<ItemID>?

        var collectionLayout: KimeCollectionLayout = .list()
        var customItemSizeRange: (@MainActor (IndexPath) -> SizeRange?)?
        var customHeaderSizeRange: (@MainActor (Int) -> SizeRange?)?
        var customFooterSizeRange: (@MainActor (Int) -> SizeRange?)?
        var sectionHeaderBuilder: (@Sendable (SectionID) -> CellNode)?
        var sectionFooterBuilder: (@Sendable (SectionID) -> CellNode)?
        var customSupplementaryProvider: KimeCollectionView<SectionID, ItemID, Element>.SupplementaryProvider?

        var onSelect: (@MainActor (Element) -> Void)?
        var onDeselect: (@MainActor (Element) -> Void)?
        var onFetchBatch: (@MainActor (BatchContext) async throws -> Bool)?
        var refreshAction: RefreshAction?
        #if !os(tvOS)
            var refreshControl: UIRefreshControl?
        #endif

        init(cellProvider: @escaping KimeCollectionView<SectionID, ItemID, Element>.CellProvider) {
            self.cellProvider = cellProvider
        }

        func makeDataSource(for collectionNode: CollectionNode) -> CollectionDiffableDataSource<SectionID, ItemID> {
            self.collectionNode = collectionNode
            let dataSource = CollectionDiffableDataSource<SectionID, ItemID>(
                collectionNode: collectionNode
            ) { [weak self] collection, indexPath, itemID in
                guard let self else { return { CellNode() } }
                if let builder = typedCellBuilder, let item = itemsByID[itemID] {
                    return { builder(item) }
                }
                return cellProvider(collection, indexPath, itemID)
            }
            self.dataSource = dataSource
            return dataSource
        }

        func apply(
            view: KimeCollectionRepresentable<SectionID, ItemID, Element>,
            to collectionNode: CollectionNode,
            isInitialMount: Bool
        ) {
            cellProvider = view.cellProvider
            collectionLayout = view.collectionLayout
            selectionBinding = view.selectionBinding

            syncScrollProxy(view.scrollProxy)
            syncLayout(from: view, on: collectionNode)
            applyProperties(from: view, to: collectionNode)
            applyEnvironment(from: view, to: collectionNode)
            applyData(from: view)
            syncSelectionFromBinding(on: collectionNode)

            if isInitialMount {
                view.configure?(collectionNode)
            } else if !hasSkippedInitialConfigure {
                hasSkippedInitialConfigure = true
            } else {
                view.configure?(collectionNode)
            }
        }

        func dismantle() {
            attachedScrollProxy?.detach(target: self)
            attachedScrollProxy = nil
            #if !os(tvOS)
                if let refreshControl, collectionNode?.collectionViewIfLoaded?.refreshControl === refreshControl {
                    collectionNode?.collectionViewIfLoaded?.refreshControl = nil
                }
                refreshControl = nil
            #endif
        }

        // MARK: KimeScrollTarget

        func scrollToTop(animated: Bool) {
            guard let collectionNode else { return }
            let view = collectionNode.collectionView
            let topOffset = CGPoint(x: -view.adjustedContentInset.left, y: -view.adjustedContentInset.top)
            view.setContentOffset(topOffset, animated: animated)
        }

        func scrollToBottom(animated: Bool) {
            guard let collectionNode else { return }
            let view = collectionNode.collectionView
            let maxY = max(
                -view.adjustedContentInset.top,
                view.contentSize.height - view.bounds.height + view.adjustedContentInset.bottom
            )
            view.setContentOffset(CGPoint(x: view.contentOffset.x, y: maxY), animated: animated)
        }

        private func syncScrollProxy(_ proxy: KimeScrollProxy<ItemID>?) {
            guard proxy !== attachedScrollProxy else { return }
            attachedScrollProxy?.detach(target: self)
            attachedScrollProxy = proxy
            proxy?.attach(target: self) { [weak self] itemID, anchor, animated in
                guard let self,
                      let collectionNode,
                      let indexPath = dataSource?.indexPath(item: itemID) else { return }
                let isHorizontal = (collectionNode.collectionViewLayout as? UICollectionViewFlowLayout)?
                    .scrollDirection == .horizontal
                let position = anchor?.collectionScrollPosition(isHorizontal: isHorizontal)
                    ?? (isHorizontal ? .centeredHorizontally : .centeredVertically)
                collectionNode.scrollTo(item: indexPath, position: position, animated: animated)
            }
        }

        private func syncLayout(
            from view: KimeCollectionRepresentable<SectionID, ItemID, Element>,
            on collectionNode: CollectionNode
        ) {
            let signature = view.collectionLayout.signature
            if signature != lastLayoutSignature || view.layoutDirection != lastLayoutDirection {
                lastLayoutSignature = signature
                lastLayoutDirection = view.layoutDirection
                view.collectionLayout.applyUpdates(
                    to: collectionNode.collectionViewLayout,
                    layoutDirection: view.layoutDirection
                )
            }
        }

        private func applyProperties(
            from view: KimeCollectionRepresentable<SectionID, ItemID, Element>,
            to collectionNode: CollectionNode
        ) {
            if let contentInsets = view.contentInsets {
                let uiInsets = contentInsets.uiEdgeInsets(layoutDirection: view.layoutDirection)
                if collectionNode.contentInset != uiInsets {
                    collectionNode.contentInset = uiInsets
                }
            }
            if let allowsSelection = view.allowsSelection, collectionNode.allowsSelection != allowsSelection {
                collectionNode.allowsSelection = allowsSelection
            }
            let wantsMultiSelection = view.selectionBinding.allowsMultipleSelection
            if collectionNode.allowsMultipleSelection != wantsMultiSelection {
                collectionNode.allowsMultipleSelection = wantsMultiSelection
            }
            if let alwaysBounceVertical = view.alwaysBounceVertical,
               collectionNode.alwaysBounceVertical != alwaysBounceVertical {
                collectionNode.alwaysBounceVertical = alwaysBounceVertical
            }
            if let alwaysBounceHorizontal = view.alwaysBounceHorizontal,
               collectionNode.alwaysBounceHorizontal != alwaysBounceHorizontal {
                collectionNode.alwaysBounceHorizontal = alwaysBounceHorizontal
            }
            if let showsVertical = view.showsVerticalScrollIndicator,
               collectionNode.showsVerticalScrollIndicator != showsVertical {
                collectionNode.showsVerticalScrollIndicator = showsVertical
            }
            if let showsHorizontal = view.showsHorizontalScrollIndicator,
               collectionNode.showsHorizontalScrollIndicator != showsHorizontal {
                collectionNode.showsHorizontalScrollIndicator = showsHorizontal
            }
            if let inverted = view.inverted, collectionNode.inverted != inverted {
                collectionNode.inverted = inverted
            }
            if let pinsToEnd = view.pinsToEnd, collectionNode.pinsToEnd != pinsToEnd {
                collectionNode.pinsToEnd = pinsToEnd
            }
            if let maintainsVisible = view.maintainsVisibleContentPosition,
               collectionNode.maintainsVisibleContentPosition != maintainsVisible {
                collectionNode.maintainsVisibleContentPosition = maintainsVisible
            }
            if let leadingScreens = view.leadingScreensForBatching,
               collectionNode.leadingScreensForBatching != leadingScreens {
                collectionNode.leadingScreensForBatching = leadingScreens
            }

            syncSizeRanges(from: view, on: collectionNode)
            syncSupplementary(from: view, on: collectionNode)
            syncSelectionHandlers(from: view, on: collectionNode)
            syncBatchFetch(from: view, on: collectionNode)

            if view.onScroll != nil || collectionNode.onScroll != nil {
                collectionNode.onScroll = view.onScroll
            }
            if view.onWillDisplay != nil || collectionNode.onWillDisplayItem != nil {
                collectionNode.onWillDisplayItem = view.onWillDisplay
            }
            if view.onDidEndDisplaying != nil || collectionNode.onDidEndDisplayingItem != nil {
                collectionNode.onDidEndDisplayingItem = view.onDidEndDisplaying
            }
        }

        private func syncSizeRanges(
            from view: KimeCollectionRepresentable<SectionID, ItemID, Element>,
            on collectionNode: CollectionNode
        ) {
            customItemSizeRange = view.itemSizeRange
            let needsItemRange = view.itemSizeRange != nil || view.collectionLayout.signature != nil
            if needsItemRange != (collectionNode.itemSizeRange != nil) {
                if needsItemRange {
                    collectionNode.itemSizeRange = { [weak self, weak collectionNode] indexPath in
                        guard let self, let collectionNode else { return nil }
                        if let custom = customItemSizeRange?(indexPath) {
                            return custom
                        }
                        return collectionLayout.defaultItemSizeRange(
                            for: collectionNode,
                            layoutDirection: lastLayoutDirection ?? .leftToRight
                        )
                    }
                } else {
                    collectionNode.itemSizeRange = nil
                }
            }

            customHeaderSizeRange = view.headerSizeRange
            let needsHeaderRange = view.headerSizeRange != nil || view.sectionHeaderBuilder != nil
            if needsHeaderRange != (collectionNode.headerSizeRange != nil) {
                if needsHeaderRange {
                    collectionNode.headerSizeRange = { [weak self, weak collectionNode] section in
                        guard let self, let collectionNode else { return nil }
                        if let custom = customHeaderSizeRange?(section) {
                            return custom
                        }
                        return collectionLayout.defaultSupplementarySizeRange(
                            for: collectionNode,
                            layoutDirection: lastLayoutDirection ?? .leftToRight
                        )
                    }
                } else {
                    collectionNode.headerSizeRange = nil
                }
            }

            customFooterSizeRange = view.footerSizeRange
            let needsFooterRange = view.footerSizeRange != nil || view.sectionFooterBuilder != nil
            if needsFooterRange != (collectionNode.footerSizeRange != nil) {
                if needsFooterRange {
                    collectionNode.footerSizeRange = { [weak self, weak collectionNode] section in
                        guard let self, let collectionNode else { return nil }
                        if let custom = customFooterSizeRange?(section) {
                            return custom
                        }
                        return collectionLayout.defaultSupplementarySizeRange(
                            for: collectionNode,
                            layoutDirection: lastLayoutDirection ?? .leftToRight
                        )
                    }
                } else {
                    collectionNode.footerSizeRange = nil
                }
            }
        }

        private func syncSupplementary(
            from view: KimeCollectionRepresentable<SectionID, ItemID, Element>,
            on collectionNode: CollectionNode
        ) {
            sectionHeaderBuilder = view.sectionHeaderBuilder
            sectionFooterBuilder = view.sectionFooterBuilder
            customSupplementaryProvider = view.supplementaryProvider

            var kinds = view.supplementaryKinds
            if view.sectionHeaderBuilder != nil {
                kinds.append(UICollectionView.elementKindSectionHeader)
            }
            if view.sectionFooterBuilder != nil {
                kinds.append(UICollectionView.elementKindSectionFooter)
            }
            for kind in kinds where registeredSupplementaryKinds.insert(kind).inserted {
                collectionNode.register(supplementaryKind: kind)
            }

            let wantsSupplementary = view.supplementaryProvider != nil
                || view.sectionHeaderBuilder != nil
                || view.sectionFooterBuilder != nil
            if wantsSupplementary != (dataSource?.supplementaryProvider != nil) {
                if wantsSupplementary {
                    dataSource?.supplementaryProvider = { [weak self] collection, kind, indexPath in
                        guard let self else { return nil }
                        if let custom = customSupplementaryProvider?(collection, kind, indexPath) {
                            return custom
                        }
                        guard let sectionID = dataSource?.sectionIdentifier(index: indexPath.section) else {
                            return nil
                        }
                        if kind == UICollectionView.elementKindSectionHeader, let builder = sectionHeaderBuilder {
                            return { builder(sectionID) }
                        }
                        if kind == UICollectionView.elementKindSectionFooter, let builder = sectionFooterBuilder {
                            return { builder(sectionID) }
                        }
                        return nil
                    }
                } else {
                    dataSource?.supplementaryProvider = nil
                }
            }

            if view.supplementaryElementKindsProvider != nil || dataSource?.supplementaryElementKindsProvider != nil {
                dataSource?.supplementaryElementKindsProvider = view.supplementaryElementKindsProvider
            }
        }

        private func syncSelectionHandlers(
            from view: KimeCollectionRepresentable<SectionID, ItemID, Element>,
            on collectionNode: CollectionNode
        ) {
            onSelect = view.onSelect
            onDeselect = view.onDeselect

            let hasBinding = switch view.selectionBinding {
            case .none: false
            case .single, .multiple: true
            }

            let wantsSelect = view.onSelect != nil || hasBinding
            if wantsSelect != (collectionNode.onSelectItem != nil) {
                if wantsSelect {
                    collectionNode.onSelectItem = { [weak self] indexPath in
                        guard let self, let itemID = dataSource?.itemIdentifier(indexPath: indexPath) else { return }
                        selectionBinding.recordSelection(of: itemID)
                        lastSyncedSelection = selectionBinding.currentIDs
                        if let handler = onSelect, let element = resolveElement(for: itemID) {
                            handler(element)
                        }
                    }
                } else {
                    collectionNode.onSelectItem = nil
                }
            }

            let wantsDeselect = view.onDeselect != nil || hasBinding
            if wantsDeselect != (collectionNode.onDeselectItem != nil) {
                if wantsDeselect {
                    collectionNode.onDeselectItem = { [weak self] indexPath in
                        guard let self, let itemID = dataSource?.itemIdentifier(indexPath: indexPath) else { return }
                        selectionBinding.recordDeselection(of: itemID)
                        lastSyncedSelection = selectionBinding.currentIDs
                        if let handler = onDeselect, let element = resolveElement(for: itemID) {
                            handler(element)
                        }
                    }
                } else {
                    collectionNode.onDeselectItem = nil
                }
            }
        }

        private func syncSelectionFromBinding(on collectionNode: CollectionNode) {
            let desired = selectionBinding.currentIDs
            guard desired != lastSyncedSelection else { return }
            let toDeselect = lastSyncedSelection.subtracting(desired)
            let toSelect = desired.subtracting(lastSyncedSelection)
            lastSyncedSelection = desired

            for itemID in toDeselect {
                if let indexPath = dataSource?.indexPath(item: itemID) {
                    collectionNode.deselect(item: indexPath, animated: false)
                }
            }
            for itemID in toSelect {
                if let indexPath = dataSource?.indexPath(item: itemID) {
                    collectionNode.select(item: indexPath, animated: false, position: [])
                }
            }
        }

        private func syncBatchFetch(
            from view: KimeCollectionRepresentable<SectionID, ItemID, Element>,
            on collectionNode: CollectionNode
        ) {
            if view.shouldFetchBatch != nil || collectionNode.shouldFetchBatch != nil {
                collectionNode.shouldFetchBatch = view.shouldFetchBatch
            }
            onFetchBatch = view.onFetchBatch
            let wantsFetchBatch = view.onFetchBatch != nil
            if wantsFetchBatch != (collectionNode.onFetchBatch != nil) {
                if wantsFetchBatch {
                    collectionNode.onFetchBatch = { [weak self] context in
                        guard let self, let handler = onFetchBatch else { return false }
                        return try await handler(context)
                    }
                } else {
                    collectionNode.onFetchBatch = nil
                }
            }
        }

        private func applyEnvironment(
            from view: KimeCollectionRepresentable<SectionID, ItemID, Element>,
            to collectionNode: CollectionNode
        ) {
            if let collectionView = collectionNode.collectionViewIfLoaded {
                if collectionView.isScrollEnabled != view.isScrollEnabled {
                    collectionView.isScrollEnabled = view.isScrollEnabled
                }
            } else if !view.isScrollEnabled {
                let enabled = view.isScrollEnabled
                collectionNode.whenLoaded { node in
                    (node as? CollectionNode)?.collectionViewIfLoaded?.isScrollEnabled = enabled
                }
            }

            refreshAction = view.refreshAction
            #if !os(tvOS)
                let wantsRefresh = view.refreshAction != nil
                if wantsRefresh {
                    if refreshControl == nil {
                        let control = UIRefreshControl()
                        control.addAction(
                            UIAction { [weak self, weak control] _ in
                                guard let self, let action = refreshAction else {
                                    control?.endRefreshing()
                                    return
                                }
                                Task { @MainActor in
                                    await action()
                                    control?.endRefreshing()
                                }
                            },
                            for: .valueChanged
                        )
                        refreshControl = control
                    }
                    if let control = refreshControl {
                        if let collectionView = collectionNode.collectionViewIfLoaded {
                            if collectionView.refreshControl !== control {
                                collectionView.refreshControl = control
                            }
                        } else {
                            collectionNode.whenLoaded { [weak control] node in
                                guard let control else { return }
                                (node as? CollectionNode)?.collectionViewIfLoaded?.refreshControl = control
                            }
                        }
                    }
                } else if let control = refreshControl {
                    if collectionNode.collectionViewIfLoaded?.refreshControl === control {
                        collectionNode.collectionViewIfLoaded?.refreshControl = nil
                    }
                    refreshControl = nil
                }
            #endif
        }

        private func applyData(from view: KimeCollectionRepresentable<SectionID, ItemID, Element>) {
            guard let dataSource else { return }
            switch view.source {
            case .snapshot(let snapshot):
                typedCellBuilder = nil
                lastTypedInput = nil
                lastSectionIDs.removeAll(keepingCapacity: true)
                lastItemIDsBySection.removeAll(keepingCapacity: true)
                itemsByID.removeAll(keepingCapacity: true)
                guard !hasAppliedInitialSnapshot || snapshot != lastSnapshot else { return }
                let animate = hasAppliedInitialSnapshot && view.animatingDifferences
                hasAppliedInitialSnapshot = true
                lastSnapshot = snapshot
                dataSource.apply(snapshot: snapshot, animatingDifferences: animate, completion: nil)

            case .singleSection(let input), .sections(let input):
                typedCellBuilder = input.buildCell
                if hasAppliedInitialSnapshot,
                   let previousInput = lastTypedInput,
                   input.isUnchanged(comparedTo: previousInput) {
                    return
                }

                let diff = input.diff(
                    previousItemsByID: itemsByID,
                    previousSectionIDs: lastSectionIDs,
                    previousItemIDsBySection: lastItemIDsBySection
                )
                lastTypedInput = input
                itemsByID = diff.itemsByID
                lastSectionIDs = diff.sectionIDs
                lastItemIDsBySection = diff.itemIDsBySection

                guard !hasAppliedInitialSnapshot || diff.structureChanged || !diff.changedIDs.isEmpty else { return }

                var snapshot = ListSnapshot<SectionID, ItemID>()
                snapshot.append(sections: diff.sectionIDs)
                for (index, sectionID) in diff.sectionIDs.enumerated() {
                    snapshot.append(items: diff.itemIDsBySection[index], section: sectionID)
                }
                if !diff.changedIDs.isEmpty {
                    snapshot.reload(items: diff.changedIDs)
                }

                let animate = hasAppliedInitialSnapshot && view.animatingDifferences
                hasAppliedInitialSnapshot = true
                lastSnapshot = snapshot
                dataSource.apply(snapshot: snapshot, animatingDifferences: animate, completion: nil)
            }
        }

        private func resolveElement(for itemID: ItemID) -> Element? {
            if let element = itemsByID[itemID] {
                return element
            }
            return itemID as? Element
        }
    }

    let source: KimeCollectionSource<SectionID, ItemID, Element>
    let collectionLayout: KimeCollectionLayout
    let selectionBinding: KimeCollectionSelection<ItemID>
    let scrollProxy: KimeScrollProxy<ItemID>?
    let animatingDifferences: Bool
    let cellProvider: KimeCollectionView<SectionID, ItemID, Element>.CellProvider
    let refreshAction: RefreshAction?
    let isScrollEnabled: Bool
    let layoutDirection: LayoutDirection
    let sizing: KimeSizing
    let hidesPlaceholders: Bool
    let adjustsRangeMode: Bool
    let contentInsets: EdgeInsets?
    let allowsSelection: Bool?
    let alwaysBounceVertical: Bool?
    let alwaysBounceHorizontal: Bool?
    let showsVerticalScrollIndicator: Bool?
    let showsHorizontalScrollIndicator: Bool?
    let inverted: Bool?
    let pinsToEnd: Bool?
    let maintainsVisibleContentPosition: Bool?
    let leadingScreensForBatching: CGFloat?
    let itemSizeRange: (@MainActor (IndexPath) -> SizeRange?)?
    let headerSizeRange: (@MainActor (Int) -> SizeRange?)?
    let footerSizeRange: (@MainActor (Int) -> SizeRange?)?
    let sectionHeaderBuilder: (@Sendable (SectionID) -> CellNode)?
    let sectionFooterBuilder: (@Sendable (SectionID) -> CellNode)?
    let supplementaryKinds: [String]
    let supplementaryProvider: KimeCollectionView<SectionID, ItemID, Element>.SupplementaryProvider?
    let supplementaryElementKindsProvider: (@MainActor (CollectionNode, Int, SectionID) -> [String])?
    let onSelect: (@MainActor (Element) -> Void)?
    let onDeselect: (@MainActor (Element) -> Void)?
    let shouldFetchBatch: (@MainActor () -> Bool)?
    let onFetchBatch: (@MainActor (BatchContext) async throws -> Bool)?
    let onScroll: (@MainActor (UIScrollView) -> Void)?
    let onWillDisplay: (@MainActor (CellNode) -> Void)?
    let onDidEndDisplaying: (@MainActor (CellNode) -> Void)?
    let configure: (@MainActor (CollectionNode) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(cellProvider: cellProvider)
    }

    func makeUIView(context: Context) -> KimeHostView<CollectionNode> {
        let layout = collectionLayout.makeLayout(layoutDirection: layoutDirection)
        let collectionNode = CollectionNode(layout: layout)
        _ = context.coordinator.makeDataSource(for: collectionNode)
        let hostView = KimeHostView(node: collectionNode, sizing: sizing)
        hostView.hidesPlaceholders = hidesPlaceholders
        hostView.adjustsRangeModeOnWindowEvents = adjustsRangeMode
        context.coordinator.apply(view: self, to: collectionNode, isInitialMount: true)
        return hostView
    }

    func updateUIView(_ uiView: KimeHostView<CollectionNode>, context: Context) {
        uiView.update(sizing: sizing)
        if uiView.hidesPlaceholders != hidesPlaceholders {
            uiView.hidesPlaceholders = hidesPlaceholders
        }
        if uiView.adjustsRangeModeOnWindowEvents != adjustsRangeMode {
            uiView.adjustsRangeModeOnWindowEvents = adjustsRangeMode
        }
        uiView.performSwiftUIUpdate {
            context.coordinator.apply(view: self, to: uiView.hostedNode, isInitialMount: false)
        }
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView: KimeHostView<CollectionNode>,
        context: Context
    ) -> CGSize? {
        uiView.measure(proposal: proposal)
    }

    static func dismantleUIView(_ uiView: KimeHostView<CollectionNode>, coordinator: Coordinator) {
        coordinator.dismantle()
        uiView.detachNode()
    }
}

/// Compares two arrays when their element type conforms to `Equatable`; returns `false` otherwise.
private func arrayValuesAreEqual(_ lhs: Any, _ rhs: Any) -> Bool {
    guard let equatableLHS = lhs as? any Equatable else { return false }
    return openEquatableEqual(equatableLHS, rhs)
}

/// Compares two boxed `Sendable` values when they conform to `Equatable`; reloads when equality cannot be established.
private func sendableValuesAreEqual(_ lhs: any Sendable, _ rhs: any Sendable) -> Bool {
    guard let equatableLHS = lhs as? any Equatable else { return false }
    return openEquatableEqual(equatableLHS, rhs)
}

private func openEquatableEqual<Value: Equatable>(_ lhs: Value, _ rhs: Any) -> Bool {
    guard let typedRHS = rhs as? Value else { return false }
    return lhs == typedRHS
}
