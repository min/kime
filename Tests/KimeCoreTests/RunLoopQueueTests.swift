import Foundation
@testable import KimeCore
import Testing

/// Let the main run loop run for 1/100 second each time (upstream kRunLoopRunTime).
private let runLoopRunTime: TimeInterval = 0.01

@MainActor private final class Box<Value> {
    var value: Value
    init(_ value: Value) {
        self.value = value
    }
}

@MainActor private final class QueueObject: CATransactionQueueObserving {
    var queueObjectProcessed = false
    func prepareForCATransactionCommit() {
        queueObjectProcessed = true
    }
}

@Suite @MainActor struct RunLoopQueueTests {
    // MARK: enqueue tests

    // upstream: ASRunLoopQueueTests.testEnqueueNilObjectsToQueue
    // Adapted: `enqueue` takes a non-optional object, so nil cannot be enqueued; what remains to
    // check is that a queue nothing was added to reports empty.
    @Test func newQueueIsEmpty() {
        let queue = RunLoopQueue<Item>(retainsObjects: true, handler: nil)
        #expect(queue.isEmpty)
    }

    // upstream: ASRunLoopQueueTests.testEnqueueSameObjectTwiceToDefaultQueue
    @Test func enqueueSameObjectTwiceToDefaultQueue() {
        let object = Item()
        let id = ObjectIdentifier(object)
        let dequeuedCount = Box(0)
        let queue = RunLoopQueue<Item>(retainsObjects: true) { item, _ in
            if ObjectIdentifier(item) == id {
                dequeuedCount.value += 1
            }
        }
        queue.enqueue(object)
        queue.enqueue(object)
        runMainRunLoop(for: runLoopRunTime)
        #expect(dequeuedCount.value == 1)
    }

    // upstream: ASRunLoopQueueTests.testEnqueueSameObjectTwiceToNonExclusiveMembershipQueue
    @Test func enqueueSameObjectTwiceToNonExclusiveMembershipQueue() {
        let object = Item()
        let id = ObjectIdentifier(object)
        let dequeuedCount = Box(0)
        let queue = RunLoopQueue<Item>(retainsObjects: true) { item, _ in
            if ObjectIdentifier(item) == id {
                dequeuedCount.value += 1
            }
        }
        queue.ensuresExclusiveMembership = false
        queue.enqueue(object)
        queue.enqueue(object)
        // The queue takes one item per run-loop turn, so two turns are needed. A fixed 10 ms run gave
        // only one under Thread Sanitizer on a loaded machine: wait for the second, then run on to
        // check that there is no third.
        runMainRunLoop(until: { dequeuedCount.value >= 2 }, timeout: 10)
        runMainRunLoop(for: runLoopRunTime)
        #expect(dequeuedCount.value == 2)
    }

    // MARK: processQueue tests

    // upstream: ASRunLoopQueueTests.testDefaultQueueProcessObjectsOneAtATime
    @Test func defaultQueueProcessesObjectsOneAtATime() {
        let queue = RunLoopQueue<Item>(retainsObjects: true) { _, _ in
            Thread.sleep(forTimeInterval: runLoopRunTime * 2) // Each item takes longer than the run time.
        }
        queue.enqueue(Item())
        queue.enqueue(Item())
        runMainRunLoop(for: runLoopRunTime)
        #expect(!queue.isEmpty)
    }

    // upstream: ASRunLoopQueueTests.testQueueProcessObjectsInBatchesOfSpecifiedSize
    @Test func processesObjectsInBatchesOfSpecifiedSize() {
        let queue = RunLoopQueue<Item>(retainsObjects: true) { _, _ in
            Thread.sleep(forTimeInterval: runLoopRunTime * 2) // Each item takes longer than the run time.
        }
        queue.batchSize = 2
        queue.enqueue(Item())
        queue.enqueue(Item())
        runMainRunLoop(for: runLoopRunTime)
        #expect(queue.isEmpty)
    }

    // upstream: ASRunLoopQueueTests.testQueueOnlySendsIsDrainedForLastObjectInBatch
    @Test func onlySendsIsDrainedForLastObjectInBatch() {
        let objectA = Item()
        let objectB = Item()
        let idA = ObjectIdentifier(objectA)
        let idB = ObjectIdentifier(objectB)
        let drainedWhenProcessingA = Box(false)
        let drainedWhenProcessingB = Box(false)
        let queue = RunLoopQueue<Item>(retainsObjects: true) { item, isQueueDrained in
            if ObjectIdentifier(item) == idA {
                drainedWhenProcessingA.value = isQueueDrained
            } else if ObjectIdentifier(item) == idB {
                drainedWhenProcessingB.value = isQueueDrained
            }
        }
        queue.batchSize = 2
        queue.enqueue(objectA)
        queue.enqueue(objectB)
        runMainRunLoop(for: runLoopRunTime)
        #expect(!drainedWhenProcessingA.value)
        #expect(drainedWhenProcessingB.value)
    }

    // MARK: strong/weak tests

    // upstream: ASRunLoopQueueTests.testStrongQueueRetainsObjects
    @Test func strongQueueRetainsObjects() {
        var object: Item? = Item()
        let id = ObjectIdentifier(object!)
        let didProcessObject = Box(false)
        let queue = RunLoopQueue<Item>(retainsObjects: true) { item, _ in
            if ObjectIdentifier(item) == id {
                didProcessObject.value = true
            }
        }
        queue.enqueue(object!)
        object = nil
        runMainRunLoop(for: runLoopRunTime)
        #expect(didProcessObject.value)
    }

    // upstream: ASRunLoopQueueTests.testWeakQueueDoesNotRetainsObjects
    @Test func weakQueueDoesNotRetainObjects() {
        var object: Item? = Item()
        let id = ObjectIdentifier(object!)
        let didProcessObject = Box(false)
        let queue = RunLoopQueue<Item>(retainsObjects: false) { item, _ in
            if ObjectIdentifier(item) == id {
                didProcessObject.value = true
            }
        }
        queue.enqueue(object!)
        object = nil
        runMainRunLoop(for: runLoopRunTime)
        #expect(!didProcessObject.value)
    }

    // upstream: ASRunLoopQueueTests.testWeakQueueWithAllDeallocatedObjectsIsDrained
    @Test func weakQueueWithAllDeallocatedObjectsIsDrained() {
        let queue = RunLoopQueue<Item>(retainsObjects: false, handler: nil)
        var object: Item? = Item()
        queue.enqueue(object!)
        object = nil
        #expect(!queue.isEmpty)
        runMainRunLoop(for: runLoopRunTime)
        #expect(queue.isEmpty)
    }

    // new: objects enqueued from background threads are all processed, on the main thread
    @Test func enqueueFromBackgroundThreadsProcessesOnMain() {
        let processed = Box(0)
        let offMain = Box(0)
        let queue = RunLoopQueue<Item>(retainsObjects: true) { _, _ in
            processed.value += 1
            if !MainThread.isCurrent {
                offMain.value += 1
            }
        }
        queue.batchSize = 10
        runOnNewThreads(4) { _ in
            for _ in 0..<25 {
                queue.enqueue(Item())
            }
        }
        #expect(runMainRunLoop(until: { processed.value == 100 }))
        #expect(offMain.value == 0)
        #expect(queue.isEmpty)
    }

    // MARK: CATransactionQueue

    // upstream: ASRunLoopQueueTests.testASCATransactionQueueDisable
    @Test func transactionQueueDisabled() {
        // Disable coalescing (a private manager instead of resetting the shared one).
        let configuration = KimeConfigurationManager(configuration: KimeConfiguration(experimentalFeatures: []))
        let queue = CATransactionQueue(configuration: configuration)
        let object = QueueObject()
        #expect(!object.queueObjectProcessed)
        queue.enqueue(object)
        #expect(object.queueObjectProcessed)
        #expect(queue.isEmpty)
        #expect(!queue.isEnabled)
    }

    // upstream: ASRunLoopQueueTests.testASCATransactionQueueProcess
    @Test func transactionQueueProcess() {
        let configuration = KimeConfigurationManager(
            configuration: KimeConfiguration(experimentalFeatures: .interfaceStateCoalescing)
        )
        let queue = CATransactionQueue(configuration: configuration)
        let object = QueueObject()
        queue.enqueue(object)
        #expect(!object.queueObjectProcessed)
        runMainRunLoop(until: { queue.isEmpty })
        #expect(object.queueObjectProcessed)
        #expect(queue.isEnabled)
    }

    // new: an object enqueued twice before a commit is called once
    @Test func transactionQueueCoalescesDuplicates() {
        let configuration = KimeConfigurationManager(
            configuration: KimeConfiguration(experimentalFeatures: .interfaceStateCoalescing)
        )
        let queue = CATransactionQueue(configuration: configuration)
        final class CountingObject: CATransactionQueueObserving {
            let calls = Recorder<Bool>()
            func prepareForCATransactionCommit() {
                calls.append(true)
            }
        }
        let object = CountingObject()
        queue.enqueue(object)
        queue.enqueue(object)
        #expect(runMainRunLoop(until: { queue.isEmpty }))
        #expect(object.calls.count == 1)
    }
}
