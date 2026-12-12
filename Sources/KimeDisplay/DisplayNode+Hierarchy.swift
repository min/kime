import KimeCore
import KimeLayout
import UIKit

/// Hierarchy changes before loading may run on any thread; UIKit view/layer changes run on main.
extension Node {
    // MARK: Subnodes

    /// The receiver's immediate subnodes, in drawing order. Any thread.
    nonisolated public var subnodes: [Node] {
        withLock { storage._subnodes }
    }

    /// The receiver's supernode. Any thread.
    nonisolated public var supernode: Node? {
        withLock { storage._supernode }
    }

    /// Adds `subnode` on top of the other subnodes. Any thread before load; main after load.
    nonisolated public func add(subnode: Node) {
        assertThreadAffinity()
        if subnode === self || subnode.supernode === self {
            return
        }
        let (subnodeIndex, sublayerIndex) = withLock {
            (storage._subnodes.count, storage._layer?.sublayers?.count ?? 0)
        }
        insertSubnode(
            subnode,
            atSubnodeIndex: subnodeIndex,
            sublayerIndex: sublayerIndex,
            removing: nil,
            appending: true
        )
    }

    /// Inserts `subnode` just below `below`.
    nonisolated public func insert(subnode: Node, below: Node) {
        insertSubnode(subnode, relativeTo: below, above: false)
    }

    /// Inserts `subnode` just above `above`.
    nonisolated public func insert(subnode: Node, above: Node) {
        insertSubnode(subnode, relativeTo: above, above: true)
    }

    nonisolated private func insertSubnode(_ subnode: Node, relativeTo reference: Node, above: Bool) {
        assertThreadAffinity()
        let relation = above ? "above" : "below"
        guard NonFatalAssertion.check(reference.supernode === self, "Node to insert \(relation) must be a subnode") else {
            return
        }
        let indexes = withLock { () -> (subnode: Int, sublayer: Int?)? in
            guard var refSubnodeIndex = storage._subnodes.firstIndex(where: { $0 === reference }) else { return nil }
            var refSublayerIndex: Int?
            if !lockedSubtreeIsRasterized {
                if let layer = storage._layer {
                    guard let index = layer.sublayers?.firstIndex(where: { $0 === reference.storageLayer }) else {
                        assertionFailure("Reference node is a subnode of self, but missing from sublayers")
                        return nil
                    }
                    refSublayerIndex = index
                }
                if subnode.supernode === self {
                    if let current = storage._subnodes.firstIndex(where: { $0 === subnode }),
                       above ? current <= refSubnodeIndex : current < refSubnodeIndex {
                        refSubnodeIndex -= 1
                    }
                    if let layer = storage._layer, let sublayerIndex = refSublayerIndex,
                       let current = layer.sublayers?.firstIndex(where: { $0 === subnode.storageLayer }),
                       above ? current <= sublayerIndex : current < sublayerIndex {
                        refSublayerIndex = sublayerIndex - 1
                    }
                }
            }
            return (refSubnodeIndex, refSublayerIndex)
        }
        guard let indexes else { return }
        let offset = above ? 1 : 0
        insertSubnode(
            subnode,
            atSubnodeIndex: indexes.subnode + offset,
            sublayerIndex: indexes.sublayer.map { $0 + offset } ?? NSNotFound,
            removing: nil
        )
    }

    /// Inserts `subnode` at `index` in `subnodes` (`0...subnodes.count`).
    nonisolated public func insert(subnode: Node, index: Int) {
        assertThreadAffinity()
        let sublayerIndex = withLock { () -> Int?? in
            guard NonFatalAssertion.check(
                index >= 0 && index <= storage._subnodes.count,
                "Cannot insert a subnode at index \(index). Count is \(storage._subnodes.count)"
            ) else { return .none }
            var sublayerIndex: Int?
            if !lockedSubtreeIsRasterized, let layer = storage._layer {
                if index == 0 {
                    sublayerIndex = 0
                } else if storage._subnodes.indices.contains(index - 1) {
                    let previous = storage._subnodes[index - 1]
                    sublayerIndex = layer.sublayers?.firstIndex(where: { $0 === previous.storageLayer }).map { $0 + 1 }
                }
            }
            return .some(sublayerIndex)
        }
        guard case .some(let sublayerIndex) = sublayerIndex else { return }
        insertSubnode(subnode, atSubnodeIndex: index, sublayerIndex: sublayerIndex ?? NSNotFound, removing: nil)
    }

    /// Replaces `subnode` with `replacement` at the same index.
    nonisolated public func replace(subnode: Node, replacement: Node) {
        assertThreadAffinity()
        guard NonFatalAssertion.check(subnode.supernode === self, "Old Subnode to replace must be a subnode") else {
            return
        }
        let indexes = withLock { () -> (subnode: Int, sublayer: Int)? in
            guard let subnodeIndex = storage._subnodes.firstIndex(where: { $0 === subnode }) else { return nil }
            var sublayerIndex = NSNotFound
            if !lockedSubtreeIsRasterized, let layer = storage._layer {
                guard let index = layer.sublayers?.firstIndex(where: { $0 === subnode.storageLayer }) else {
                    assertionFailure("Old subnode is a subnode of self, but missing from sublayers")
                    return nil
                }
                sublayerIndex = index
            }
            return (subnodeIndex, sublayerIndex)
        }
        guard let indexes else { return }
        insertSubnode(replacement, atSubnodeIndex: indexes.subnode, sublayerIndex: indexes.sublayer, removing: subnode)
    }

    /// Removes this node (and its view/layer) from its supernode.
    nonisolated public func removeFromSupernode() {
        assertThreadAffinity()
        moveLock.withLock {
            while true {
                if let detached = detach(fromExpectedSupernode: supernode) {
                    finishRemoval(from: detached.supernode, view: detached.view, layer: detached.layer)
                    return
                }
            }
        }
    }

    /// Removes this node only if its supernode is `supernode`.
    nonisolated package func removeFromSupernode(ifEqualTo supernode: Node) {
        assertThreadAffinity()
        moveLock.withLock {
            guard let detached = detach(fromExpectedSupernode: supernode) else { return }
            finishRemoval(from: detached.supernode, view: detached.view, layer: detached.layer)
        }
    }

    nonisolated private func detach(fromExpectedSupernode expected: Node?) -> Detached? {
        var locks: [any Locking] = [self]
        if let expected {
            locks.append(expected)
        }
        return LockSet.withLocks(locks) { () -> Detached? in
            guard storage._supernode === expected else { return nil }
            if let expected {
                expected.storage._subnodes.removeAll { $0 === self }
                storage._supernode = nil
            }
            return Detached(supernode: expected, view: storage._view, layer: storage._layer)
        }
    }

    nonisolated private func finishRemoval(from oldSupernode: Node?, view: UIView?, layer: CALayer?) {
        if let oldSupernode {
            didChangeSupernode(from: oldSupernode, to: nil)
        }
        if let view {
            MainActor.assumeIsolated { view.removeFromSuperview() }
        } else if let layer {
            layer.removeFromSuperlayer()
        }
    }

    /// Core insertion: validates, updates parent/child state atomically under `LockSet`, propagates state/traits,
    /// and inserts the view/layer when loaded. `sublayerIndex` is `NSNotFound` when unknown.
    nonisolated package func insertSubnode(
        _ subnode: Node,
        atSubnodeIndex subnodeIndex: Int,
        sublayerIndex: Int,
        removing oldSubnode: Node?,
        appending: Bool = false
    ) {
        assertThreadAffinity()
        subnode.assertThreadAffinity()
        guard NonFatalAssertion.check(subnode !== self, "Cannot insert self as subnode") else { return }
        guard NonFatalAssertion.check(subnodeIndex != NSNotFound, "Try to insert node on an index that was not found") else { return }
        guard NonFatalAssertion.check(
            !(isLayerBacked && !subnode.isLayerBacked),
            "Cannot add a view-backed node as a subnode of a layer-backed node. Supernode: \(self), subnode: \(subnode)"
        ) else { return }

        let isRasterized = withLock { lockedSubtreeIsRasterized }
        guard NonFatalAssertion.check(
            !(isRasterized && subnode.isLoaded),
            "Cannot add loaded node \(ObjectDescription.tiny(subnode)) to rasterized subtree of node \(ObjectDescription.tiny(self))"
        ) else { return }

        let oldParent = subnode.supernode
        let disableNotifications = Self.shouldDisableNotificationsForMovingBetweenParents(from: oldParent, to: self)
        if disableNotifications {
            subnode.incrementVisibilityNotificationsDisabled()
        }
        defer {
            assert(
                disableNotifications == Self.shouldDisableNotificationsForMovingBetweenParents(
                    from: oldParent,
                    to: self
                ),
                "Invariant violated"
            )
            if disableNotifications {
                subnode.decrementVisibilityNotificationsDisabled()
            }
        }

        func body() {
            if subnode.isLoaded {
                if !appending {
                    let count = withLock { storage._subnodes.count }
                    if let failure = Self.indexCheck(
                        subnodeIndex,
                        count: count,
                        isExistingSubnode: subnode.supernode === self
                    ) {
                        reportIndexFailure(failure, subnode: subnode, subnodeIndex: subnodeIndex)
                        return
                    }
                }
                subnode.removeFromSupernode()
            }

            var step: StructuralStep
            repeat {
                step = performInsertion(of: subnode, at: subnodeIndex, removing: oldSubnode, appending: appending)
            } while step == .retry
            let moved: Detached, removed: Detached?
            switch step {
            case .inserted(let movedSubnode, let removedOldSubnode):
                moved = movedSubnode
                removed = removedOldSubnode
            case .indexOutOfBounds, .existingSubnodeOutOfBounds:
                reportIndexFailure(step, subnode: subnode, subnodeIndex: subnodeIndex)
                return
            case .retry, .alreadySubnode:
                return
            }

            if moved.supernode != nil || moved.view != nil || moved.layer != nil {
                subnode.finishRemoval(from: moved.supernode, view: moved.view, layer: moved.layer)
            }
            if let removed, let oldSubnode {
                oldSubnode.finishRemoval(from: self, view: removed.view, layer: removed.layer)
            }

            subnode.didChangeSupernode(from: nil, to: self)

            if isRasterized {
                if isInHierarchy {
                    MainActor.assumeIsolated { subnode.enterHierarchy() }
                }
            } else if isLoaded {
                MainActor.assumeIsolated { insertSubnodeSubviewOrSublayer(subnode, at: sublayerIndex) }
            }
        }
        if let oldSubnode, oldSubnode !== subnode {
            LockSet.withLocks([subnode.moveLock, oldSubnode.moveLock], body)
        } else {
            subnode.moveLock.withLock(body)
        }
    }

    private struct Detached {
        var supernode: Node?
        var view: UIView?
        var layer: CALayer?
    }

    private enum StructuralStep: Equatable {
        case retry
        case alreadySubnode
        case indexOutOfBounds(count: Int)
        case existingSubnodeOutOfBounds
        case inserted(moved: Detached, removedOldSubnode: Detached?)

        static func == (lhs: Self, rhs: Self) -> Bool {
            switch (lhs, rhs) {
            case (.retry, .retry), (.alreadySubnode, .alreadySubnode): true
            default: false
            }
        }
    }

    nonisolated private static func indexCheck(
        _ subnodeIndex: Int,
        count: Int,
        isExistingSubnode: Bool
    ) -> StructuralStep? {
        guard subnodeIndex >= 0, subnodeIndex <= count else { return .indexOutOfBounds(count: count) }
        return (isExistingSubnode && subnodeIndex >= count) ? .existingSubnodeOutOfBounds : nil
    }

    nonisolated private func reportIndexFailure(_ failure: StructuralStep, subnode: Node, subnodeIndex: Int) {
        switch failure {
        case .indexOutOfBounds(let count):
            NonFatalAssertion.check(false, "Cannot insert a subnode at index \(subnodeIndex). Count is \(count)")
        case .existingSubnodeOutOfBounds:
            NonFatalAssertion.check(
                false,
                "node \(subnode) is already a subnode of \(self). index \(subnodeIndex) will be out of bounds once we call removeFromSupernode. This can be caused by using managesSubnodes while also calling addSubnode explicitly."
            )
        default:
            break
        }
    }

    nonisolated private func performInsertion(
        of subnode: Node,
        at subnodeIndex: Int,
        removing oldSubnode: Node?,
        appending: Bool
    ) -> StructuralStep {
        let expectedSupernode = subnode.supernode
        func step() -> StructuralStep {
            guard subnode.storage._supernode === expectedSupernode else { return .retry }
            if appending && expectedSupernode === self {
                return .alreadySubnode
            }
            if !appending, let failure = Self.indexCheck(
                subnodeIndex,
                count: storage._subnodes.count,
                isExistingSubnode: expectedSupernode === self
            ) {
                return failure
            }

            if let expectedSupernode {
                expectedSupernode.storage._subnodes.removeAll { $0 === subnode }
                subnode.storage._supernode = nil
            }
            let moved = Detached(
                supernode: expectedSupernode,
                view: subnode.storage._view,
                layer: subnode.storage._layer
            )

            var removed: Detached?
            if let oldSubnode, oldSubnode !== subnode, oldSubnode.storage._supernode === self {
                storage._subnodes.removeAll { $0 === oldSubnode }
                oldSubnode.storage._supernode = nil
                removed = Detached(supernode: self, view: oldSubnode.storage._view, layer: oldSubnode.storage._layer)
            }

            let index = appending ? storage._subnodes.count : min(subnodeIndex, storage._subnodes.count)
            storage._subnodes.insert(subnode, at: index)
            subnode.storage._supernode = self
            return .inserted(moved: moved, removedOldSubnode: removed)
        }
        // Fast path: two distinct nodes take both locks in identity order without allocating `[any Locking]`.
        let extraSuper = expectedSupernode != nil && expectedSupernode !== self && expectedSupernode !== subnode
        let extraOld = oldSubnode != nil && oldSubnode !== self && oldSubnode !== subnode
            && oldSubnode !== expectedSupernode
        if !extraSuper, !extraOld {
            let (first, second) = ObjectIdentifier(self) < ObjectIdentifier(subnode) ? (self, subnode) : (subnode, self)
            return first.withLock { second.withLock(step) }
        }
        var locks: [any Locking] = [self, subnode]
        if let expectedSupernode, extraSuper {
            locks.append(expectedSupernode)
        }
        if let oldSubnode, extraOld {
            locks.append(oldSubnode)
        }
        return LockSet.withLocks(locks, step)
    }

    nonisolated private static func shouldDisableNotificationsForMovingBetweenParents(
        from: Node?,
        to: Node?
    ) -> Bool {
        guard let from, let to, !from.isSynchronous, !to.isSynchronous else { return false }
        return from.isInHierarchy == to.isInHierarchy
    }

    /// Whether the subtree is rasterized. Caller holds the node's lock.
    nonisolated var lockedSubtreeIsRasterized: Bool {
        storage._flags.rasterizesSubtree || storage._hierarchyState.contains(.rasterized)
    }

    /// The loaded layer (lock taken; nil before load).
    nonisolated var storageLayer: CALayer? {
        withLock { storage._layer }
    }

    @MainActor private func insertSubnodeSubviewOrSublayer(_ subnode: Node, at index: Int) {
        assert(isLoaded, "insertSubnodeSubviewOrSublayer should never be called before our own view is created")
        guard index != NSNotFound else {
            assertionFailure("Try to insert node on an index that was not found")
            return
        }
        let (view, layer) = withLock { (storage._view, storage._layer) }
        if let view, !subnode.isLayerBacked, !isLayerBacked {
            view.insertSubview(subnode.view, at: index)
        } else if let layer {
            layer.insertSublayer(subnode.layer, at: UInt32(clamping: index))
        }
    }

    /// Sets the weak supernode and enters/exits the supernode's propagated hierarchy state.
    nonisolated package func setSupernode(_ newSupernode: Node?) {
        let oldSupernode = withLock { () -> Node?? in
            guard storage._supernode !== newSupernode else { return .none }
            let old = storage._supernode
            storage._supernode = newSupernode
            return .some(old)
        }
        guard case .some(let oldSupernode) = oldSupernode else { return }
        didChangeSupernode(from: oldSupernode, to: newSupernode)
    }

    nonisolated private func didChangeSupernode(from oldSupernode: Node?, to newSupernode: Node?) {
        var stateToEnterOrExit = (newSupernode ?? oldSupernode)?.hierarchyState ?? []
        let parentWasOrIsRasterized = (newSupernode ?? oldSupernode)?.rasterizesSubtree ?? false
        if parentWasOrIsRasterized {
            stateToEnterOrExit.insert(.rasterized)
        }

        if let newSupernode {
            propagateTraitCollection(newSupernode.traitCollection)
            if !parentWasOrIsRasterized, newSupernode.isLoaded {
                MainActor.assumeIsolated { _ = self.layer }
            }
            enterHierarchyState(stateToEnterOrExit)
            if stateToEnterOrExit.contains(.layoutPending) {
                let pendingTransitionID = newSupernode.pendingTransitionID.load(ordering: .relaxed)
                if pendingTransitionID != LayoutElementContext.invalidTransitionID {
                    self.pendingTransitionID.store(pendingTransitionID, ordering: .relaxed)
                    Node.performOnEverySubnode(self) { node in
                        node.pendingTransitionID.store(pendingTransitionID, ordering: .relaxed)
                    }
                }
            }
        } else {
            stateToEnterOrExit.insert(.layoutPending)
            exitHierarchyState(stateToEnterOrExit)
            if parentWasOrIsRasterized, withLock({ storage._flags.isInHierarchy }) {
                MainActor.assumeIsolated { exitHierarchy() }
            }
        }
    }

    /// Calls `body` on every node below `node` (depth first, pre-order).
    nonisolated static func performOnEverySubnode(_ node: Node, _ body: (Node) -> Void) {
        for subnode in node.subnodes {
            body(subnode)
            performOnEverySubnode(subnode, body)
        }
    }

    /// Single-lock check used by `NodeView.willMove(toSuperview:)` / `didMoveToSuperview()`.
    @MainActor package func matchesLoadedSuperview(_ superview: UIView) -> Bool {
        withLock {
            guard storage._layer != nil else { return false }
            return storage._flags.layerBacked ? storage._layer === superview.layer : storage._view === superview
        }
    }

    /// Batch fast path for `.commitInitial` attaching unloaded parentless subnodes to an unloaded parent.
    @MainActor package func insertInitialManagedSubnodes(from sublayouts: [ComputedLayout]) {
        var candidates: [Node] = []
        candidates.reserveCapacity(sublayouts.count)
        for sublayout in sublayouts {
            if let subnode = sublayout.element as? Node {
                candidates.append(subnode)
            } else {
                assertionFailure(
                    "Node was deallocated before it was added to a subnode, or a sublayout is not a node."
                )
            }
        }
        guard !candidates.isEmpty else { return }

        let parentSnapshot = withLock { () -> (
            canFastPath: Bool,
            isLoaded: Bool,
            layerBacked: Bool,
            hierarchyState: HierarchyState,
            traits: TraitCollection
        ) in
            let canFastPath = storage._subnodes.isEmpty
                && !lockedSubtreeIsRasterized
                && !storage._hierarchyState.contains(.layoutPending)
            return (
                canFastPath,
                storage._layer != nil,
                storage._flags.layerBacked,
                storage._hierarchyState,
                storage._traitCollection
            )
        }

        if parentSnapshot.canFastPath {
            var allEligible = true
            var seen = Set<ObjectIdentifier>(minimumCapacity: candidates.count)
            for subnode in candidates {
                guard seen.insert(ObjectIdentifier(subnode)).inserted else {
                    allEligible = false
                    break
                }
                let ok = subnode.withLock {
                    subnode !== self
                        && subnode.storage._supernode == nil
                        && subnode.storage._layer == nil
                        && subnode.storage._hierarchyState.isEmpty
                        && !(parentSnapshot.layerBacked && !subnode.storage._flags.layerBacked)
                }
                if !ok {
                    allEligible = false
                    break
                }
            }

            if allEligible {
                let insertedLoaded: Bool? = withLock {
                    guard storage._subnodes.isEmpty, !lockedSubtreeIsRasterized else {
                        return nil
                    }
                    storage._subnodes = candidates
                    for subnode in candidates {
                        subnode.withLock { subnode.storage._supernode = self }
                    }
                    return storage._layer != nil
                }
                if let isLoaded = insertedLoaded {
                    let hasState = !parentSnapshot.hierarchyState.isEmpty
                    for subnode in candidates {
                        subnode.propagateTraitCollection(parentSnapshot.traits)
                        if hasState {
                            subnode.enterHierarchyState(parentSnapshot.hierarchyState)
                        }
                    }
                    if isLoaded {
                        addSubnodeViewsAndLayers()
                    }
                    return
                }
            }
        }

        for (index, subnode) in candidates.enumerated() {
            insert(subnode: subnode, index: index)
        }
    }

    /// Adds every subnode's view/layer to this node's view/layer after load.
    @MainActor package func addSubnodeViewsAndLayers() {
        let (subnodes, view, layer, layerBacked) = withLock {
            (storage._subnodes, storage._view, storage._layer, storage._flags.layerBacked)
        }
        guard !subnodes.isEmpty else { return }
        for subnode in subnodes {
            let backing = subnode.loadAndGetBacking()
            if let view, !layerBacked, !backing.layerBacked, let subview = backing.view {
                if let displayView = subview as? NodeView {
                    displayView.isAddingToSupernodeView = true
                    view.addSubview(displayView)
                    displayView.isAddingToSupernodeView = false
                } else {
                    view.addSubview(subview)
                }
            } else if let layer, let sublayer = backing.layer {
                layer.addSublayer(sublayer)
            }
        }
    }

    // MARK: Coordinate conversion

    /// Converts `point` from this node's bounds to `target`'s; `nil` converts to the window.
    nonisolated public func convert(point: CGPoint, target: Node?) -> CGPoint {
        assertThreadAffinity()
        if target == nil, isLoaded {
            return MainActor.assumeIsolated { convertWithWindow(point) { $0.convert(point, to: $1) } }
        }
        return point.applying(convertTransform(other: target, toOther: true))
    }

    /// Converts `point` from `source`'s bounds to this node's; `nil` converts from the window.
    nonisolated public func convert(point: CGPoint, source: Node?) -> CGPoint {
        assertThreadAffinity()
        if source == nil, isLoaded {
            return MainActor.assumeIsolated { convertWithWindow(point) { $0.convert(point, from: $1) } }
        }
        return point.applying(convertTransform(other: source, toOther: false))
    }

    /// Converts `rect` from this node's bounds to `target`'s.
    nonisolated public func convert(rect: CGRect, target: Node?) -> CGRect {
        assertThreadAffinity()
        if target == nil, isLoaded {
            return MainActor.assumeIsolated { convertWithWindow(rect) { $0.convert(rect, to: $1) } }
        }
        return rect.applying(convertTransform(other: target, toOther: true))
    }

    /// Converts `rect` from `source`'s bounds to this node's.
    nonisolated public func convert(rect: CGRect, source: Node?) -> CGRect {
        assertThreadAffinity()
        if source == nil, isLoaded {
            return MainActor.assumeIsolated { convertWithWindow(rect) { $0.convert(rect, from: $1) } }
        }
        return rect.applying(convertTransform(other: source, toOther: false))
    }

    @MainActor private func convertWithWindow<T>(_ value: T, _ convert: (CALayer, CALayer) -> T) -> T {
        let layer = layer
        guard let window = Self.window(of: layer) else { return value }
        return convert(layer, window.layer)
    }

    nonisolated private func convertTransform(other: Node?, toOther: Bool) -> CGAffineTransform {
        let other = other ?? DisplayNodeExtras.ultimateParent(of: self)
        let transform = toOther ? Self.transform(from: self, to: other) : Self.transform(from: other, to: self)
        return CATransform3DGetAffineTransform(transform)
    }

    /// Converts from the node's coordinates to `ancestor` using bounds, position, and anchor point.
    nonisolated package func transform(toAncestor ancestor: Node) -> CATransform3D {
        var transform = CATransform3DIdentity
        var currentNode: Node = self
        while let supernode = currentNode.supernode {
            if currentNode === ancestor {
                return transform
            }
            let anchorPoint = currentNode.anchorPoint
            let bounds = currentNode.bounds
            let position = currentNode.position
            let origin = CGPoint(
                x: position.x - bounds.size.width * anchorPoint.x,
                y: position.y - bounds.size.height * anchorPoint.y
            )
            transform = CATransform3DTranslate(transform, origin.x - bounds.origin.x, origin.y - bounds.origin.y, 0)
            currentNode = supernode
        }
        return transform
    }

    nonisolated private static func transform(from reference: Node, to target: Node) -> CATransform3D {
        let ancestor = DisplayNodeExtras.findClosestCommonAncestor(reference, target)
        assert(ancestor != nil, "Could not find a common ancestor between node1: \(reference) and node2: \(target)")
        guard let ancestor else { return CATransform3DIdentity }
        let transformToGlobal = reference.transform(toAncestor: ancestor)
        let transformToLocal = CATransform3DInvert(target.transform(toAncestor: ancestor))
        return CATransform3DConcat(transformToGlobal, transformToLocal)
    }

    @MainActor static func window(of layer: CALayer) -> UIWindow? {
        var current: CALayer? = layer
        while let candidate = current {
            if let view = candidate.delegate as? UIView {
                return (view as? UIWindow) ?? view.window
            }
            current = candidate.superlayer
        }
        return nil
    }
}

public extension UIView {
    /// Adds `subnode`'s view (or layer, if layer-backed) as a subview/sublayer.
    func add(subnode: Node) {
        if subnode.isLayerBacked {
            layer.add(subnode: subnode)
        } else if let selfNode = NodeLookup.node(for: self) {
            selfNode.add(subnode: subnode)
        } else {
            if subnode.supernode != nil {
                subnode.removeFromSupernode()
            }
            addSubview(subnode.view)
        }
    }
}

public extension CALayer {
    /// Adds `subnode`'s layer as a sublayer.
    @MainActor func add(subnode: Node) {
        if let selfNode = NodeLookup.node(for: self) {
            selfNode.add(subnode: subnode)
        } else {
            if subnode.supernode != nil {
                subnode.removeFromSupernode()
            }
            addSublayer(subnode.layer)
        }
    }
}

public extension Node {
    nonisolated func addSubnode(_ node: Node) {
        add(subnode: node)
    }

    nonisolated func insertSubnode(_ node: Node, at index: Int) {
        insert(subnode: node, index: index)
    }

    nonisolated func insertSubnode(_ node: Node, above sibling: Node) {
        insert(subnode: node, above: sibling)
    }

    nonisolated func insertSubnode(_ node: Node, below sibling: Node) {
        insert(subnode: node, below: sibling)
    }

    nonisolated func replaceSubnode(_ node: Node, with replacement: Node) {
        replace(subnode: node, replacement: replacement)
    }

    nonisolated func convert(_ point: CGPoint, to node: Node?) -> CGPoint {
        convert(point: point, target: node)
    }

    nonisolated func convert(_ point: CGPoint, from node: Node?) -> CGPoint {
        convert(point: point, source: node)
    }

    nonisolated func convert(_ rect: CGRect, to node: Node?) -> CGRect {
        convert(rect: rect, target: node)
    }

    nonisolated func convert(_ rect: CGRect, from node: Node?) -> CGRect {
        convert(rect: rect, source: node)
    }
}
