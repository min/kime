import CoreFoundation
import Dispatch
import Synchronization

/// A queue drained on the main run loop, a batch per turn, just before the run loop waits.
///
/// Upstream `ASRunLoopQueue`. Objects may be enqueued from any thread; the handler runs on the main
/// thread. If items remain after a batch, the queue signals the run loop so that it turns again.
///
/// Upstream accepted any run loop; every caller passed the main run loop, so Kime fixes it.
package final class RunLoopQueue<Element: AnyObject>: Sendable {
    /// Called on the main thread for each dequeued item. `isQueueDrained` is true only for the last
    /// item of the batch that emptied the queue.
    package typealias Handler = @MainActor @Sendable (_ item: Element, _ isQueueDrained: Bool) -> Void

    private struct State {
        var items: [Cell] = []
        var batchSize = 1
        var ensuresExclusiveMembership = true
        var observer: CFRunLoopObserver?
        var wakeObserver: CFRunLoopObserver?
        var source: CFRunLoopSource?
    }

    /// One queued item, in a cell of its own so that `sending` objects move in and out of the queue
    /// with checked region isolation: a cell is created from the object outside the queue lock and
    /// only the (Sendable) cell enters the shared state; the main thread later takes the object out.
    private final class Cell: Sendable {
        let slot: Mutex<Slot?>
        /// The queued object's identity, for the membership check without taking the cell's lock
        /// (a match is confirmed against the live object, as an address may have been reused).
        let id: ObjectIdentifier

        init(_ slot: consuming sending Slot, id: ObjectIdentifier) {
            self.slot = Mutex(slot)
            self.id = id
        }

        /// The live queued object, if any (without removing it).
        var object: Element? {
            slot.withLock { $0?.object }
        }
    }

    /// One queued item, held strongly or weakly per `retainsObjects`.
    private enum Slot {
        case strong(Element)
        case weak(WeakReference<Element>)

        /// The queued object, or `nil` if a weakly held object was deallocated.
        var object: Element? {
            switch self {
            case .strong(let object): object
            case .weak(let reference): reference.object
            }
        }
    }

    /// Objects dequeued by one ``processQueue()`` call.
    private struct Batch {
        var items: [Element]
        var isQueueDrained: Bool
    }

    private let retainsObjects: Bool
    private let handler: Handler?
    private let frameBudget: FrameBudget?
    private let state: Mutex<State>

    /// Whether `state.items` is non-empty, readable without the lock or the main actor. The run-loop
    /// observer fires on every main run-loop turn, and the queue is empty on almost all of them; it
    /// checks this first instead of loading the queue weakly, checking main-actor isolation and
    /// taking the lock. Written under the state lock whenever `items` changes between empty and
    /// non-empty. A stale `false` cannot strand items: the insert that makes the queue non-empty
    /// sets the flag before it signals the run loop, which then turns again.
    private let hasItems = Flag()

    /// A Boolean the observer closure can capture (`Atomic` itself cannot be copied into one).
    private final class Flag: Sendable {
        private let value = Atomic<Bool>(false)
        var isSet: Bool {
            value.load(ordering: .relaxed)
        }

        func set(_ newValue: Bool) {
            value.store(newValue, ordering: .relaxed)
        }
    }

    /// Tracks elapsed time within each 120 Hz frame window (~8.33 ms) so heavy pre-rendering
    /// queues (such as `DisplayNode.renderQueue`) yield to the next vsync instead of piling
    /// onto an already busy frame — even when mid-frame async completions or timers wake the
    /// main run loop before the next display link tick.
    private final class FrameBudget: Sendable {
        /// Minimum gap between consecutive frame windows (7.5 ms < 8.33 ms at 120 Hz). Mid-frame
        /// run-loop wakes (async display completions, timers) stay inside the current frame window.
        private static var frameWindowNanos: UInt64 {
            7_500_000
        }

        let maxElapsedNanos: UInt64
        private let frameStartNanos = Atomic<UInt64>(0)
        private let lastDeferredFrameNanos = Atomic<UInt64>(0)
        private let consecutiveDefers = Atomic<UInt32>(0)
        private let deferTimerArmed = Atomic<Bool>(false)

        init(maxElapsedSeconds: Double) {
            maxElapsedNanos = UInt64(max(0, maxElapsedSeconds) * 1_000_000_000)
        }

        func markFrameWake() {
            let now = DispatchTime.now().uptimeNanoseconds
            let start = frameStartNanos.load(ordering: .relaxed)
            if start == 0 || now < start || now - start >= Self.frameWindowNanos {
                frameStartNanos.store(now, ordering: .relaxed)
            }
        }

        func shouldDefer() -> Bool {
            let now = DispatchTime.now().uptimeNanoseconds
            var start = frameStartNanos.load(ordering: .relaxed)
            if start == 0 || now < start || now - start >= Self.frameWindowNanos {
                frameStartNanos.store(now, ordering: .relaxed)
                start = now
                consecutiveDefers.store(0, ordering: .relaxed)
                return false
            }
            if now - start <= maxElapsedNanos {
                consecutiveDefers.store(0, ordering: .relaxed)
                return false
            }
            // Count at most one defer per distinct frame window so mid-frame wakes cannot trip
            // the starvation escape hatch inside the same busy frame.
            let previousDeferred = lastDeferredFrameNanos.exchange(start, ordering: .relaxed)
            if previousDeferred != start {
                let defers = consecutiveDefers.add(1, ordering: .relaxed).newValue
                if defers > 2 {
                    consecutiveDefers.store(0, ordering: .relaxed)
                    return false
                }
            }
            return true
        }

        func isOverBudget(limitSeconds: Double? = nil) -> Bool {
            let start = frameStartNanos.load(ordering: .relaxed)
            guard start != 0 else { return false }
            let now = DispatchTime.now().uptimeNanoseconds
            guard now >= start else { return false }
            let limit = limitSeconds.map { UInt64(max(0, $0) * 1_000_000_000) } ?? maxElapsedNanos
            return now - start > limit
        }

        func armDeferTimerIfNeeded() {
            let (exchanged, _) = deferTimerArmed.compareExchange(
                expected: false,
                desired: true,
                ordering: .relaxed
            )
            guard exchanged else { return }
            let timer = CFRunLoopTimerCreateWithHandler(
                nil, CFAbsoluteTimeGetCurrent() + 0.008, 0, 0, 0
            ) { [weak self] _ in
                self?.deferTimerArmed.store(false, ordering: .relaxed)
            }
            CFRunLoopAddTimer(CFRunLoopGetMain(), timer, .commonModes)
        }
    }

    /// Creates a queue on the main run loop.
    ///
    /// - Parameters:
    ///   - retainsObjects: Whether queued objects are retained until processed. A weak queue
    ///     silently drops objects that are deallocated before their turn.
    ///   - order: Run-loop observer order for `beforeWaiting`. Defaults to `0`.
    ///   - maxFrameElapsed: Optional per-frame elapsed time budget (seconds). When set, if the main
    ///     run loop has already spent longer than this since waking from sleep, draining is deferred
    ///     to the next turn/frame (bounded against starvation) so off-screen pre-rendering does not
    ///     collide with a busy frame at 120 Hz.
    ///   - handler: Run for each dequeued object. Pass `nil` to only retain objects until a run loop
    ///     turn releases them (a main-thread deallocation queue).
    package init(
        retainsObjects: Bool,
        order: CFIndex = 0,
        maxFrameElapsed: Double? = nil,
        handler: Handler?
    ) {
        self.retainsObjects = retainsObjects
        self.handler = handler
        let frameBudget = maxFrameElapsed.map { FrameBudget(maxElapsedSeconds: $0) }
        self.frameBudget = frameBudget
        state = Mutex(State())

        // The observer holds the queue weakly; deinit invalidates it.
        let queue = WeakReference(self)
        let hasItems = hasItems
        // Created inside the lock so the run loop objects belong to the state's region.
        state.withLock { state in
            let mainRunLoop = CFRunLoopGetMain()
            if let frameBudget {
                let wakeObserver = CFRunLoopObserverCreateWithHandler(
                    nil, CFRunLoopActivity.afterWaiting.rawValue, true, CFIndex(Int32.min)
                ) { _, _ in
                    frameBudget.markFrameWake()
                }
                CFRunLoopAddObserver(mainRunLoop, wakeObserver, .commonModes)
                state.wakeObserver = wakeObserver
            }
            let observer = CFRunLoopObserverCreateWithHandler(
                nil, CFRunLoopActivity.beforeWaiting.rawValue, true, order
            ) { _, _ in
                guard hasItems.isSet else { return }
                if let frameBudget, frameBudget.shouldDefer() {
                    frameBudget.armDeferTimerIfNeeded()
                    return
                }
                MainActor.assumeIsolated { queue.object?.processQueue() }
            }
            // The run loop is not guaranteed to turn when it has no other work, which would stall
            // the queue. A custom source, signalled whenever work is pending, keeps it turning.
            var context = CFRunLoopSourceContext()
            context.perform = { _ in }
            let source = CFRunLoopSourceCreate(nil, 0, &context)
            CFRunLoopAddObserver(mainRunLoop, observer, .commonModes)
            CFRunLoopAddSource(mainRunLoop, source, .commonModes)
            state.observer = observer
            state.source = source
        }
    }

    deinit {
        // Removes the observers and source from the main run loop. Both calls are thread-safe.
        state.withLock { state in
            if let observer = state.observer {
                CFRunLoopObserverInvalidate(observer)
            }
            if let wakeObserver = state.wakeObserver {
                CFRunLoopObserverInvalidate(wakeObserver)
            }
            if let source = state.source {
                CFRunLoopSourceInvalidate(source)
            }
        }
    }

    /// Adds `object` to the queue. With ``ensuresExclusiveMembership``, an object already queued
    /// (by identity) is not added again.
    package func enqueue(_ object: sending Element) {
        let id = ObjectIdentifier(object)
        insert(Cell(retainsObjects ? .strong(object) : .weak(WeakReference(object)), id: id))
    }

    /// Whether the current run-loop frame has exceeded `limit` seconds (or `maxFrameElapsed` if nil).
    package func isFrameOverBudget(limit: Double? = nil) -> Bool {
        frameBudget?.isOverBudget(limitSeconds: limit) ?? false
    }

    /// Re-queues `object` at the front of the queue without immediately waking the current
    /// run-loop turn, arming the defer timer so partially-processed work resumes first on the
    /// next frame instead of falling behind newer off-screen items.
    package func enqueueDeferredFront(_ object: sending Element) {
        let id = ObjectIdentifier(object)
        let cell = Cell(retainsObjects ? .strong(object) : .weak(WeakReference(object)), id: id)
        let added = state.withLock { state -> Bool in
            if state.ensuresExclusiveMembership,
               state.items.contains(where: { $0.id == cell.id && $0.object === cell.object }) {
                return false
            }
            state.items.insert(cell, at: 0)
            hasItems.set(true)
            return true
        }
        guard added else { return }
        if let frameBudget {
            frameBudget.armDeferTimerIfNeeded()
        } else {
            signal()
        }
    }

    /// ``enqueue(_:)`` taking ownership of the caller's reference: once the object is queued, the
    /// queue holds the only reference this call received, so a strong queue drops it on the main
    /// thread (upstream `ASPerformMainThreadDeallocation` locked the queue around enqueue-and-release).
    func enqueueTransferringOwnership(_ object: consuming sending Element) {
        let id = ObjectIdentifier(object)
        let slot: Slot = retainsObjects ? .strong(consume object) : .weak(WeakReference(consume object))
        insert(Cell(slot, id: id))
    }

    /// Adds `cell` to the queue unless exclusive membership rejects its object.
    private func insert(_ cell: Cell) {
        let shouldSignal = state.withLock { state -> Bool in
            if state.ensuresExclusiveMembership,
               state.items.contains(where: { $0.id == cell.id && $0.object === cell.object }) {
                return false
            }
            state.items.append(cell)
            hasItems.set(true)
            return state.items.count == 1
        }
        if shouldSignal {
            signal()
        }
    }

    /// Makes the main run loop turn (again), so that its observer processes the next batch.
    private func signal() {
        state.withLock { state in
            if let source = state.source {
                CFRunLoopSourceSignal(source)
            }
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    /// Whether no objects are queued. A weak queue counts deallocated slots until the next batch.
    package var isEmpty: Bool {
        state.withLock { $0.items.isEmpty }
    }

    /// Maximum number of objects processed per run loop turn. Default 1.
    package var batchSize: Int {
        get { state.withLock { $0.batchSize } }
        set { state.withLock { $0.batchSize = max(1, newValue) } }
    }

    /// Whether enqueueing an object that is already queued is ignored (set-like). Default true.
    package var ensuresExclusiveMembership: Bool {
        get { state.withLock { $0.ensuresExclusiveMembership } }
        set { state.withLock { $0.ensuresExclusiveMembership = newValue } }
    }

    /// Processes one batch. Called by the run loop observer.
    @MainActor func processQueue() {
        // Dequeue under the lock; run the handler and release the objects outside it, so that a
        // handler or a deinit may enqueue again.
        let dequeued: Batch? = state.withLock { state in
            guard !state.items.isEmpty else { return nil }
            var items: [Element] = []
            var remaining: [Cell] = []
            for cell in state.items {
                if items.count < state.batchSize {
                    // Take the object out of its cell; a weakly held object may have died.
                    let object = cell.slot.withLock { slot -> Element? in
                        let object = slot?.object
                        slot = nil
                        return object
                    }
                    if let object {
                        items.append(object)
                    }
                } else if cell.object != nil {
                    remaining.append(cell)
                }
                // Otherwise the cell's weakly held object died: compaction drops it wherever it is.
            }
            state.items = remaining
            hasItems.set(!remaining.isEmpty)
            return Batch(items: items, isQueueDrained: remaining.isEmpty)
        }
        guard let batch = dequeued else { return }

        Signpost.interval(.runLoopQueueBatch) {
            if let handler {
                for (index, item) in batch.items.enumerated() {
                    handler(item, batch.isQueueDrained && index == batch.items.count - 1)
                }
            }
        }

        // If the queue is not drained yet, wake the run loop unless this frame's budget is already
        // exhausted — in which case defer to the next vsync (with the defer timer as a safety net).
        if !batch.isQueueDrained {
            if let frameBudget, frameBudget.isOverBudget() {
                frameBudget.armDeferTimerIfNeeded()
            } else {
                signal()
            }
        }
    }
}
