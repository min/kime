import KimeCore
import KimeLayout
import Synchronization
import UIKit

extension Node {
    /// Re-measures with the current constrained size and transitions to the new layout. Main thread.
    @MainActor public func transitionLayout(
        animated: Bool,
        measureAsynchronously: Bool,
        completion: (@MainActor @Sendable () -> Void)? = nil
    ) {
        transitionLayout(
            sizeRange: withLock { lockedConstrainedSizeForLayoutPass() },
            animated: animated,
            measureAsynchronously: measureAsynchronously,
            completion: completion
        )
    }

    /// Measures for `sizeRange` and transitions to the new layout. Requires `managesSubnodes`.
    @MainActor public func transitionLayout(
        sizeRange: SizeRange,
        animated: Bool,
        measureAsynchronously: Bool,
        completion: (@MainActor @Sendable () -> Void)? = nil
    ) {
        guard let transitionID = beginLayoutTransition(sizeRange) else { return }

        let transitionBlock: @Sendable () -> Void = {
            guard let measured = self.measureLayoutForTransition(transitionID, constrainedSize: sizeRange) else {
                return
            }
            MainThread.perform {
                _ = self.applyLayoutTransition(
                    transitionID,
                    layout: measured.layout,
                    version: measured.version,
                    constrainedSize: sizeRange,
                    animated: animated,
                    measurementCompletion: completion,
                    contextCompletion: nil
                )
            }
        }

        if measureAsynchronously {
            MainThread.performInBackground(transitionBlock)
        } else {
            transitionBlock()
        }
    }

    /// Awaitable layout transition. Measures off main, then animates; returns whether the transition completed.
    @MainActor @discardableResult
    public func transitionLayout(sizeRange: SizeRange? = nil, animated: Bool) async -> Bool {
        let constrainedSize = sizeRange ?? withLock { lockedConstrainedSizeForLayoutPass() }
        guard let transitionID = beginLayoutTransition(constrainedSize) else { return false }

        let measured = await withTaskCancellationHandler {
            await measureLayoutForTransitionOffMain(transitionID, constrainedSize: constrainedSize)
        } onCancel: {
            self.cancelLayoutTransition(ifCurrent: transitionID)
        }
        guard let measured, !Task.isCancelled else {
            cancelLayoutTransition(ifCurrent: transitionID)
            return false
        }

        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let resumer = ContinuationResumer(continuation)
            let applied = applyLayoutTransition(
                transitionID,
                layout: measured.layout,
                version: measured.version,
                constrainedSize: constrainedSize,
                animated: animated,
                measurementCompletion: nil,
                contextCompletion: { didComplete in resumer.resume(returning: didComplete) }
            )
            if !applied {
                resumer.resume(returning: false)
            }
        }
    }

    @MainActor private func beginLayoutTransition(_ constrainedSize: SizeRange) -> Int32? {
        guard constrainedSize.max.width > 0, constrainedSize.max.height > 0 else { return nil }
        let blocked = withLock { () -> Bool in
            if isLayoutTransitionInvalid(LayoutElementContext.transitionID) {
                return true
            }
            if storage._hierarchyState.contains(.layoutPending) {
                assertionFailure("Can't start a transition when one of the supernodes is performing one.")
                return true
            }
            return false
        }
        guard !blocked else { return nil }

        invalidateLayout()
        let transitionID = startNewTransition()

        Node.performOnEverySubnode(self) { node in
            assert(
                node.transitionID.load(ordering: .relaxed) == LayoutElementContext.invalidTransitionID,
                "Can't start a transition when one of the subnodes is performing one."
            )
            node.pendingTransitionID.store(transitionID, ordering: .relaxed)
            node.hierarchyState = node.hierarchyState.union(.layoutPending)
        }
        return transitionID
    }

    nonisolated private func isTransitionCancelled(_ transitionID: Int32) -> Bool {
        self.transitionID.load(ordering: .relaxed) != transitionID
    }

    nonisolated private func measureLayoutForTransition(
        _ transitionID: Int32,
        constrainedSize: SizeRange
    ) -> (layout: ComputedLayout, version: UInt)? {
        guard !isTransitionCancelled(transitionID) else { return nil }
        let version = layoutVersion.load(ordering: .relaxed)
        let layout = withLock {
            LayoutElementContext.withTransitionID(transitionID) {
                computeLayout(
                    sizeRange: constrainedSize,
                    size: style.size,
                    parentSize: constrainedSize.max
                )
            }
        }
        return isTransitionCancelled(transitionID) ? nil : (layout, version)
    }

    nonisolated private func measureLayoutForTransitionOffMain(
        _ transitionID: Int32,
        constrainedSize: SizeRange
    ) async -> (layout: ComputedLayout, version: UInt)? {
        measureLayoutForTransition(transitionID, constrainedSize: constrainedSize)
    }

    @MainActor private func applyLayoutTransition(
        _ transitionID: Int32,
        layout: ComputedLayout,
        version: UInt,
        constrainedSize: SizeRange,
        animated: Bool,
        measurementCompletion: (@MainActor @Sendable () -> Void)?,
        contextCompletion: (@MainActor (Bool) -> Void)?
    ) -> Bool {
        let started = withLock { () -> (LayoutTransition, TransitionContext)? in
            guard !isTransitionCancelled(transitionID) else { return nil }

            let previousLayout = storage._calculatedDisplayNodeLayout
            let pendingLayout = DisplayNodeLayout(
                layout: layout, constrainedSize: constrainedSize, parentSize: constrainedSize.max, version: version
            )
            storage._calculatedDisplayNodeLayout = pendingLayout

            let transition = LayoutTransition(node: self, pendingLayout: pendingLayout, previousLayout: previousLayout)
            storage._pendingLayoutTransition = transition
            let context = TransitionContext(
                animated: animated,
                layoutTransition: transition
            ) { [weak self] context, didComplete in
                self?.transitionContextDidComplete(context, didComplete: didComplete)
                contextCompletion?(didComplete)
            }
            storage._pendingLayoutTransitionContext = context
            return (transition, context)
        }
        guard let (transition, context) = started else { return false }

        Node.performOnEverySubnode(self) { node in
            node.completePendingLayoutTransition()
            node.hierarchyState = node.hierarchyState.subtracting(.layoutPending)
        }

        layoutTransitionMeasurementDidFinish()
        measurementCompletion?()
        transition.applySubnodeInsertionsAndMoves()
        animateLayoutTransition(context: context)
        finishOrCancelTransition()
        return true
    }

    nonisolated private func clearSubnodeLayoutPending() {
        Node.performOnEverySubnode(self) { node in
            node.hierarchyState = node.hierarchyState.subtracting(.layoutPending)
        }
    }

    nonisolated private func cancelLayoutTransition(ifCurrent transitionID: Int32) {
        let (exchanged, _) = self.transitionID.compareExchange(
            expected: transitionID, desired: LayoutElementContext.invalidTransitionID, ordering: .relaxed
        )
        if exchanged {
            clearSubnodeLayoutPending()
        }
    }

    /// Cancels the in-flight transition, if any.
    nonisolated public func cancelLayoutTransition() {
        if transitionID.exchange(LayoutElementContext.invalidTransitionID, ordering: .relaxed)
            != LayoutElementContext.invalidTransitionID {
            clearSubnodeLayoutPending()
        }
    }

    /// Whether a layout transition is in progress.
    nonisolated public var isTransitioningLayout: Bool {
        transitionID.load(ordering: .relaxed) != LayoutElementContext.invalidTransitionID
    }

    /// Whether a transition with `transitionID` has been superseded.
    nonisolated package func isLayoutTransitionInvalid(_ transitionID: Int32) -> Bool {
        withLock {
            guard storage._hierarchyState.contains(.layoutPending) else { return false }
            return transitionID == LayoutElementContext.invalidTransitionID
                || pendingTransitionID.load(ordering: .relaxed) != transitionID
        }
    }

    /// Starts a new transition id.
    nonisolated package func startNewTransition() -> Int32 {
        let newTransitionID = Node.nextTransitionID.add(1, ordering: .relaxed).newValue
        transitionID.store(newTransitionID, ordering: .relaxed)
        return newTransitionID
    }

    nonisolated package func finishOrCancelTransition() {
        _ = transitionID.exchange(LayoutElementContext.invalidTransitionID, ordering: .relaxed)
    }

    nonisolated private static let nextTransitionID = Atomic<Int32>(0)

    /// Applies the pending layout transition without animation.
    @MainActor package func completePendingLayoutTransition() {
        guard let pendingLayoutTransition = withLock({ storage._pendingLayoutTransition }) else { return }
        withLock { storage._calculatedDisplayNodeLayout = pendingLayoutTransition.pendingLayout }
        completeLayoutTransition(pendingLayoutTransition)
        pendingLayoutTransitionDidComplete()
    }

    /// Commits `transition`.
    @MainActor package func completeLayoutTransition(_ transition: LayoutTransition) {
        guard managesSubnodes else { return }
        transition.commitTransition()
    }

    /// Called by the transition context when the animation finished.
    @MainActor package func transitionContextDidComplete(_ context: TransitionContext, didComplete: Bool) {
        didCompleteLayoutTransition(context: context)
        withLock {
            if storage._pendingLayoutTransitionContext === context {
                storage._pendingLayoutTransitionContext = nil
            }
        }
        pendingLayoutTransitionDidComplete()
    }

    /// Duration of the default transition animation. Default 0.2 s.
    nonisolated public var defaultLayoutTransitionDuration: TimeInterval {
        get { withLock { storage._defaultLayoutTransitionDuration } }
        set { withLock { storage._defaultLayoutTransitionDuration = newValue } }
    }

    /// Delay of the default transition animation. Default 0.
    nonisolated public var defaultLayoutTransitionDelay: TimeInterval {
        get { withLock { storage._defaultLayoutTransitionDelay } }
        set { withLock { storage._defaultLayoutTransitionDelay = newValue } }
    }

    /// Options of the default transition animation. Default `.curveEaseInOut`.
    nonisolated public var defaultLayoutTransitionOptions: UIView.AnimationOptions {
        get { withLock { storage._defaultLayoutTransitionOptions } }
        set { withLock { storage._defaultLayoutTransitionOptions = newValue } }
    }

    /// Default transition animation: fades inserted/removed subnodes and moves/resizes the rest.
    @MainActor func baseAnimateLayoutTransition(_ context: any ContextTransitioning) {
        guard context.isAnimated else {
            layoutSublayouts()
            context.complete(didComplete: true)
            return
        }

        assert(isLoaded, "Invalid node state")

        let removedSubnodes = context.removedSubnodes
        var insertedSubnodes = context.insertedSubnodes
        var movedSubnodes: [Node] = []

        for subnode in context.subnodes(key: .to) where !insertedSubnodes.contains(where: { $0 === subnode }) {
            let fromFrame = context.initialFrame(node: subnode)
            let toFrame = context.finalFrame(node: subnode)
            if fromFrame.size != toFrame.size {
                insertedSubnodes.append(subnode)
            }
            if fromFrame.origin != toFrame.origin {
                movedSubnodes.append(subnode)
            }
        }

        let insertedSubnodeContexts = insertedSubnodes.map { AnimatedTransitionContext(node: $0, alpha: $0.alpha) }
        let removedSubnodeContexts = removedSubnodes.map { AnimatedTransitionContext(node: $0, alpha: $0.alpha) }

        for insertedSubnode in insertedSubnodes {
            insertedSubnode.frame = context.finalFrame(node: insertedSubnode)
            insertedSubnode.alpha = 0
        }

        let originAllowsGroupOpacity = allowsGroupOpacity
        allowsGroupOpacity = true

        let fromSize = context.layout(key: .from)?.size ?? .zero
        let toSize = context.layout(key: .to)?.size ?? .zero
        let movedFrames = movedSubnodes.map { ($0, context.finalFrame(node: $0)) }

        UIView.animate(
            withDuration: defaultLayoutTransitionDuration,
            delay: defaultLayoutTransitionDelay,
            options: defaultLayoutTransitionOptions,
            animations: {
                for removedSubnode in removedSubnodes {
                    removedSubnode.alpha = 0
                }
                for insertedSubnodeContext in insertedSubnodeContexts {
                    insertedSubnodeContext.node.alpha = insertedSubnodeContext.alpha
                }
                if fromSize != toSize {
                    self.frame = CGRect(origin: self.frame.origin, size: toSize)
                }
                for (movedSubnode, frame) in movedFrames {
                    movedSubnode.frame = frame
                }
            },
            completion: { finished in
                for removedSubnodeContext in removedSubnodeContexts {
                    removedSubnodeContext.node.alpha = removedSubnodeContext.alpha
                }
                self.allowsGroupOpacity = originAllowsGroupOpacity
                context.complete(didComplete: finished)
            }
        )
    }
}

/// Resumes a continuation at most once.
@MainActor private final class ContinuationResumer {
    private var continuation: CheckedContinuation<Bool, Never>?

    init(_ continuation: CheckedContinuation<Bool, Never>) {
        self.continuation = continuation
    }

    func resume(returning value: Bool) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}
