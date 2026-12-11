import CoreFoundation
import Synchronization

/// An object that wants one callback before the next Core Animation transaction commit.
/// Upstream `ASCATransactionQueueObserving`.
package protocol CATransactionQueueObserving: AnyObject, Sendable {
    /// Called on the main thread, at most once per run loop turn, before the transaction commits.
    @MainActor func prepareForCATransactionCommit()
}

/// The queue processed on the main run loop after ``RunLoopQueue``s and before the Core Animation
/// transaction commit, giving nodes a last chance to coalesce changes such as interface state.
///
/// Upstream `ASCATransactionQueue`. Each object is called once per commit. When the
/// ``ExperimentalFeatures/interfaceStateCoalescing`` experiment is off, ``enqueue(_:)`` calls the
/// object immediately instead.
@MainActor package final class CATransactionQueue {
    /// The queue used by the framework (`ASCATransactionQueueGet`).
    package static let shared = CATransactionQueue()

    /// Observer order: after the default run loop queue observers, before the CA commit observer.
    static let observerOrder = 1_000_000

    private let configuration: KimeConfigurationManager
    private var queue: [any CATransactionQueueObserving] = []
    private var queuedIdentifiers: Set<ObjectIdentifier> = []
    private var observer: CFRunLoopObserver?
    private var source: CFRunLoopSource?
    /// Whether `queue` is non-empty, readable without entering the main actor: the observer runs on
    /// every main run-loop turn and nearly always finds nothing (always, while coalescing is off),
    /// so it returns before the executor check and the weak load (about 1.5 ms of main-thread time
    /// per pass in the scrolling benchmark). Set before the run loop is signalled, cleared when a
    /// batch is taken.
    private let hasObjects = Flag()

    /// A Boolean the observer closure can capture.
    private final class Flag: Sendable {
        private let value = Atomic<Bool>(false)
        var isSet: Bool {
            value.load(ordering: .relaxed)
        }

        func set(_ newValue: Bool) {
            value.store(newValue, ordering: .relaxed)
        }
    }

    /// Creates a queue on the main run loop whose ``isEnabled`` reads `configuration`.
    package init(configuration: KimeConfigurationManager = .shared) {
        self.configuration = configuration

        let mainRunLoop = CFRunLoopGetMain()
        let hasObjects = hasObjects
        let observer = CFRunLoopObserverCreateWithHandler(
            nil, CFRunLoopActivity.beforeWaiting.rawValue, true, Self.observerOrder
        ) { [weak self] _, _ in
            guard hasObjects.isSet else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                while !self.queue.isEmpty {
                    self.processQueue()
                }
            }
        }
        // Keeps the run loop turning while objects are queued (see RunLoopQueue).
        var context = CFRunLoopSourceContext()
        context.perform = { _ in }
        let source = CFRunLoopSourceCreate(nil, 0, &context)
        CFRunLoopAddObserver(mainRunLoop, observer, .commonModes)
        CFRunLoopAddSource(mainRunLoop, source, .commonModes)
        self.observer = observer
        self.source = source
    }

    isolated deinit {
        if let observer {
            CFRunLoopObserverInvalidate(observer)
        }
        if let source {
            CFRunLoopSourceInvalidate(source)
        }
    }

    /// Queues `object` for the next commit, or calls it now if the queue is disabled.
    /// An object already queued is not queued again.
    package func enqueue(_ object: any CATransactionQueueObserving) {
        guard isEnabled else {
            object.prepareForCATransactionCommit()
            return
        }
        guard queuedIdentifiers.insert(ObjectIdentifier(object)).inserted else { return }
        queue.append(object)
        if queue.count == 1 {
            hasObjects.set(true)
            if let source {
                CFRunLoopSourceSignal(source)
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
    }

    /// Whether nothing is queued.
    package var isEmpty: Bool {
        queue.isEmpty
    }

    /// Whether coalescing is enabled (activates ``ExperimentalFeatures/interfaceStateCoalescing``).
    package var isEnabled: Bool {
        configuration.activate(feature: .interfaceStateCoalescing)
    }

    /// Calls every queued object. Called by the run loop observer.
    func processQueue() {
        guard !queue.isEmpty else { return }
        // Swap buffers first: objects enqueued by a callback go into the next batch.
        let batch = queue
        queue.removeAll(keepingCapacity: true)
        queuedIdentifiers.removeAll(keepingCapacity: true)
        hasObjects.set(false)
        Signpost.interval(.runLoopQueueBatch) {
            for object in batch {
                object.prepareForCATransactionCommit()
            }
        }
    }
}
