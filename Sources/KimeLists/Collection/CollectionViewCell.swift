import KimeCore
import KimeData
import UIKit

/// The `UICollectionViewCell` hosting a cell node's view. Selection and highlight mirror into the node
/// without looping back; reuse leaves the node alone (nodes are owned by elements, not cells).
package final class CollectionViewCell: UICollectionViewCell, CellNodeHostingCell {
    package static let reuseIdentifier = "_ASCollectionViewCell"

    package var element: CellElement? {
        didSet {
            guard let node = element?.node else { return }
            node.layoutAttributes = layoutAttributes
            var selected = isSelected
            var highlighted = isHighlighted
            CellInteractionPlumbing.syncCellState(selected: &selected, highlighted: &highlighted, from: node)
        }
    }

    package var hostedCellNode: CellNode? {
        element?.nodeIfAllocated
    }

    package private(set) var layoutAttributes: UICollectionViewLayoutAttributes?

    package override var isSelected: Bool {
        didSet { CellInteractionPlumbing.applySelectedFromUIKit(isSelected, to: hostedCellNode) }
    }

    package override var isHighlighted: Bool {
        didSet { CellInteractionPlumbing.applyHighlightedFromUIKit(isHighlighted, to: hostedCellNode) }
    }

    package override func apply(_ layoutAttributes: UICollectionViewLayoutAttributes) {
        super.apply(layoutAttributes)
        updateLayoutAttributes(layoutAttributes)
    }

    package override func prepareForReuse() {
        updateLayoutAttributes(nil)
        // Clear the element before UIKit resets selected/highlighted on reuse.
        element = nil
        // Detach the hosted node view before `super.prepareForReuse()` so UIKit's
        // `_removeAllAnimations:` does not walk the old node's entire view/layer subtree
        // right before `RangeController.configureContentView` removes it.
        for subview in contentView.subviews {
            subview.removeFromSuperview()
        }
        super.prepareForReuse()
    }

    package override func layoutSubviews() {
        super.layoutSubviews()
        hostedCellNode?.frame = contentView.bounds
    }

    /// Hit testing delegates to the node's view so taps on subnodes outside `contentView` still land.
    package override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hostedCellNode else { return super.hitTest(point, with: event) }
        let nodeView = hostedCellNode.view
        let originPointOnView = convert(nodeView.bounds.origin, from: nodeView)
        guard super.hitTest(originPointOnView, with: event) != nil else { return nil }
        return hostedCellNode.hitTest(point: nodeView.convert(point, from: self), event: event)
    }

    package override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard let hostedCellNode else { return super.point(inside: point, with: event) }
        return hostedCellNode.pointInside(point: hostedCellNode.view.convert(point, from: self), event: event)
    }

    /// Sets the attributes without applying them to the cell.
    package func updateLayoutAttributes(_ attributes: UICollectionViewLayoutAttributes?) {
        layoutAttributes = attributes
        hostedCellNode?.layoutAttributes = attributes
    }
}

/// The supplementary view hosting a supplementary cell node's view.
package final class CollectionReusableView: UICollectionReusableView {
    package static let reuseIdentifierPrefix = "_ASCollectionReusableView"

    package var element: CellElement? {
        didSet { element?.node.layoutAttributes = layoutAttributes }
    }

    package var hostedCellNode: CellNode? {
        element?.nodeIfAllocated
    }

    package private(set) var layoutAttributes: UICollectionViewLayoutAttributes?

    package override func apply(_ layoutAttributes: UICollectionViewLayoutAttributes) {
        super.apply(layoutAttributes)
        updateLayoutAttributes(layoutAttributes)
    }

    package override func prepareForReuse() {
        updateLayoutAttributes(nil)
        element = nil
        super.prepareForReuse()
    }

    package override func layoutSubviews() {
        super.layoutSubviews()
        hostedCellNode?.frame = bounds
    }

    package func updateLayoutAttributes(_ attributes: UICollectionViewLayoutAttributes?) {
        layoutAttributes = attributes
        hostedCellNode?.layoutAttributes = attributes
    }
}
