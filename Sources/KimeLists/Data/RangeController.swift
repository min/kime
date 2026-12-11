import Foundation
import KimeCore
import KimeData
import KimeDisplay
import UIKit

// Turns the visible element set plus the layout source's display and preload ranges into interface
// states on each cell node, managing range-mode transitions, memory warnings, and app lifecycle.

@MainActor package protocol RangeControllerDataSource: AnyObject {
    func visibleElements(for rangeController: RangeController) -> Set<CellElement>
    func scrollDirection(for rangeController: RangeController) -> ScrollDirection
    func interfaceState(for rangeController: RangeController) -> InterfaceState
    func elementMap(for rangeController: RangeController) -> CellElementMap
    var nameForRangeControllerDataSource: String { get }
}

@MainActor package protocol RangeControllerDelegate: AnyObject {
    func rangeController(
        _ rangeController: RangeController,
        update changeSet: HierarchyChangeSet,
        updates: @escaping @MainActor () -> Void
    )
    func rangeControllerShouldUpdateRanges(_ rangeController: RangeController) -> Bool
}

@MainActor package protocol RangeLayoutSource: AnyObject {
    var tuningParameters: RangeTuningTable { get set }

    func elements(
        forScrolling scrollDirection: ScrollDirection,
        rangeMode: LayoutRangeMode,
        rangeType: LayoutRangeType,
        map: CellElementMap
    ) -> Set<CellElement>

    func allElements(forScrolling scrollDirection: ScrollDirection, rangeMode: LayoutRangeMode, map: CellElementMap)
        -> RangeElements<CellElementPayload>

    func visitAllItemPositions(
        forScrolling scrollDirection: ScrollDirection,
        rangeMode: LayoutRangeMode,
        map: CellElementMap,
        _ visit: (ItemPosition, _ inDisplay: Bool, _ inPreload: Bool) -> Void
    )
}

package extension RangeLayoutSource {
    func visitAllItemPositions(
        forScrolling scrollDirection: ScrollDirection,
        rangeMode: LayoutRangeMode,
        map: CellElementMap,
        _ visit: (ItemPosition, _ inDisplay: Bool, _ inPreload: Bool) -> Void
    ) {
        let ranges = allElements(forScrolling: scrollDirection, rangeMode: rangeMode, map: map)
        for element in ranges.display {
            if let position = map.itemPosition(forCell: element) {
                visit(position, true, false)
            }
        }
        for element in ranges.preload {
            if let position = map.itemPosition(forCell: element) {
                visit(position, false, true)
            }
        }
    }
}

@MainActor package protocol RangeControllerDebugObserving {
    func rangeControllerDidStart(_ rangeController: RangeController)
    func rangeController(
        _ rangeController: RangeController,
        didUpdateWithScrollableDirections scrollableDirections: ScrollDirection,
        scrollDirection: ScrollDirection,
        rangeMode: LayoutRangeMode,
        displayTuningParameters: RangeTuningParameters,
        preloadTuningParameters: RangeTuningParameters,
        interfaceState: InterfaceState
    )
    func rangeControllerNeedsDebugLayout()
}

private struct RangeMembership: OptionSet {
    let rawValue: UInt8

    static let visible = RangeMembership(rawValue: 1 << 0)
    static let display = RangeMembership(rawValue: 1 << 1)
    static let preload = RangeMembership(rawValue: 1 << 2)
    static let previous = RangeMembership(rawValue: 1 << 3)
    static let unvisitedGroup = 4

    var visitGroup: Int {
        contains(.visible) ? 0 : contains(.display) ? 1 : contains(.preload) ? 2 : 3
    }
}

/// Assigns interface states to cell nodes from visibility and tuning ranges.
@MainActor package final class RangeController: DataControllerDelegate, RangeModeUpdating {
    package static var rangeModeForMemoryWarnings: LayoutRangeMode = .lowMemory {
        didSet {
            NonFatalAssertion.check(
                rangeModeForMemoryWarnings == .visibleOnly || rangeModeForMemoryWarnings == .lowMemory,
                "It is highly inadvisable to engage a larger range mode when a memory warning occurs, as this will almost certainly cause app eviction"
            )
        }
    }

    package static var debugObserver: (any RangeControllerDebugObserving)?

    private static var allRangeControllers = WeakSet<RangeController>()
    private static var applicationIsInBackground = false
    private static var registeredApplicationNotifications = false

    package weak var dataSource: (any RangeControllerDataSource)? {
        didSet {
            if dataSource != nil, layoutSource != nil {
                updateIfNeeded()
            }
        }
    }

    package weak var delegate: (any RangeControllerDelegate)?

    package var layoutSource: (any RangeLayoutSource)? {
        didSet {
            if layoutSource != nil, dataSource != nil {
                updateIfNeeded()
            }
        }
    }

    package var contentHasBeenScrolled = false
    package private(set) var currentRangeMode: LayoutRangeMode = .unspecified
    package private(set) var preservesCurrentRangeMode = false
    package private(set) var didUpdateCurrentRange = false
    package private(set) var needsRangeUpdate = false
    package private(set) var visibleNodes: [ObjectIdentifier: CellNode] = [:]
    package private(set) var rangeUpdateCount = 0

    private var rangeIsValid = true
    private var allPreviousItems: [ItemPosition] = []
    /// Reusable scratch buffers for `updateVisibleNodeIndexPaths` to avoid per-update allocations while scrolling.
    private var membershipsBuffer: [ItemPosition: RangeMembership] = [:]
    private var allItemsBuffer: [(position: ItemPosition, membership: RangeMembership, group: Int)] = []
    private var nextPreviousItemsBuffer: [ItemPosition] = []
    private var nextVisibleNodesBuffer: [ObjectIdentifier: CellNode] = [:]
    private var previousScrollDirection: ScrollDirection = [.down, .right]

    package init() {
        Self.registerApplicationNotificationsIfNeeded()
        Self.allRangeControllers.insert(self)
        Self.debugObserver?.rangeControllerDidStart(self)
    }

    // MARK: Updates

    package func setNeedsUpdate() {
        guard !needsRangeUpdate else { return }
        needsRangeUpdate = true
        DispatchQueue.main.asyncWithoutFlags { [weak self] in
            MainActor.assumeIsolated { self?.updateIfNeeded() }
        }
    }

    package func updateIfNeeded() {
        if needsRangeUpdate {
            updateRanges()
        }
    }

    package func updateRanges() {
        needsRangeUpdate = false
        updateVisibleNodeIndexPaths()
    }

    package func visibleNodeIndexPathsDidChange(scrollDirection: ScrollDirection) {
        setNeedsUpdate()
    }

    private var ownerInterfaceState: InterfaceState {
        var state = dataSource?.interfaceState(for: self) ?? []
        if Self.applicationIsInBackground {
            state.remove(.visible)
        }
        return state
    }

    private func swapVisibleNodes() {
        for (id, node) in visibleNodes where nextVisibleNodesBuffer[id] == nil && node.isVisible {
            node.exitInterfaceState(.visible)
        }
        swap(&visibleNodes, &nextVisibleNodesBuffer)
        nextVisibleNodesBuffer.removeAll(keepingCapacity: true)
    }

    private func updateVisibleNodeIndexPaths() {
        guard let layoutSource, let dataSource,
              let delegate, delegate.rangeControllerShouldUpdateRanges(self) else { return }
        rangeUpdateCount += 1

        let map = dataSource.elementMap(for: self)
        var visibleElements = dataSource.visibleElements(for: self)
        nextVisibleNodesBuffer.removeAll(keepingCapacity: true)

        var scrollDirection = dataSource.scrollDirection(for: self)
        if scrollDirection.isEmpty {
            scrollDirection = previousScrollDirection
        }
        previousScrollDirection = scrollDirection

        if visibleElements.isEmpty {
            visibleElements = layoutSource.elements(
                forScrolling: scrollDirection,
                rangeMode: .visibleOnly,
                rangeType: .display,
                map: map
            )
            for element in visibleElements {
                let node = element.node
                nextVisibleNodesBuffer[ObjectIdentifier(node)] = node
            }
            swapVisibleNodes()
            return
        }

        let selfInterfaceState = ownerInterfaceState
        var rangeMode = currentRangeMode
        let updateRangeMode = !preservesCurrentRangeMode && contentHasBeenScrolled
        if (updateRangeMode && selfInterfaceState.contains(.visible)) || rangeMode == .unspecified {
            rangeMode = Self.rangeMode(for: selfInterfaceState, currentRangeMode: currentRangeMode)
        }

        let parametersPreload = tuningParameters(for: rangeMode, rangeType: .preload)
        let parametersDisplay = tuningParameters(for: rangeMode, rangeType: .display)
        let emptyDisplayRange = rangeMode == .lowMemory
        let equalDisplayPreload = parametersDisplay == parametersPreload
        let equalDisplayVisible = parametersDisplay == .zero && !emptyDisplayRange
        let optimizedLoadingOfBothRanges = !equalDisplayPreload && !equalDisplayVisible && !emptyDisplayRange

        membershipsBuffer.removeAll(keepingCapacity: true)
        func mark(_ elements: Set<CellElement>, _ membership: RangeMembership) {
            for element in elements {
                if let position = map.itemPosition(forCell: element) {
                    membershipsBuffer[position, default: []].insert(membership)
                }
            }
        }
        mark(visibleElements, .visible)

        if optimizedLoadingOfBothRanges {
            layoutSource.visitAllItemPositions(
                forScrolling: scrollDirection,
                rangeMode: rangeMode,
                map: map
            ) { position, inDisplay, inPreload in
                var flags: RangeMembership = []
                if inDisplay {
                    flags.insert(.display)
                }
                if inPreload {
                    flags.insert(.preload)
                }
                membershipsBuffer[position, default: []].formUnion(flags)
            }
        } else {
            let displayElements: Set<CellElement> = if emptyDisplayRange {
                []
            } else if equalDisplayVisible {
                visibleElements
            } else {
                layoutSource.elements(
                    forScrolling: scrollDirection,
                    rangeMode: rangeMode,
                    rangeType: .display,
                    map: map
                )
            }
            let preloadElements: Set<CellElement> = if equalDisplayPreload {
                displayElements
            } else if parametersPreload == .zero {
                visibleElements
            } else {
                layoutSource.elements(
                    forScrolling: scrollDirection,
                    rangeMode: rangeMode,
                    rangeType: .preload,
                    map: map
                )
            }
            mark(displayElements, .display)
            mark(preloadElements, .preload)
        }

        nextPreviousItemsBuffer.removeAll(keepingCapacity: true)
        nextPreviousItemsBuffer.reserveCapacity(membershipsBuffer.count)
        for position in membershipsBuffer.keys {
            nextPreviousItemsBuffer.append(position)
        }
        for position in allPreviousItems {
            membershipsBuffer[position, default: []].insert(.previous)
        }
        swap(&allPreviousItems, &nextPreviousItemsBuffer)

        let reverseOrder = (scrollDirection.contains(.up) && !scrollDirection.contains(.down))
            || (scrollDirection.contains(.left) && !scrollDirection.contains(.right))
        allItemsBuffer.removeAll(keepingCapacity: true)
        allItemsBuffer.reserveCapacity(membershipsBuffer.count)
        for (position, membership) in membershipsBuffer {
            allItemsBuffer.append((position: position, membership: membership, group: membership.visitGroup))
        }
        allItemsBuffer.sort { lhs, rhs in
            if lhs.group != rhs.group {
                return lhs.group < rhs.group
            }
            return reverseOrder ? lhs.position > rhs.position : lhs.position < rhs.position
        }

        currentRangeMode = rangeMode
        didUpdateCurrentRange = true
        preservesCurrentRangeMode = false

        if !rangeIsValid {
            for section in 0..<map.sectionCount {
                for item in 0..<map.itemCount(section: section) {
                    let position = ItemPosition(section: section, item: item)
                    if membershipsBuffer[position] == nil {
                        allItemsBuffer.append((position, [], RangeMembership.unvisitedGroup))
                    }
                }
            }
        }

        for (position, membership, _) in allItemsBuffer {
            let interfaceState = Self.interfaceState(
                forNodeVisible: membership.contains(.visible),
                inDisplayRange: membership.contains(.display),
                inPreloadRange: membership.contains(.preload),
                ownerInterfaceState: selfInterfaceState,
                rangeMode: rangeMode
            )
            guard let node = map.element(section: position.section, item: position.item)?.nodeIfAllocated else { continue }
            if interfaceState.contains(.visible) {
                nextVisibleNodesBuffer[ObjectIdentifier(node)] = node
            }
            if node.pendingInterfaceState != interfaceState {
                node.recursivelySetInterfaceState(interfaceState)
            }
        }

        swapVisibleNodes()

        if let debugObserver = Self.debugObserver {
            let scrollableDirections = (dataSource as? any BatchFetchingScrollView)?.scrollableDirections ?? [
                .up,
                .down,
            ]
            debugObserver.rangeController(
                self,
                didUpdateWithScrollableDirections: scrollableDirections,
                scrollDirection: scrollDirection,
                rangeMode: rangeMode,
                displayTuningParameters: parametersDisplay,
                preloadTuningParameters: parametersPreload,
                interfaceState: selfInterfaceState
            )
        }

        rangeIsValid = true
    }

    // MARK: Range mode & tuning

    nonisolated package static func rangeMode(
        for interfaceState: InterfaceState,
        currentRangeMode: LayoutRangeMode
    ) -> LayoutRangeMode {
        (!interfaceState.contains(.visible) || currentRangeMode == .unspecified) ? .minimum : .full
    }

    package func update(rangeMode: LayoutRangeMode) {
        preservesCurrentRangeMode = true
        if currentRangeMode != rangeMode {
            currentRangeMode = rangeMode
            setNeedsUpdate()
        }
    }

    package func tuningParameters(for rangeMode: LayoutRangeMode, rangeType: LayoutRangeType) -> RangeTuningParameters {
        guard rangeMode != .unspecified else { return .zero }
        return (layoutSource?.tuningParameters ?? .default)[rangeMode, rangeType]
    }

    package func setTuningParameters(
        _ parameters: RangeTuningParameters,
        for rangeMode: LayoutRangeMode,
        rangeType: LayoutRangeType
    ) {
        guard NonFatalAssertion.check(
            rangeMode != .unspecified,
            "Setting a range that is OOB for the configured tuning parameters"
        ) else {
            return
        }
        layoutSource?.tuningParameters[rangeMode, rangeType] = parameters
    }

    // MARK: Interface state helpers

    nonisolated package static func interfaceState(
        forNodeVisible visible: Bool,
        inDisplayRange: Bool,
        inPreloadRange: Bool,
        ownerInterfaceState: InterfaceState,
        rangeMode: LayoutRangeMode = .full
    ) -> InterfaceState {
        var state: InterfaceState = .measureLayout
        if ownerInterfaceState.contains(.visible) {
            if visible {
                state.formUnion([.visible, .display, .preload])
            } else {
                if inPreloadRange {
                    state.insert(.preload)
                }
                if inDisplayRange {
                    state.insert(.display)
                }
            }
        } else if visible {
            state.insert(.preload)
            if rangeMode != .lowMemory {
                state.insert(.display)
            }
        } else if inDisplayRange {
            state.insert(.preload)
        }
        return state
    }

    package static func interfaceState(for node: Node, window: UIWindow?) -> InterfaceState {
        DisplayNodeExtras.interfaceState(forDisplayNode: node, window: window)
    }

    package func clearContents() {
        exitStateForAllAllocatedNodes(.display)
    }

    package func clearPreloadedData() {
        exitStateForAllAllocatedNodes(.preload)
    }

    private func exitStateForAllAllocatedNodes(_ state: InterfaceState) {
        guard let map = dataSource?.elementMap(for: self) else { return }
        for element in map {
            if let node = element.nodeIfAllocated, node.interfaceState.contains(state) {
                node.exitInterfaceState(state)
            }
        }
    }

    package func configureContentView(_ contentView: UIView, for cellNode: CellNode) {
        guard !cellNode.shouldUseUIKitCell else { return }
        cellNode.prepareUnloadedManagedSubnodesIfNeeded()
        let view = cellNode.view
        guard view.superview !== contentView else { return }
        for subview in contentView.subviews {
            subview.removeFromSuperview()
        }
        contentView.addSubview(view)
    }

    // MARK: Memory warnings & app lifecycle

    private static func registerApplicationNotificationsIfNeeded() {
        guard !registeredApplicationNotifications else { return }
        registeredApplicationNotifications = true
        let center = NotificationCenter.default
        let handlers: [(Notification.Name, @MainActor @Sendable () -> Void)] = [
            (UIApplication.didReceiveMemoryWarningNotification, { handleMemoryWarning() }),
            (UIApplication.didEnterBackgroundNotification, { handleApplicationDidEnterBackground() }),
            (UIApplication.willEnterForegroundNotification, { handleApplicationWillEnterForeground() }),
        ]
        for (name, handler) in handlers {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated(handler)
            }
        }
    }

    package static func handleMemoryWarning() {
        for rangeController in allRangeControllers.allObjects {
            let isDisplay = rangeController.ownerInterfaceState.contains(.display)
            rangeController.update(rangeMode: isDisplay ? .visibleOnly : rangeModeForMemoryWarnings)
            rangeController.updateIfNeeded()
        }
    }

    package static func handleApplicationDidEnterBackground() {
        let rangeControllers = allRangeControllers.allObjects
        for rangeController in rangeControllers {
            let isVisible = rangeController.ownerInterfaceState.contains(.visible)
            rangeController.update(rangeMode: isVisible ? .visibleOnly : .lowMemory)
        }
        applicationIsInBackground = true
        for rangeController in rangeControllers {
            rangeController.updateIfNeeded()
        }
    }

    package static func handleApplicationWillEnterForeground() {
        let rangeControllers = allRangeControllers.allObjects
        applicationIsInBackground = false
        for rangeController in rangeControllers {
            let isVisible = rangeController.ownerInterfaceState.contains(.visible)
            rangeController.update(rangeMode: isVisible ? .minimum : .visibleOnly)
            rangeController.updateIfNeeded()
        }
    }

    // MARK: DataControllerDelegate & debugging

    package func dataController(
        _ dataController: DataController,
        update changeSet: HierarchyChangeSet,
        updates: @escaping @MainActor () -> Void
    ) {
        if changeSet.includesReloadData {
            nextVisibleNodesBuffer.removeAll(keepingCapacity: true)
            swapVisibleNodes()
        }
        rangeIsValid = false
        delegate?.rangeController(self, update: changeSet, updates: updates)
        setNeedsUpdate()
    }

    package static func layoutDebugOverlayIfNeeded() {
        debugObserver?.rangeControllerNeedsDebugLayout()
    }

    package var debugDescriptionOfRanges: String {
        var description = "<RangeController \(ObjectIdentifier(self))> allPreviousIndexPaths:\n"
        let map = dataSource?.elementMap(for: self)
        for indexPath in allPreviousItems.sorted().map(\.indexPath) {
            let state = map?.element(indexPath: indexPath)?.nodeIfAllocated?.interfaceState ?? []
            description += "indexPath \(indexPath), Visible: \(state.contains(.visible) ? 1 : 0), Display: \(state.contains(.display) ? 1 : 0), Preload: \(state.contains(.preload) ? 1 : 0)\n"
        }
        return description
    }
}
