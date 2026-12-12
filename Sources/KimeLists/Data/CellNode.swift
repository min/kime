import KimeCore
import KimeData
import KimeDisplay
import KimeLayout
import Synchronization
import UIKit

/// Returns a cell node. Cell factories are run off the main thread, concurrently, by the data controller.
public typealias CellFactory = @Sendable () -> CellNode

/// A shared weak reference to a list view so cell-building closures pay for a single weak registration.
package final class SharedWeakReference<Object: AnyObject & Sendable>: Sendable {
    package weak let object: Object?

    package init(_ object: Object) {
        self.object = object
    }
}

/// Creates the view controller a cell node hosts; called on main when the node loads.
public typealias ViewControllerProvider = @MainActor @Sendable () -> UIViewController

/// What happened to a cell's visibility.
public enum CellNodeVisibilityEvent: Sendable, Hashable {
    case visible
    case visibleRectChanged
    case invisible
    case willBeginDragging
    case didEndDragging
    case didStopScrolling
}

/// Adopt this protocol on a cell node to receive visibility events.
@MainActor public protocol CellNodeVisibilityObserving: CellNode {
    func visibilityDidChange(event: CellNodeVisibilityEvent, scrollView: UIScrollView?, cellFrame: CGRect)
}

/// Receives size invalidation and selection/highlight changes of the cells it displays.
@MainActor package protocol CellNodeInteractionDelegate: AnyObject, Sendable {
    func nodeDidInvalidateSize(_ node: CellNode)
    func nodeSelectedStateDidChange(_ node: CellNode)
    func nodeHighlightedStateDidChange(_ node: CellNode)
}

/// A view-backed node displayed as a cell or supplementary view of a `CollectionNode` or a row of a `TableNode`.
open class CellNode: Node {
    package struct CellState: Sendable {
        package var hidesPlaceholders = false
        package var isSelected = false
        package var isHighlighted = false
        package var suspendInteractionDelegate = false
        package var nodeModel: (any Sendable)?
        package var selectionStyle: UITableViewCell.SelectionStyle = .default
        package var focusStyle: UITableViewCell.FocusStyle = .default
        package var accessoryType: UITableViewCell.AccessoryType = .none
        package var separatorInset: UIEdgeInsets = .zero
        package var element: CellElementReference?
        package weak var interactionDelegate: (any CellNodeInteractionDelegate)?
        package var viewControllerProvider: ViewControllerProvider?
        package var viewControllerDidLoad: LoadHandler?

        package init() {}
    }

    nonisolated package let cellState = Mutex(CellState())

    public var selectedBackgroundView: UIView?
    public var backgroundView: UIView?

    package var storedLayoutAttributes: UICollectionViewLayoutAttributes?
    package weak var scrollView: UIScrollView?
    package var hostedViewController: UIViewController?
    package var hostedViewControllerNode: Node?
    package private(set) lazy var requestsVisibilityEvents: Bool = self is any CellNodeVisibilityObserving

    public package(set) var layoutAttributes: UICollectionViewLayoutAttributes? {
        get { storedLayoutAttributes }
        set {
            guard storedLayoutAttributes != newValue else { return }
            storedLayoutAttributes = newValue
            if let newValue {
                apply(layoutAttributes: newValue)
            }
        }
    }

    // MARK: Initialisation

    nonisolated public override init() {
        super.init()
        clipsToBounds = true
    }

    nonisolated public init(viewControllerProvider: @escaping ViewControllerProvider, didLoad: LoadHandler? = nil) {
        super.init()
        clipsToBounds = true
        cellState.withLock {
            $0.viewControllerProvider = viewControllerProvider
            $0.viewControllerDidLoad = didLoad
        }
    }

    // MARK: Public properties

    nonisolated public var hidesPlaceholders: Bool {
        get { cellState.withLock { $0.hidesPlaceholders } }
        set { cellState.withLock { $0.hidesPlaceholders = newValue } }
    }

    nonisolated public var supplementaryElementKind: String? {
        collectionElement?.supplementaryElementKind
    }

    nonisolated open var isSelected: Bool {
        get { cellState.withLock { $0.isSelected } }
        set { setInteractionFlag(\.isSelected, to: newValue) { $0.nodeSelectedStateDidChange($1) } }
    }

    nonisolated open var isHighlighted: Bool {
        get { cellState.withLock { $0.isHighlighted } }
        set { setInteractionFlag(\.isHighlighted, to: newValue) { $0.nodeHighlightedStateDidChange($1) } }
    }

    nonisolated public var indexPath: IndexPath? {
        owningNode?.indexPath(node: self)
    }

    nonisolated public var nodeModel: (any Sendable)? {
        get { cellState.withLock { $0.nodeModel } }
        set { cellState.withLock { $0.nodeModel = newValue } }
    }

    nonisolated func applyReconfiguration(_ value: any Sendable) {}

    nonisolated open func canUpdate(nodeModel: any Sendable) -> Bool {
        guard let current = self.nodeModel else { return false }
        return ObjectIdentifier(type(of: current)) == ObjectIdentifier(type(of: nodeModel))
    }

    public var viewController: UIViewController? {
        if !isLoaded {
            _ = view
        }
        return hostedViewController
    }

    nonisolated public var owningNode: (any RangeManagingNode)? {
        cellState.withLock { $0.element?.payload }?.owningNode
    }

    // MARK: UITableViewCell passthrough

    nonisolated public var selectionStyle: UITableViewCell.SelectionStyle {
        get { cellState.withLock { $0.selectionStyle } }
        set { cellState.withLock { $0.selectionStyle = newValue } }
    }

    nonisolated public var focusStyle: UITableViewCell.FocusStyle {
        get { cellState.withLock { $0.focusStyle } }
        set { cellState.withLock { $0.focusStyle = newValue } }
    }

    nonisolated public var accessoryType: UITableViewCell.AccessoryType {
        get { cellState.withLock { $0.accessoryType } }
        set { cellState.withLock { $0.accessoryType = newValue } }
    }

    nonisolated public var separatorInset: UIEdgeInsets {
        get { cellState.withLock { $0.separatorInset } }
        set { cellState.withLock { $0.separatorInset = newValue } }
    }

    // MARK: Hooks & overrides

    open func apply(layoutAttributes: UICollectionViewLayoutAttributes) {}

    nonisolated open override var supportsLayerBacking: Bool {
        false
    }

    open override func didLoad() {
        super.didLoad()
        let (provider, didLoadHandler) = cellState.withLock { state in
            let handlers = (state.viewControllerProvider, state.viewControllerDidLoad)
            state.viewControllerProvider = nil
            state.viewControllerDidLoad = nil
            return handlers
        }
        guard let provider else { return }
        let viewController = provider()
        hostedViewController = viewController
        let wrapper = Node(viewProvider: { viewController.view })
        hostedViewControllerNode = wrapper
        add(subnode: wrapper)
        didLoadHandler?(self)
    }

    open override func layout() {
        super.layout()
        hostedViewControllerNode?.frame = bounds
    }

    nonisolated open override func rootNodeDidInvalidateSize() {
        guard let delegate = interactionDelegate else {
            super.rootNodeDidInvalidateSize()
            return
        }
        MainThread.perform { [self] in
            delegate.nodeDidInvalidateSize(self)
        }
    }

    open override func layoutTransitionMeasurementDidFinish() {
        guard let delegate = interactionDelegate else {
            super.layoutTransitionMeasurementDidFinish()
            return
        }
        delegate.nodeDidInvalidateSize(self)
    }

    open override func didEnterVisible() {
        super.didEnterVisible()
        if hidesPlaceholders {
            ensureDisplay(synchronously: true)
        }
        if requestsVisibilityEvents {
            sendVisibilityEvent(.visible, in: scrollView)
        }
    }

    open override func didExitVisible() {
        super.didExitVisible()
        if requestsVisibilityEvents {
            sendVisibilityEvent(.invisible, in: scrollView)
        }
    }

    nonisolated open override var debugDescription: String {
        MainThreadAssertions.withDisabled {
            var result = propertiesForDebugDescription
            if let owningNode {
                if let indexPath = owningNode.indexPath(node: self) {
                    result.append(DescriptionProperty("indexPath", indexPath))
                }
                result.append(DescriptionProperty("owningNode", owningNode))
            }
            return ObjectDescription.make(self, result)
        }
    }

    // MARK: Framework internals

    nonisolated package var interactionDelegate: (any CellNodeInteractionDelegate)? {
        get { cellState.withLock { $0.interactionDelegate } }
        set { cellState.withLock { $0.interactionDelegate = newValue } }
    }

    nonisolated package var collectionElement: CellElement? {
        cellState.withLock { $0.element?.element }
    }

    nonisolated package func setCollectionElement(_ reference: CellElementReference?) {
        cellState.withLock { $0.element = reference }
    }

    nonisolated package var shouldUseUIKitCell: Bool {
        false
    }

    package func setSelectedFromUIKit(_ selected: Bool) {
        setFlagFromUIKit(\.isSelected, to: selected) { isSelected = $0 }
    }

    package func setHighlightedFromUIKit(_ highlighted: Bool) {
        setFlagFromUIKit(\.isHighlighted, to: highlighted) { isHighlighted = $0 }
    }

    package func sendVisibilityEvent(_ event: CellNodeVisibilityEvent, in scrollView: UIScrollView?) {
        guard let observer = self as? any CellNodeVisibilityObserving else { return }
        var cellFrame = CGRect.zero
        var validScrollView: UIScrollView?
        if let scrollView, isLoaded, view.superview != nil, view.isDescendant(of: scrollView) {
            validScrollView = scrollView
            cellFrame = view.convert(view.bounds, to: scrollView)
        }
        observer.visibilityDidChange(event: event, scrollView: validScrollView, cellFrame: cellFrame)
    }

    // MARK: Private helpers

    nonisolated private func setInteractionFlag(
        _ keyPath: WritableKeyPath<CellState, Bool>,
        to value: Bool,
        notify: @escaping @MainActor @Sendable (any CellNodeInteractionDelegate, CellNode) -> Void
    ) {
        let shouldNotify = cellState.withLock { state -> Bool in
            guard state[keyPath: keyPath] != value else { return false }
            state[keyPath: keyPath] = value
            return !state.suspendInteractionDelegate
        }
        guard shouldNotify else { return }
        MainThread.perform { [self] in
            if let delegate = interactionDelegate {
                notify(delegate, self)
            }
        }
    }

    private func setFlagFromUIKit(_ keyPath: KeyPath<CellState, Bool>, to value: Bool, apply: (Bool) -> Void) {
        guard cellState.withLock({ $0[keyPath: keyPath] != value }) else { return }
        cellState.withLock { $0.suspendInteractionDelegate = true }
        apply(value)
        cellState.withLock { $0.suspendInteractionDelegate = false }
    }
}

/// A cell node standing in for an item or supplementary view provided by an interop data source as a UIKit cell.
package final class WrapperCellNode: CellNode {
    package typealias SizeForItemBlock = @MainActor @Sendable (WrapperCellNode, CGSize) -> CGSize
    package typealias CellForItemBlock = @MainActor @Sendable (WrapperCellNode) -> UICollectionViewCell
    package typealias ViewForSupplementaryBlock = @MainActor @Sendable (WrapperCellNode) -> UICollectionReusableView

    package let sizeForItemBlock: SizeForItemBlock?
    package let cellForItemBlock: CellForItemBlock?
    package let viewForSupplementaryBlock: ViewForSupplementaryBlock?

    nonisolated package init(
        sizeForItemBlock: SizeForItemBlock?,
        cellForItemBlock: CellForItemBlock?,
        viewForSupplementaryBlock: ViewForSupplementaryBlock?
    ) {
        self.sizeForItemBlock = sizeForItemBlock
        self.cellForItemBlock = cellForItemBlock
        self.viewForSupplementaryBlock = viewForSupplementaryBlock
        super.init()
    }

    nonisolated package override var shouldUseUIKitCell: Bool {
        true
    }
}
