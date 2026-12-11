import Foundation
@testable import KimeCore
import Testing

@MainActor private final class Log {
    var entries: [String] = []
}

/// MainSerialQueue (upstream ASMainSerialQueue), which upstream did not test.
@Suite struct MainSerialQueueTests {
    // new: on the main thread, perform drains synchronously before returning
    @Test @MainActor func performOnMainRunsSynchronously() {
        let queue = MainSerialQueue()
        let log = Log()
        queue.perform { log.entries.append("a") }
        #expect(log.entries == ["a"])
        #expect(queue.numberOfScheduledBlocks == 0)
    }

    // new: a block submitted from inside a running block runs before the outer block resumes
    // (upstream's re-entrant drain through ASPerformBlockOnMainThread)
    @Test @MainActor func nestedPerformRunsReentrantly() {
        let queue = MainSerialQueue()
        let log = Log()
        queue.perform {
            log.entries.append("1-start")
            queue.perform { log.entries.append("2") }
            log.entries.append("1-end")
        }
        #expect(log.entries == ["1-start", "2", "1-end"])
        #expect(queue.numberOfScheduledBlocks == 0)
    }

    // new: blocks from one background thread run in submission order, all on the main thread
    @Test(.timeLimit(.minutes(1))) func singleProducerOrder() async {
        let queue = MainSerialQueue()
        let order = Recorder<Int>()
        let offMain = Recorder<Int>()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            Thread.detachNewThread {
                for i in 0..<100 {
                    queue.perform {
                        if !MainThread.isCurrent {
                            offMain.append(i)
                        }
                        order.append(i)
                        if i == 99 {
                            continuation.resume()
                        }
                    }
                }
            }
        }
        #expect(order.values == Array(0..<100))
        #expect(offMain.count == 0)
    }

    // new: with several producers, each producer's blocks keep their relative order
    @Test(.timeLimit(.minutes(1))) func multipleProducersKeepPerThreadOrder() async {
        let queue = MainSerialQueue()
        let order = Recorder<(thread: Int, index: Int)>()
        let producers = 4
        let perProducer = 100
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            for thread in 0..<producers {
                Thread.detachNewThread {
                    for index in 0..<perProducer {
                        queue.perform {
                            order.append((thread, index))
                            if order.count == producers * perProducer {
                                continuation.resume()
                            }
                        }
                    }
                }
            }
        }
        let values = order.values
        #expect(values.count == producers * perProducer)
        for thread in 0..<producers {
            #expect(values.filter { $0.thread == thread }.map(\.index) == Array(0..<perProducer))
        }
        #expect(queue.numberOfScheduledBlocks == 0)
    }
}
