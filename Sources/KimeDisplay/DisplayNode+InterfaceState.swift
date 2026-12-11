import KimeCore
import KimeLayout
import UIKit

extension Node: CATransactionQueueObserving {
    // MARK: Interface state

    /// The node's interface state. Any thread.
    nonisolated public var interfaceState: InterfaceState {
        withLock { storage._interfaceState }
    }

    /// The interface state pending commit when coalescing is enabled.
    nonisolated package var pendingInterfaceState: InterfaceState {
        withLock { storage._pendingInterfaceState }
    }

    /// Sets the interface state, queuing on `CATransactionQueue.shared` when coalescing is enabled.
    @MainActor package func setInterfaceState(_ newState: InterfaceState) {
        let queue = CATransactionQueue.shared
        guard queue.isEnabled else {
            applyPendingInterfaceState(newState, queueEnabled: false)
            return
        }
        let changed = withLock { () -> Bool in
            guard storage._pendingInterfaceState != newState else { return false }
            storage._pendingInterfaceState = newState
            return true
        }
        if changed {
            queue.enqueue(self)
        }
    }

    /// Whether the node is at least partially visible in a window.
    nonisolated public var isVisible: Bool {
        interfaceState.contains(.visible)
    }

    /// Whether the node is in the preload state.
    nonisolated public var isPreloading: Bool {
        interfaceState.contains(.preload)
    }

    /// Whether the node is in the display state.
    nonisolated public var isDisplaying: Bool {
        interfaceState.contains(.display)
    }

    /// Adds `state` to the interface state.
    @MainActor package func enterInterfaceState(_ state: InterfaceState) {
        guard !state.isEmpty else { return }
        performOnEveryNodeTraversingLayers { $0.setInterfaceState($0.interfaceState.union(state)) }
    }

    /// Removes `state` from the interface state.
    @MainActor package func exitInterfaceState(_ state: InterfaceState) {
        guard !state.isEmpty else { return }
        performOnEveryNodeTraversingLayers { $0.setInterfaceState($0.interfaceState.subtracting(state)) }
    }

    /// Sets the interface state on this node and every subnode.
    @MainActor package func recursivelySetInterfaceState(_ state: InterfaceState) {
        let shouldScheduleDisplay = supportsRangeManagedInterfaceState &&
            shouldScheduleDisplay(withNewInterfaceState: state)
        let queue = CATransactionQueue.shared
        recursivelySetInterfaceState(state, queue: queue, queueEnabled: queue.isEnabled)
        if shouldScheduleDisplay {
            Node.scheduleNodeForRecursiveDisplay(self)
        }
    }

    /// Single-lock-per-node traversal combining the state transition with reading the child snapshot.
    @MainActor private func recursivelySetInterfaceState(
        _ state: InterfaceState,
        queue: CATransactionQueue,
        queueEnabled: Bool
    ) {
        let traversal: (layer: CALayer?, rasterizes: Bool, subnodes: [Node])
        if queueEnabled {
            let (changed, layer, rasterizes, subnodes) = withLock { () -> (Bool, CALayer?, Bool, [Node]) in
                let changed = storage._pendingInterfaceState != state
                if changed {
                    storage._pendingInterfaceState = state
                }
                let layer = storage._layer
                let rasterizes = storage._flags.rasterizesSubtree
                let subnodes = (layer != nil && !rasterizes) ? [] : storage._subnodes
                return (changed, layer, rasterizes, subnodes)
            }
            if changed {
                queue.enqueue(self)
            }
            traversal = (layer, rasterizes, subnodes)
        } else {
            traversal = applyPendingInterfaceStateAndSnapshotChildren(state)
        }
        if let layer = traversal.layer, !traversal.rasterizes {
            for sublayer in layer.sublayers ?? [] {
                Self.recursivelySetInterfaceState(
                    in: sublayer,
                    state: state,
                    queue: queue,
                    queueEnabled: queueEnabled
                )
            }
        } else {
            for subnode in traversal.subnodes {
                subnode.recursivelySetInterfaceState(state, queue: queue, queueEnabled: queueEnabled)
            }
        }
    }

    @MainActor private static func recursivelySetInterfaceState(
        in layer: CALayer,
        state: InterfaceState,
        queue: CATransactionQueue,
        queueEnabled: Bool
    ) {
        if let node = NodeLookup.node(for: layer) {
            node.recursivelySetInterfaceState(state, queue: queue, queueEnabled: queueEnabled)
        } else {
            for sublayer in layer.sublayers ?? [] {
                recursivelySetInterfaceState(in: sublayer, state: state, queue: queue, queueEnabled: queueEnabled)
            }
        }
    }

    /// Combined state update + child snapshot for the non-coalesced `recursivelySetInterfaceState` fast path.
    @MainActor private func applyPendingInterfaceStateAndSnapshotChildren(
        _ newPendingState: InterfaceState
    ) -> (layer: CALayer?, rasterizes: Bool, subnodes: [Node]) {
        let result = withLock { () -> (
            old: InterfaceState,
            new: InterfaceState,
            autoManagesSubnodes: Bool,
            changed: Bool,
            layer: CALayer?,
            rasterizes: Bool,
            subnodes: [Node]
        ) in
            storage._pendingInterfaceState = newPendingState
            let oldState = storage._interfaceState
            let changed = newPendingState != oldState
            if changed {
                storage._interfaceState = newPendingState
                storage._preExitingInterfaceState = []
            }
            let autoManages = storage._flags.managesSubnodes
            let enteringManagedPreload = changed && autoManages
                && newPendingState.contains(.preload) && !oldState.contains(.preload)
            let layer = storage._layer
            let rasterizes = storage._flags.rasterizesSubtree
            let subnodes = (enteringManagedPreload || (layer != nil && !rasterizes)) ? [] : storage._subnodes
            return (oldState, newPendingState, autoManages, changed, layer, rasterizes, subnodes)
        }
        guard result.changed else {
            return (result.layer, result.rasterizes, result.subnodes)
        }
        runInterfaceStateTransitionHooks(
            from: result.old,
            to: result.new,
            autoManagesSubnodes: result.autoManagesSubnodes
        )
        let enteringManagedPreload = result.autoManagesSubnodes
            && result.new.contains(.preload) && !result.old.contains(.preload)
        if enteringManagedPreload {
            return withLock {
                let layer = storage._layer
                let rasterizes = storage._flags.rasterizesSubtree
                let subnodes = (layer != nil && !rasterizes) ? [] : storage._subnodes
                return (layer, rasterizes, subnodes)
            }
        }
        return (result.layer, result.rasterizes, result.subnodes)
    }

    /// Visits this node, then the nodes of its layer tree when loaded, else its subnodes.
    @MainActor func performOnEveryNodeTraversingLayers(_ body: (Node) -> Void) {
        body(self)
        let (layer, rasterizes, subnodes) = withLock {
            let layer = storage._layer
            let rasterizes = storage._flags.rasterizesSubtree
            let subnodes = (layer != nil && !rasterizes) ? [] : storage._subnodes
            return (layer, rasterizes, subnodes)
        }
        if let layer, !rasterizes {
            for sublayer in layer.sublayers ?? [] {
                Self.performOnEveryNode(in: sublayer, body)
            }
        } else {
            for subnode in subnodes {
                subnode.performOnEveryNodeTraversingLayers(body)
            }
        }
    }

    @MainActor private static func performOnEveryNode(in layer: CALayer, _ body: (Node) -> Void) {
        if let node = NodeLookup.node(for: layer) {
            node.performOnEveryNodeTraversingLayers(body)
        } else {
            for sublayer in layer.sublayers ?? [] {
                performOnEveryNode(in: sublayer, body)
            }
        }
    }

    /// Batched `clearContents()` queue flushed once per main-queue turn.
    @MainActor private static var pendingClearContentsNodes: [Node] = []
    @MainActor private static var clearContentsScheduled = false

    @MainActor private static func scheduleClearContents(for node: Node) {
        pendingClearContentsNodes.append(node)
        guard !clearContentsScheduled else { return }
        clearContentsScheduled = true
        DispatchQueue.main.asyncWithoutFlags {
            MainActor.assumeIsolated {
                clearContentsScheduled = false
                let nodes = pendingClearContentsNodes
                pendingClearContentsNodes.removeAll(keepingCapacity: true)
                for node in nodes where !node.interfaceState.contains(.display) {
                    node.clearContents()
                }
            }
        }
    }

    /// Applies pending interface state and runs transition hooks in order.
    @MainActor package func applyPendingInterfaceState(_ newPendingState: InterfaceState) {
        applyPendingInterfaceState(newPendingState, queueEnabled: CATransactionQueue.shared.isEnabled)
    }

    @MainActor private func applyPendingInterfaceState(_ newPendingState: InterfaceState, queueEnabled: Bool) {
        let transition = withLock { () -> (old: InterfaceState, new: InterfaceState, autoManagesSubnodes: Bool)? in
            if !queueEnabled {
                storage._pendingInterfaceState = newPendingState
            }
            let oldState = storage._interfaceState
            let newState = storage._pendingInterfaceState
            guard newState != oldState else { return nil }
            storage._interfaceState = newState
            storage._preExitingInterfaceState = []
            return (oldState, newState, storage._flags.managesSubnodes)
        }
        guard let (oldState, newState, autoManagesSubnodes) = transition else { return }
        runInterfaceStateTransitionHooks(
            from: oldState,
            to: newState,
            autoManagesSubnodes: autoManagesSubnodes
        )
    }

    @MainActor private func runInterfaceStateTransitionHooks(
        from oldState: InterfaceState,
        to newState: InterfaceState,
        autoManagesSubnodes: Bool
    ) {
        assert(
            !(newState.contains(.visible) && !newState.contains(.display)),
            "A visible node must be in the display state"
        )

        let nowPreload = newState.contains(.preload)
        let wasPreload = oldState.contains(.preload)
        let nowDisplay = newState.contains(.display)
        let wasDisplay = oldState.contains(.display)
        let rangeManaged = (nowPreload != wasPreload && !nowPreload) || (nowDisplay != wasDisplay)
            ? supportsRangeManagedInterfaceState
            : false

        if nowPreload != wasPreload {
            if nowPreload {
                if autoManagesSubnodes {
                    layoutIfNeeded()
                }
                didEnterPreload()
                enumerateInterfaceStateObservers { $0.didEnterPreload() }
            } else if rangeManaged {
                didExitPreload()
                enumerateInterfaceStateObservers { $0.didExitPreload() }
            }
        }

        if nowDisplay != wasDisplay {
            if rangeManaged {
                setDisplaySuspendedOnMain(!nowDisplay)
                if !nowDisplay {
                    Self.scheduleClearContents(for: self)
                }
            } else if !newState.contains(.visible), implementsDisplay {
                if nowDisplay {
                    Node.scheduleNodeForRecursiveDisplay(self)
                } else {
                    asyncLayer?.cancelAsyncDisplay()
                    Self.scheduleClearContents(for: self)
                }
            }

            if nowDisplay {
                didEnterDisplay()
                enumerateInterfaceStateObservers { $0.didEnterDisplay() }
            } else {
                didExitDisplay()
                enumerateInterfaceStateObservers { $0.didExitDisplay() }
            }
        }

        let nowVisible = newState.contains(.visible)
        if nowVisible != oldState.contains(.visible) {
            if nowVisible {
                didEnterVisible()
                enumerateInterfaceStateObservers { $0.didEnterVisible() }
            } else {
                didExitVisible()
                enumerateInterfaceStateObservers { $0.didExitVisible() }
            }
        }

        interfaceStateDidChange(newState: newState, oldState: oldState)
        enumerateInterfaceStateObservers { $0.interfaceStateDidChange(newState: newState, oldState: oldState) }
        if hasHadInterfaceStateObserversFlag.load(ordering: .relaxed) {
            let handlers = withLock { Array(storage._interfaceStateHandlers.values) }
            for handler in handlers {
                handler(newState, oldState)
            }
        }
    }

    /// `CATransactionQueueObserving`: applies the coalesced pending interface state.
    @MainActor public func prepareForCATransactionCommit() {
        applyPendingInterfaceState([])
    }

    /// Whether display should be scheduled when moving to `newInterfaceState`.
    nonisolated package func shouldScheduleDisplay(withNewInterfaceState newInterfaceState: InterfaceState) -> Bool {
        newInterfaceState.contains(.display) && !interfaceState.contains(.display)
    }

    /// Observes changes to `interfaceState` on the main actor. Cancel the returned token (or let it
    /// deallocate) to stop observing. Thread safe.
    nonisolated public func observe(
        interfaceState: @escaping @MainActor @Sendable (InterfaceState, InterfaceState) -> Void
    ) -> ObservationToken {
        let id = UUID()
        hasHadInterfaceStateObserversFlag.store(true, ordering: .relaxed)
        withLock {
            storage._flags.hasHadInterfaceStateObservers = true
            storage._interfaceStateHandlers[id] = interfaceState
        }
        return ObservationToken { [weak self] in
            self?.withLock {
                _ = self?.storage._interfaceStateHandlers.removeValue(forKey: id)
            }
        }
    }

    /// Called on the main actor right after `didLoad()`.
    nonisolated public var onLoad: (@MainActor @Sendable () -> Void)? {
        get { withLock { storage._onLoad } }
        set { withLock { storage._onLoad = newValue } }
    }

    /// Called on the main actor during `layout()`.
    nonisolated public var onLayout: (@MainActor @Sendable () -> Void)? {
        get { withLock { storage._onLayout } }
        set { withLock { storage._onLayout = newValue } }
    }

    /// Called on the main actor when this node and its subtree finish displaying.
    nonisolated public var onHierarchyDisplayFinish: (@MainActor @Sendable () -> Void)? {
        get { withLock { storage._onHierarchyDisplayFinish } }
        set { withLock { storage._onHierarchyDisplayFinish = newValue } }
    }

    /// Called on the main actor when this node enters a window hierarchy.
    nonisolated public var onEnterHierarchy: (@MainActor @Sendable () -> Void)? {
        get { withLock { storage._onEnterHierarchy } }
        set { withLock { storage._onEnterHierarchy = newValue } }
    }

    /// Called on the main actor when this node exits a window hierarchy.
    nonisolated public var onExitHierarchy: (@MainActor @Sendable () -> Void)? {
        get { withLock { storage._onExitHierarchy } }
        set { withLock { storage._onExitHierarchy = newValue } }
    }

    /// Calls `body` on each live internal observer outside the lock.
    @MainActor package func enumerateInterfaceStateObservers(_ body: (any InterfaceStateObserver) -> Void) {
        guard hasHadInterfaceStateObserversFlag.load(ordering: .relaxed) else { return }
        let observers = withLock { () -> [any InterfaceStateObserver] in
            guard storage._flags.hasHadInterfaceStateObservers else { return [] }
            return storage._interfaceStateObservers.compactMap(\.observer)
        }
        for observer in observers {
            body(observer)
        }
    }

    /// Triggers `didEnterPreload` recursively if the node is in the preload state.
    @MainActor public func setNeedsPreload() {
        if isPreloading {
            preload(recursive: true)
        }
    }

    /// Calls `didEnterPreload` on this node and optionally every subnode.
    @MainActor public func preload(recursive: Bool = true) {
        if recursive {
            performOnEveryNodeTraversingLayers { $0.didEnterPreload() }
        } else {
            didEnterPreload()
        }
    }

    /// Calls `didExitPreload` on this node and optionally every subnode to purge preloaded data.
    @MainActor public func clearPreloadedData(recursive: Bool = true) {
        if recursive {
            performOnEveryNodeTraversingLayers { $0.didExitPreload() }
        } else {
            didExitPreload()
        }
    }

    // MARK: Hierarchy state

    /// The node's hierarchy state (framework use).
    nonisolated public var hierarchyState: HierarchyState {
        get { withLock { storage._hierarchyState } }
        set {
            let oldState = withLock { () -> HierarchyState? in
                guard storage._hierarchyState != newValue else { return nil }
                let oldState = storage._hierarchyState
                storage._hierarchyState = newValue
                return oldState
            }
            guard let oldState else { return }

            if newValue.contains(.rasterized) {
                assert(
                    !isSynchronous,
                    "Node created using a view or layer block cannot be added to subtree of node with subtree rasterization enabled. Node: \(self)"
                )
            }

            if newValue.contains(.rangeManaged), !oldState.contains(.rangeManaged) {
                let supernodeState = supernode?.pendingInterfaceState ?? []
                if !supernodeState.isEmpty {
                    MainThread.perform { self.enterInterfaceState(supernodeState) }
                }
            }

            if !newValue.contains(.layoutPending), oldState.contains(.layoutPending) {
                pendingTransitionID.store(LayoutElementContext.invalidTransitionID, ordering: .relaxed)
                withLock { storage._pendingLayoutTransition = nil }
            }
        }
    }

    /// Adds `state` to this node and every subnode.
    nonisolated package func enterHierarchyState(_ state: HierarchyState) {
        guard !state.isEmpty else { return }
        hierarchyState = hierarchyState.union(state)
        Node.performOnEverySubnode(self) { $0.hierarchyState = $0.hierarchyState.union(state) }
    }

    /// Removes `state` from this node and every subnode.
    nonisolated package func exitHierarchyState(_ state: HierarchyState) {
        guard !state.isEmpty else { return }
        hierarchyState = hierarchyState.subtracting(state)
        Node.performOnEverySubnode(self) { $0.hierarchyState = $0.hierarchyState.subtracting(state) }
    }

    // MARK: Window membership

    /// Whether the view or layer is in a window.
    nonisolated public var isInHierarchy: Bool {
        withLock { storage._flags.isInHierarchy }
    }

    /// Called by the view/layer when moving into a window.
    @MainActor package func enterHierarchy() {
        assert(!withLock { storage._flags.isEnteringHierarchy }, "Should not cause recursive __enterHierarchy")

        instanceLock.lock()
        let shouldEnter = !storage._flags.isInHierarchy
            && storage._flags.visibilityNotificationsDisabled == 0
            && !storage._hierarchyState.contains(.transitioningSupernodes)
        if shouldEnter {
            storage._flags.isEnteringHierarchy = true
            storage._flags.isInHierarchy = true
            let nodeView = storage._view as? NodeView
            let children = storage._subnodes

            instanceLock.unlock()
            nodeView?.isInHierarchyCached = true
            willEnterHierarchy()
            for subnode in children {
                subnode.enterHierarchy()
            }
            instanceLock.lock()

            storage._flags.isEnteringHierarchy = false

            if let layer = storage._layer, layer.contents == nil,
               lockedImplementsDisplay || isSynchronous {
                instanceLock.unlock()
                layer.setNeedsDisplay()
                showPlaceholderOnEnteringHierarchy(in: layer)
                instanceLock.lock()
            }
        }
        instanceLock.unlock()

        didEnterHierarchy()
    }

    /// Called by the view/layer when leaving a window.
    @MainActor package func exitHierarchy() {
        assert(!withLock { storage._flags.isExitingHierarchy }, "Should not cause recursive __exitHierarchy")

        instanceLock.lock()
        let shouldExit = storage._flags.isInHierarchy
            && storage._flags.visibilityNotificationsDisabled == 0
            && !storage._hierarchyState.contains(.transitioningSupernodes)
        if shouldExit {
            storage._flags.isExitingHierarchy = true
            storage._flags.isInHierarchy = false
            let nodeView = storage._view as? NodeView
            let children = storage._subnodes

            instanceLock.unlock()
            nodeView?.isInHierarchyCached = false
            didExitHierarchy()
            for subnode in children {
                subnode.exitHierarchy()
            }
            instanceLock.lock()

            storage._flags.isExitingHierarchy = false
        }
        instanceLock.unlock()
    }

    @MainActor func baseWillEnterHierarchy() {
        assert(
            withLock { storage._flags.isEnteringHierarchy },
            "You should never call willEnterHierarchy directly. Appearance is automatically managed by Node"
        )
        assert(
            !withLock { storage._flags.isExitingHierarchy },
            "Node inconsistency. enterHierarchy and exitHierarchy are mutually exclusive"
        )

        let queueEnabled = CATransactionQueue.shared.isEnabled
        let (isRangeManaged, restoredState) = withLock { () -> (Bool, InterfaceState) in
            let rangeManaged = storage._hierarchyState.contains(.rangeManaged)
            guard rangeManaged, queueEnabled else { return (rangeManaged, []) }
            let state = storage._preExitingInterfaceState
            if !state.isEmpty {
                storage._preExitingInterfaceState = []
            }
            return (true, state)
        }
        if !isRangeManaged {
            setInterfaceState(.inHierarchy)
        } else if !restoredState.isEmpty {
            setInterfaceState(restoredState)
        }
    }

    @MainActor func baseDidExitHierarchy() {
        assert(
            withLock { storage._flags.isExitingHierarchy },
            "You should never call didExitHierarchy directly. Appearance is automatically managed by Node"
        )
        assert(
            !withLock { storage._flags.isEnteringHierarchy },
            "Node inconsistency. enterHierarchy and exitHierarchy are mutually exclusive"
        )

        enumerateInterfaceStateObservers { $0.didExitHierarchy() }
        let queueEnabled = CATransactionQueue.shared.isEnabled
        let (handler, isRangeManaged, pendingVisible, newState) = withLock {
            () -> ((@MainActor @Sendable () -> Void)?, Bool, Bool, InterfaceState) in
            let handler = storage._onExitHierarchy
            let rangeManaged = storage._hierarchyState.contains(.rangeManaged)
            guard rangeManaged else { return (handler, false, false, []) }
            let pending = storage._pendingInterfaceState
            let visible = pending.contains(.visible)
            if visible, queueEnabled {
                storage._preExitingInterfaceState = pending
                let shouldExit = !storage._flags.isInHierarchy
                return (handler, true, shouldExit, shouldExit ? pending.subtracting(.visible) : [])
            }
            return (handler, true, visible, [])
        }
        handler?()

        if !isRangeManaged {
            setInterfaceState([])
            return
        }

        guard pendingVisible else { return }
        if queueEnabled {
            setInterfaceState(newState)
        } else {
            DispatchQueue.main.asyncWithoutFlags {
                MainActor.assumeIsolated {
                    let (isStillInHierarchy, isVisible, nextState) = self.withLock {
                        let pending = self.storage._pendingInterfaceState
                        self.storage._preExitingInterfaceState = pending
                        return (
                            self.storage._flags.isInHierarchy,
                            pending.contains(.visible),
                            pending.subtracting(.visible)
                        )
                    }
                    if !isStillInHierarchy, isVisible {
                        self.setInterfaceState(nextState)
                    }
                }
            }
        }
    }

    // MARK: Visibility notification suppression

    /// Whether this node suppresses hierarchy notifications.
    nonisolated package var visibilityNotificationsDisabled: Bool {
        withLock { storage._flags.visibilityNotificationsDisabled > 0 }
    }

    /// Whether this node or a supernode suppresses them (via `.transitioningSupernodes`).
    nonisolated package var selfOrParentHasVisibilityNotificationsDisabled: Bool {
        withLock { storage._hierarchyState.contains(.transitioningSupernodes) }
    }

    nonisolated private static let maxVisibilityIncrement = (1 << 4) - 1

    /// Nested disable; the first call enters `.transitioningSupernodes` on the subtree.
    nonisolated package func incrementVisibilityNotificationsDisabled() {
        let becameDisabled = withLock { () -> Bool in
            assert(
                storage._flags.visibilityNotificationsDisabled < Self.maxVisibilityIncrement,
                "Oops, too many increments of the visibility notifications API"
            )
            if storage._flags.visibilityNotificationsDisabled < Self.maxVisibilityIncrement {
                storage._flags.visibilityNotificationsDisabled += 1
            }
            return storage._flags.visibilityNotificationsDisabled == 1
        }
        if becameDisabled {
            enterHierarchyState(.transitioningSupernodes)
        }
    }

    /// Nested enable; the last call exits `.transitioningSupernodes`.
    nonisolated package func decrementVisibilityNotificationsDisabled() {
        let becameEnabled = withLock { () -> Bool in
            assert(storage._flags.visibilityNotificationsDisabled > 0, "Can't decrement past 0")
            if storage._flags.visibilityNotificationsDisabled > 0 {
                storage._flags.visibilityNotificationsDisabled -= 1
            }
            return storage._flags.visibilityNotificationsDisabled == 0
        }
        if becameEnabled {
            exitHierarchyState(.transitioningSupernodes)
        }
    }

    // MARK: View controller support (used by KimeControllers)

    /// Whether this is a node view controller's root node.
    nonisolated package var isViewControllerRoot: Bool {
        get { withLock { storage._flags.isViewControllerRoot } }
        set { withLock { storage._flags.isViewControllerRoot = newValue } }
    }

    /// Safe area insets set by the owning view controller, or computed from the parent.
    nonisolated package var fallbackSafeAreaInsets: UIEdgeInsets {
        get { withLock { storage._fallbackSafeAreaInsets } }
        set {
            let (needsUpdate, updatesLayoutMargins) = withLock { () -> (Bool, Bool) in
                guard storage._fallbackSafeAreaInsets != newValue else { return (false, false) }
                storage._fallbackSafeAreaInsets = newValue
                let layerBacked = storage._flags.layerBacked
                return (layerBacked, layerBacked && storage._flags.fallbackInsetsLayoutMarginsFromSafeArea)
            }
            guard needsUpdate else { return }
            MainThread.perform {
                self.safeAreaInsetsDidChange()
                if updatesLayoutMargins {
                    self.layoutMarginsDidChange()
                }
            }
        }
    }

    /// Whether layout is redone automatically on `safeAreaInsetsDidChange`. Default false.
    nonisolated public var relayoutsOnSafeAreaChange: Bool {
        get { withLock { storage._flags.relayoutsOnSafeAreaChange } }
        set { withLock { storage._flags.relayoutsOnSafeAreaChange = newValue } }
    }

    /// Whether layout is redone automatically on `layoutMarginsDidChange`. Default false.
    nonisolated public var relayoutsOnLayoutMarginsChange: Bool {
        get { withLock { storage._flags.relayoutsOnLayoutMarginsChange } }
        set { withLock { storage._flags.relayoutsOnLayoutMarginsChange = newValue } }
    }
}
