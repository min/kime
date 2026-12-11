import Foundation
import KimeCore
import KimeDisplay
import KimeLayout
import Synchronization
import UIKit

// Upstream: Tests/ASDisplayNodeTestsHelper.h / .mm.

/// Runs the main run loop in short slices until `condition` holds or `timeout` passes; returns
/// whether it held (upstream `ASDisplayNodeRunRunLoopUntilBlockIsTrue`, which used a 10 s timeout
/// and 0.05 s slices).
///
/// Inside a `@MainActor` test this does **not** drain blocks queued on the main dispatch queue (the
/// test body is itself such a block); for those, use the async `waitUntil(timeout:_:)` instead.
@MainActor
@discardableResult public func runRunLoop(until condition: () -> Bool, timeout: TimeInterval = 10) -> Bool {
    let deadline = Date(timeIntervalSinceNow: timeout)
    while !condition() {
        if Date() > deadline {
            return false
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    }
    return true
}

/// Runs the main run loop for `seconds`.
@MainActor public func runRunLoop(for seconds: TimeInterval) {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
}

/// Async sibling of `runRunLoop(until:timeout:)`: yields to the main actor (letting the run loop
/// turn) until `condition` holds or `timeout` passes.
@MainActor
@discardableResult public func waitUntil(timeout: TimeInterval = 10, _ condition: @MainActor () -> Bool) async -> Bool {
    // Gives up only after the timeout has passed *and* the condition was polled as often as an idle
    // main actor would have allowed. A wall-clock deadline alone fails spuriously when another
    // test (or a loaded machine, or Thread Sanitizer) keeps the main actor busy for the whole
    // timeout: the waiter wakes once, past the deadline, before the work it waits for has run.
    let deadline = Date(timeIntervalSinceNow: timeout)
    let minimumPolls = Int(timeout * 100)
    var polls = 0
    while !condition() {
        if Date() > deadline, polls >= minimumPolls {
            return false
        }
        polls += 1
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}

/// Measures `node` for exactly `size` and sets its bounds to the result at the origin
/// (upstream `ASDisplayNodeSizeToFitSize`, which measured with `ASSizeRangeMake(size)`).
public func sizeToFit(_ node: Node, _ size: CGSize) {
    sizeToFit(node, SizeRange(min: size, max: size))
}

/// Measures `node` within `sizeRange` and sets its bounds to the result at the origin
/// (upstream `ASDisplayNodeSizeToFitSizeRange`). Never reads the node's current bounds, so it is
/// safe off the main thread for loaded nodes.
public func sizeToFit(_ node: Node, _ sizeRange: SizeRange) {
    let size = node.measure(sizeRange: sizeRange).size
    node.bounds = CGRect(origin: .zero, size: size)
}

/// Spins the main run loop until `CATransactionQueue.shared` has drained (upstream `ASCATransactionQueueWait`).
@MainActor public func waitForCATransactionQueue(timeout: TimeInterval = 1) {
    runRunLoop(until: { CATransactionQueue.shared.isEmpty }, timeout: timeout)
}

/// Async sibling of `waitForCATransactionQueue`.
@MainActor public func waitForCATransactionQueue(timeout: TimeInterval = 1) async {
    await waitUntil(timeout: timeout) { CATransactionQueue.shared.isEmpty }
}

/// Runs `body(index)` on `count` new threads at once and returns when all have finished.
public func runOnNewThreads(_ count: Int, _ body: @escaping @Sendable (Int) -> Void) {
    let group = DispatchGroup()
    for index in 0..<count {
        group.enter()
        Thread.detachNewThread {
            body(index)
            group.leave()
        }
    }
    group.wait()
}

/// Runs `body` on one background thread and waits for it.
public func runOnBackgroundThread(_ body: @escaping @Sendable () -> Void) {
    runOnNewThreads(1) { _ in body() }
}

/// Thread-safe call log for hand-written fakes (replaces OCMock expectations).
public final class CallRecorder<Value: Sendable>: Sendable {
    private let storage = Mutex<[Value]>([])
    public init() {}
    public func append(_ value: Value) {
        storage.withLock { $0.append(value) }
    }

    public var values: [Value] {
        storage.withLock { $0 }
    }

    public var count: Int {
        storage.withLock { $0.count }
    }

    public func removeAll() {
        storage.withLock { $0.removeAll() }
    }
}

/// A thread-safe counter.
public final class Counter: Sendable {
    private let value = Atomic<Int>(0)
    public init() {}
    @discardableResult public func increment() -> Int {
        value.add(1, ordering: .relaxed).newValue
    }

    public var count: Int {
        value.load(ordering: .relaxed)
    }
}

/// A window for tests (upstream tests used `-[UIWindow initWithFrame:]`). iOS 26 deprecates the
/// scene-less initialisers; tests have no scene, so this wraps the deprecated call in one place.
@MainActor public func makeTestWindow(frame: CGRect = CGRect(x: 0, y: 0, width: 320, height: 480)) -> UIWindow {
    (TestWindowFactory.self as any TestWindowMaking.Type).make(frame: frame)
}

@MainActor private protocol TestWindowMaking {
    static func make(frame: CGRect) -> UIWindow
}

@MainActor private enum TestWindowFactory: TestWindowMaking {
    @available(iOS, deprecated: 26.0) static func make(frame: CGRect) -> UIWindow {
        UIWindow(frame: frame)
    }
}
