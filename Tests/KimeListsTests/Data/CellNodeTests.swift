import Foundation
@testable import KimeData
@testable import KimeDisplay
@testable import KimeLayout
@testable import KimeLists
import KimeUITestSupport
import Testing
import UIKit

// New suite (no upstream test file of its own): pins `CellNode` and `CellElementPayload` against
// upstream ASCellNode.mm and Details/ASCollectionElement.mm. The list view's role as interaction
// delegate is played by a recording fake; the owning collection/table node by a fake
// `RangeManagingNode`.

// MARK: - Fakes

@MainActor private final class CellNodeTestsInteractionDelegate: CellNodeInteractionDelegate {
    var invalidatedSize: [ObjectIdentifier] = []
    var selectedChanges: [(node: ObjectIdentifier, onMain: Bool)] = []
    var highlightedChanges: [(node: ObjectIdentifier, onMain: Bool)] = []

    func nodeDidInvalidateSize(_ node: CellNode) {
        invalidatedSize.append(ObjectIdentifier(node))
    }

    func nodeSelectedStateDidChange(_ node: CellNode) {
        selectedChanges.append((ObjectIdentifier(node), Thread.isMainThread))
    }

    func nodeHighlightedStateDidChange(_ node: CellNode) {
        highlightedChanges.append((ObjectIdentifier(node), Thread.isMainThread))
    }
}

/// Stands in for the collection or table node that owns the cells.
private final class CellNodeTestsOwningNode: RangeManagingNode {
    let fixedIndexPath: IndexPath?
    let traitCollection: TraitCollection

    init(indexPath: IndexPath?, traitCollection: TraitCollection = .default) {
        fixedIndexPath = indexPath
        self.traitCollection = traitCollection
    }

    func indexPath(node: CellNode) -> IndexPath? {
        fixedIndexPath
    }
}

/// Records `apply(layoutAttributes:)` calls.
private final class CellNodeTestsLayoutAttributesNode: CellNode {
    /// The frames of the applied attributes.
    nonisolated let applied = CallRecorder<CGRect>()

    override func apply(layoutAttributes: UICollectionViewLayoutAttributes) {
        applied.append(layoutAttributes.frame)
    }
}

/// Opts in to visibility events by conformance.
private final class CellNodeTestsObservingNode: CellNode, CellNodeVisibilityObserving {
    nonisolated let events = CallRecorder<CellNodeVisibilityEvent>()

    func visibilityDidChange(event: CellNodeVisibilityEvent, scrollView: UIScrollView?, cellFrame: CGRect) {
        events.append(event)
    }
}

/// Returns once a block enqueued on the main queue now has run (and so every block enqueued before
/// it). Async: a `@MainActor` test body is itself a main-queue block, so spinning the run loop from
/// it never drains the main queue.
@MainActor private func flushMainQueue() async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        DispatchQueue.main.async { continuation.resume() }
    }
}

private func makeElement(
    nodeModel: (any Sendable)? = nil,
    kind: String? = nil,
    owningNode: (any RangeManagingNode)? = nil,
    traitCollection: TraitCollection = .default,
    allocations: Counter? = nil,
    block: @escaping @Sendable () -> CellNode = { CellNode() }
) -> CellElement {
    CellElement.make(
        nodeModel: nodeModel,
        cellFactory: {
            _ = allocations?.increment()
            return block()
        },
        supplementaryElementKind: kind,
        constrainedSize: .unconstrained,
        owningNode: owningNode,
        traitCollection: traitCollection
    )
}

@Suite @MainActor struct CellNodeTests {
    // MARK: Defaults

    // new: UITableViewCell defaults, clipping, never layer-backed, placeholders allowed (upstream
    // `-[ASCellNode init]`: selection/focus style default, `clipsToBounds = YES`;
    // `supportsLayerBacking` NO; `_neverShowPlaceholders` NO).
    @Test func defaults() {
        let node = CellNode()
        #expect(node.selectionStyle == .default)
        #expect(node.focusStyle == .default)
        #expect(node.accessoryType == .none)
        #expect(node.separatorInset == .zero)
        #expect(node.clipsToBounds)
        #expect(!node.supportsLayerBacking)
        #expect(!node.hidesPlaceholders)
        #expect(!node.isSelected)
        #expect(!node.isHighlighted)
        #expect(node.layoutAttributes == nil)
        #expect(node.nodeModel == nil)
        #expect(node.supplementaryElementKind == nil)
        #expect(!node.shouldUseUIKitCell)
        #expect(!node.requestsVisibilityEvents)
    }

    // new: the passthrough properties round-trip (upstream synthesized properties).
    @Test func passthroughPropertiesRoundTrip() {
        let node = CellNode()
        node.selectionStyle = .none
        node.focusStyle = .custom
        node.accessoryType = .checkmark
        node.separatorInset = UIEdgeInsets(top: 0, left: 15, bottom: 0, right: 0)
        node.hidesPlaceholders = true
        #expect(node.selectionStyle == .none)
        #expect(node.focusStyle == .custom)
        #expect(node.accessoryType == .checkmark)
        #expect(node.separatorInset == UIEdgeInsets(top: 0, left: 15, bottom: 0, right: 0))
        #expect(node.hidesPlaceholders)
    }

    // MARK: Selection and highlight

    // new: programmatic selection changes notify the interaction delegate on main, once per actual
    // change (upstream `setSelected:` → `ASLockedSelfCompareAssign` → `ASPerformBlockOnMainThread`).
    @Test func programmaticSelectionNotifiesDelegate() async {
        let delegate = CellNodeTestsInteractionDelegate()
        let node = CellNode()
        node.interactionDelegate = delegate

        node.isSelected = true
        #expect(node.isSelected)
        #expect(await waitUntil { delegate.selectedChanges.count == 1 })
        node.isSelected = true // no change
        await flushMainQueue()
        #expect(delegate.selectedChanges.count == 1)

        runOnBackgroundThread { node.isSelected = false }
        #expect(await waitUntil { delegate.selectedChanges.count == 2 })
        #expect(!node.isSelected)
        #expect(delegate.selectedChanges.allSatisfy { $0.node == ObjectIdentifier(node) && $0.onMain })
        #expect(delegate.highlightedChanges.isEmpty)
    }

    // new: programmatic highlight changes notify the interaction delegate on main (upstream
    // `setHighlighted:`).
    @Test func programmaticHighlightNotifiesDelegate() async {
        let delegate = CellNodeTestsInteractionDelegate()
        let node = CellNode()
        node.interactionDelegate = delegate

        runOnBackgroundThread { node.isHighlighted = true }
        #expect(await waitUntil { delegate.highlightedChanges.count == 1 })
        #expect(node.isHighlighted)
        node.isHighlighted = false
        #expect(await waitUntil { delegate.highlightedChanges.count == 2 })
        #expect(delegate.highlightedChanges.allSatisfy { $0.onMain })
        #expect(delegate.selectedChanges.isEmpty)
    }

    // new: UIKit-driven changes update the node without notifying the delegate (upstream
    // `__setSelectedFromUIKit:` / `__setHighlightedFromUIKit:` suspend the interaction delegate).
    @Test func uiKitDrivenChangesDoNotNotify() async {
        let delegate = CellNodeTestsInteractionDelegate()
        let node = CellNode()
        node.interactionDelegate = delegate

        node.setSelectedFromUIKit(true)
        node.setHighlightedFromUIKit(true)
        await flushMainQueue()
        #expect(node.isSelected)
        #expect(node.isHighlighted)
        #expect(delegate.selectedChanges.isEmpty)
        #expect(delegate.highlightedChanges.isEmpty)

        node.setSelectedFromUIKit(false)
        await flushMainQueue()
        #expect(!node.isSelected)
        #expect(delegate.selectedChanges.isEmpty)

        // The suspension ends with the UIKit change: programmatic changes notify again.
        node.isSelected = true
        #expect(await waitUntil { delegate.selectedChanges.count == 1 })
    }

    // MARK: Node model

    // new: the default `canUpdate(nodeModel:)` is true only for a model of the current model's type
    // (upstream `[self.nodeModel class] == [nodeModel class]`; no current model never matches).
    @Test func canUpdateToNodeModelSameTypeRule() {
        let node = CellNode()
        #expect(!node.canUpdate(nodeModel: "anything"))

        node.nodeModel = "current"
        #expect(node.canUpdate(nodeModel: "other string"))
        #expect(!node.canUpdate(nodeModel: 42))
        #expect(!node.canUpdate(nodeModel: Substring("substring")))

        node.nodeModel = 7
        #expect(node.canUpdate(nodeModel: 8))
        #expect(!node.canUpdate(nodeModel: 8.0))
    }

    // MARK: Owning node and index path

    // new: a node outside any list has no owning node and no index path (upstream `indexPath` →
    // `[self.owningNode indexPathForNode:self]` with a nil owning node).
    @Test func indexPathNilWhenNotInList() {
        let node = CellNode()
        #expect(node.owningNode == nil)
        #expect(node.indexPath == nil)
        #expect(node.collectionElement == nil)
    }

    // new: the index path and owning node come from the element's owning node (upstream
    // `owningNode` → `collectionElement.owningNode`, `indexPath` → `indexPathForNode:`).
    @Test func indexPathFromOwningNode() {
        let owner = CellNodeTestsOwningNode(indexPath: ip(3, 4))
        let element = makeElement(owningNode: owner)
        let node = element.node
        #expect(node.owningNode === owner)
        #expect(node.indexPath == ip(3, 4))

        let unlisted = CellNodeTestsOwningNode(indexPath: nil)
        #expect(makeElement(owningNode: unlisted).node.indexPath == nil)
    }

    // MARK: Layout attributes

    // new: setting layout attributes calls `applyLayoutAttributes(_:)` only when they change, and not
    // for nil (upstream `setLayoutAttributes:` → `ASLockedSelfCompareAssignObjects` + non-nil check).
    @Test func layoutAttributesApplyOnlyOnChange() {
        let node = CellNodeTestsLayoutAttributesNode()
        let first = UICollectionViewLayoutAttributes(forCellWith: ip(0, 0))
        first.frame = CGRect(x: 0, y: 0, width: 50, height: 50)
        let second = UICollectionViewLayoutAttributes(forCellWith: ip(0, 1))
        second.frame = CGRect(x: 0, y: 50, width: 50, height: 50)

        node.layoutAttributes = first
        #expect(node.applied.count == 1)
        #expect(node.layoutAttributes === first)

        node.layoutAttributes = first
        #expect(node.applied.count == 1)

        node.layoutAttributes = second
        #expect(node.applied.count == 2)
        #expect(node.applied.values.last == second.frame)

        node.layoutAttributes = nil
        #expect(node.applied.count == 2)
        #expect(node.layoutAttributes == nil)
    }

    // MARK: View controller hosting

    // new: the view controller is created when the node loads, its view is wrapped in a subnode and
    // the did-load block runs after (upstream `initWithViewControllerBlock:didLoadBlock:` + `didLoad`).
    @Test func viewControllerCreatedOnLoad() {
        let created = Counter()
        let didLoadCalls = CallRecorder<ObjectIdentifier>()
        let controller = UIViewController()
        let node = CellNode(viewControllerProvider: {
            _ = created.increment()
            return controller
        }, didLoad: { loaded in
            didLoadCalls.append(ObjectIdentifier(loaded))
        })
        #expect(created.count == 0)
        #expect(!node.isLoaded)

        _ = node.view
        #expect(created.count == 1)
        #expect(didLoadCalls.values == [ObjectIdentifier(node)])
        #expect(node.viewController === controller)
        let wrapper = node.hostedViewControllerNode
        #expect(wrapper != nil)
        #expect(node.subnodes.contains { $0 === wrapper })
        #expect(controller.view.isDescendant(of: node.view))
    }

    // new: reading `viewController` loads the node (upstream `-viewController` forces `[self view]`);
    // a plain cell node hosts none.
    @Test func viewControllerAccessLoadsNode() {
        let controller = UIViewController()
        let node = CellNode(viewControllerProvider: { controller })
        #expect(node.viewController === controller)
        #expect(node.isLoaded)

        #expect(CellNode().viewController == nil)
    }

    // new: layout makes the hosted controller's node fill the cell (upstream `-layout`).
    @Test func hostedViewControllerFillsCell() {
        let node = CellNode(viewControllerProvider: { UIViewController() })
        node.frame = CGRect(x: 0, y: 0, width: 200, height: 80)
        _ = node.view
        node.layoutIfNeeded()
        #expect(node.hostedViewControllerNode?.frame == CGRect(x: 0, y: 0, width: 200, height: 80))
    }

    // MARK: Size invalidation

    // new: a size invalidation goes to the interaction delegate when there is one (upstream
    // `_rootNodeDidInvalidateSize`).
    @Test func rootNodeDidInvalidateSizeGoesToInteractionDelegate() {
        let delegate = CellNodeTestsInteractionDelegate()
        let node = CellNode()
        node.interactionDelegate = delegate

        node.rootNodeDidInvalidateSize()
        #expect(runRunLoop(until: { delegate.invalidatedSize.count == 1 }))
        #expect(delegate.invalidatedSize == [ObjectIdentifier(node)])
    }

    // MARK: Element payload

    // new: the payload runs the node block once, even under concurrent access, and gives the node its
    // element back-reference, kind and model (upstream `-[ASCollectionElement node]`).
    @Test func payloadAllocatesNodeOnceAndSetsBackReference() {
        let allocations = Counter()
        let element = makeElement(nodeModel: "model", kind: "header", allocations: allocations)
        #expect(element.nodeIfAllocated == nil)
        #expect(element.payload.elementID == element.id)

        runOnNewThreads(8) { _ in _ = element.node }
        let node = element.node
        #expect(allocations.count == 1)
        #expect(element.node === node)
        #expect(element.nodeIfAllocated === node)
        #expect(node.collectionElement?.id == element.id)
        #expect(node.supplementaryElementKind == "header")
        #expect(node.nodeModel as? String == "model")
    }

    // new: the back-reference is weak: once the element is gone the node forgets it (upstream weak
    // `collectionElement`).
    @Test func elementBackReferenceIsWeak() {
        var element: CellElement? = makeElement()
        let node = element!.node
        #expect(node.collectionElement != nil)
        element = nil
        #expect(node.collectionElement == nil)
    }

    // new: the element's trait collection is given to the node at allocation and propagated when it
    // changes later (upstream `-[ASCollectionElement node]` / `setTraitCollection:`).
    @Test func traitCollectionPropagation() {
        var compact = TraitCollection()
        compact.horizontalSizeClass = .compact
        var regular = TraitCollection()
        regular.horizontalSizeClass = .regular
        regular.displayScale = 3

        let subnode = Node()
        let element = makeElement(traitCollection: compact) {
            let cell = CellNode()
            cell.add(subnode: subnode)
            return cell
        }
        let node = element.node
        #expect(node.traitCollection == compact)
        #expect(subnode.traitCollection == compact)

        element.payload.traitCollection = regular
        #expect(element.payload.traitCollection == regular)
        #expect(node.traitCollection == regular)
        #expect(subnode.traitCollection == regular)
    }

    // new: constrained size and owning node are stored on the payload (upstream `ASCollectionElement`
    // properties; `constrainedSize` is updated by relayout).
    @Test func payloadStoresConstrainedSizeAndOwner() {
        let owner = CellNodeTestsOwningNode(indexPath: ip(0, 0))
        let element = makeElement(owningNode: owner)
        #expect(element.payload.constrainedSize == .unconstrained)
        #expect(element.payload.owningNode === owner)

        element.payload.constrainedSize = SizeRange(size: CGSize(width: 10, height: 20))
        #expect(element.payload.constrainedSize == SizeRange(size: CGSize(width: 10, height: 20)))
    }

    // MARK: Visibility opt-in

    // new: only nodes conforming to `CellNodeVisibilityObserving` request visibility events
    // (replaces upstream `+requestsVisibilityNotifications`' override detection).
    @Test func visibilityOptInByConformance() {
        let observing = CellNodeTestsObservingNode()
        #expect(observing.requestsVisibilityEvents)
        #expect(!CellNode().requestsVisibilityEvents)

        observing.sendVisibilityEvent(.visibleRectChanged, in: nil)
        #expect(observing.events.values == [.visibleRectChanged])
    }
}
