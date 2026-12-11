import KimeCore
import KimeData
import KimeDisplay
import UIKit

/// The `UITableViewCell` hosting a cell node's view. Mirrors passthrough properties, selection, and highlight.
package final class TableViewCell: UITableViewCell, CellNodeHostingCell {
    package static let reuseIdentifier = "_ASTableViewCell"

    package weak var tableView: TableNodeView?

    package var element: CellElement? {
        didSet {
            guard let node = element?.node else { return }
            backgroundColor = node.backgroundColor
            selectedBackgroundView = node.selectedBackgroundView
            backgroundView = node.backgroundView
            #if !os(tvOS)
                separatorInset = node.separatorInset
            #endif
            selectionStyle = node.selectionStyle
            focusStyle = node.focusStyle
            accessoryType = node.accessoryType
            isAccessibilityElement = node.isAccessibilityElement
            accessibilityElementsHidden = node.accessibilityElementsHidden
            clipsToBounds = node.clipsToBounds
            tintColor = node.withLock { node.storage._tintColor }
            var selected = isSelected
            var highlighted = isHighlighted
            CellInteractionPlumbing.syncCellState(selected: &selected, highlighted: &highlighted, from: node)
        }
    }

    package var hostedCellNode: CellNode? {
        element?.nodeIfAllocated
    }

    package var consumesCellNodeVisibilityEvents: Bool {
        hostedCellNode?.requestsVisibilityEvents ?? false
    }

    package override func setSelected(_ selected: Bool, animated: Bool) {
        super.setSelected(selected, animated: animated)
        CellInteractionPlumbing.applySelectedFromUIKit(selected, to: hostedCellNode)
    }

    package override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        super.setHighlighted(highlighted, animated: animated)
        CellInteractionPlumbing.applyHighlightedFromUIKit(highlighted, to: hostedCellNode)
    }

    package override func didTransition(to state: UITableViewCell.StateMask) {
        setNeedsLayout()
        layoutIfNeeded()
        super.didTransition(to: state)
    }

    package override func prepareForReuse() {
        element = nil
        // Detach the hosted node view before `super.prepareForReuse()` so UIKit's
        // `_removeAllAnimations:` does not walk the old node's subtree right before removal.
        for subview in contentView.subviews {
            subview.removeFromSuperview()
        }
        super.prepareForReuse()
    }

    package override func layoutSubviews() {
        super.layoutSubviews()
        tableView?.didLayoutSubviews(of: self)
    }
}

/// Answers `RowIndexPathProvider` from a `UITableView`.
@MainActor package struct UITableViewRowProvider: @MainActor RowIndexPathProvider {
    package let tableView: UITableView

    package init(tableView: UITableView) {
        self.tableView = tableView
    }

    package func indexPathsForRows(in rect: CGRect) -> [IndexPath] {
        tableView.indexPathsForRows(in: rect) ?? []
    }
}

/// Selects a table view's range rows with a `TableLayoutController`.
@MainActor package final class TableRangeLayoutSource: RangeLayoutSource {
    package weak var tableView: TableNodeView?
    package var layoutController = TableLayoutController()

    package init(tableView: TableNodeView) {
        self.tableView = tableView
    }

    package var tuningParameters: RangeTuningTable {
        get { layoutController.tuningParameters }
        set { layoutController.tuningParameters = newValue }
    }

    package func elements(
        forScrolling scrollDirection: ScrollDirection,
        rangeMode: LayoutRangeMode,
        rangeType: LayoutRangeType,
        map: CellElementMap
    ) -> Set<CellElement> {
        guard let tableView else { return [] }
        return layoutController.elements(
            forScrolling: scrollDirection,
            rangeMode: rangeMode,
            rangeType: rangeType,
            viewBounds: tableView.bounds,
            map: map,
            rows: UITableViewRowProvider(tableView: tableView)
        )
    }

    package func allElements(
        forScrolling scrollDirection: ScrollDirection,
        rangeMode: LayoutRangeMode,
        map: CellElementMap
    ) -> RangeElements<CellElementPayload> {
        guard let tableView else { return RangeElements() }
        return layoutController.allElements(
            forScrolling: scrollDirection,
            rangeMode: rangeMode,
            viewBounds: tableView.bounds,
            map: map,
            rows: UITableViewRowProvider(tableView: tableView)
        )
    }
}
