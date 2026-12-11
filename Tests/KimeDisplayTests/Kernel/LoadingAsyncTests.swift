@testable import KimeDisplay
import KimeUITestSupport
import Testing
import UIKit

// Group: Kernel. New tests for `waitUntilLoaded()`, the async sibling of `onDidLoad(_:)`.
//
// To know that a waiter has suspended (and not merely been scheduled) before the node loads, the
// tests poll the node's registered load continuations (`storage._loadContinuations`, package API).

/// Records `didLoad()` into a shared event log.
private final class LoadingOrderNode: Node {
    let events: CallRecorder<String>

    nonisolated init(events: CallRecorder<String>) {
        self.events = events
        super.init()
    }

    override func didLoad() {
        super.didLoad()
        events.append("didLoad")
    }
}

/// The number of `waitUntilLoaded()` callers currently suspended on `node`.
private func suspendedLoadWaiters(_ node: Node) -> Int {
    node.withLock { node.storage._loadContinuations.count }
}

@Suite @MainActor struct LoadingAsyncTests {
    // new: waitUntilLoaded() resumes only after loading finished: onDidLoad blocks run, then
    // didLoad(), then the waiter resumes.
    @Test func waitUntilLoadedResumesAfterDidLoad() async throws {
        let events = CallRecorder<String>()
        let node = LoadingOrderNode(events: events)
        node.whenLoaded { _ in events.append("onDidLoad") }

        let waiter = Task.detached {
            try await node.waitUntilLoaded()
            events.append("waiter")
        }
        #expect(await waitUntil { suspendedLoadWaiters(node) == 1 })
        #expect(events.values.isEmpty)

        _ = node.view
        try await waiter.value

        #expect(events.values == ["onDidLoad", "didLoad", "waiter"])
    }

    // new: waitUntilLoaded() returns immediately (without suspending) when already loaded.
    @Test func waitUntilLoadedReturnsImmediatelyWhenLoaded() async throws {
        let node = Node()
        _ = node.view

        try await node.waitUntilLoaded()
        #expect(suspendedLoadWaiters(node) == 0)

        // Also from another task.
        try await Task.detached { try await node.waitUntilLoaded() }.value
        #expect(suspendedLoadWaiters(node) == 0)
    }

    // new: cancelling a suspended waiter throws CancellationError, removes the waiter, and does
    // not affect the node, which still loads normally later.
    @Test func cancellingSuspendedWaiterThrowsAndNodeLoadsLater() async {
        let node = Node()
        let waiter = Task.detached { try await node.waitUntilLoaded() }
        #expect(await waitUntil { suspendedLoadWaiters(node) == 1 })

        waiter.cancel()
        let result = await waiter.result
        #expect(throws: CancellationError.self) { try result.get() }
        #expect(suspendedLoadWaiters(node) == 0)
        #expect(!node.isLoaded)

        let didLoad = CallRecorder<Int>()
        node.whenLoaded { _ in didLoad.append(0) }
        _ = node.view
        #expect(node.isLoaded)
        #expect(didLoad.values == [0])

        // A later waiter succeeds.
        await #expect(throws: Never.self) { try await node.waitUntilLoaded() }
    }

    // new: a task that is already cancelled when it calls waitUntilLoaded() throws
    // CancellationError and leaves no waiter behind.
    @Test func waiterCancelledBeforeWaitingThrows() async {
        let node = Node()
        let waiter = Task { try await node.waitUntilLoaded() }
        waiter.cancel()
        let result = await waiter.result
        #expect(throws: CancellationError.self) { try result.get() }
        #expect(suspendedLoadWaiters(node) == 0)
        #expect(!node.isLoaded)

        _ = node.view
        #expect(node.isLoaded)
    }

    // new: several concurrent waiters (main actor and detached tasks) all resume once the node loads.
    @Test func multipleConcurrentWaitersAllResume() async throws {
        let node = Node()
        let resumed = Counter()
        let waiterCount = 8

        var waiters: [Task<Void, any Error>] = []
        for index in 0..<waiterCount {
            if index.isMultiple(of: 2) {
                waiters.append(Task.detached {
                    try await node.waitUntilLoaded()
                    resumed.increment()
                })
            } else {
                waiters.append(Task {
                    try await node.waitUntilLoaded()
                    resumed.increment()
                })
            }
        }
        #expect(await waitUntil { suspendedLoadWaiters(node) == waiterCount })
        #expect(resumed.count == 0)

        _ = node.view

        for waiter in waiters {
            try await waiter.value
        }
        #expect(resumed.count == waiterCount)
        #expect(suspendedLoadWaiters(node) == 0)
    }
}
