import Synchronization

// Upstream ASAssert. Most ASDisplayNodeAssert* macros map directly onto Swift `assert`,
// `precondition` or `@MainActor`; only the parts with behaviour of their own live here.

/// Scoped suppression of main-thread assertions (`ASPushMainThreadAssertionsDisabled` /
/// `ASPopMainThreadAssertionsDisabled`), used by debug descriptions that read main-thread state.
///
/// Scoped to the current task (or thread, outside tasks) rather than a push/pop counter.
package enum MainThreadAssertions {
    @TaskLocal private static var disabledDepth = 0

    /// Whether main-thread assertions are currently suppressed (`ASMainThreadAssertionsAreDisabled`).
    package static var areDisabled: Bool {
        disabledDepth > 0
    }

    /// Runs `body` with main-thread assertions suppressed. Nests.
    package static func withDisabled<R, E: Error>(_ body: () throws(E) -> R) throws(E) -> R {
        let result = $disabledDepth.withValue(disabledDepth + 1) {
            Result { () throws(E) -> R in try body() }
        }
        return try result.get()
    }
}

/// Debug-build check that the caller is on the main thread, unless suppressed by
/// ``MainThreadAssertions/withDisabled(_:)`` (`ASDisplayNodeAssertMainThread`).
package func assertMainThread(file: StaticString = #fileID, line: UInt = #line) {
    assert(
        MainThreadAssertions.areDisabled || MainThread.isCurrent,
        "This method must be called on the main thread", file: file, line: line
    )
}

/// Debug-build check that the caller is off the main thread (`ASDisplayNodeAssertNotMainThread`).
/// Not affected by suppression, as upstream.
package func assertNotMainThread(file: StaticString = #fileID, line: UInt = #line) {
    assert(!MainThread.isCurrent, "This method must be called off the main thread", file: file, line: line)
}

/// A failed non-fatal assertion, reported to ``NonFatalAssertion/handler``.
///
/// Upstream reported an `NSError` in `ASDisplayNodeErrorDomain` with code 1.
package struct NonFatalError: Error, Sendable, Equatable {
    package var message: String
    package var file: String
    package var line: UInt

    package init(message: String, file: String, line: UInt) {
        self.message = message
        self.file = file
        self.line = line
    }
}

/// Non-fatal assertions (`ASDisplayNodeAssertNonFatal` and `+[ASDisplayNode nonFatalErrorBlock]`).
package enum NonFatalAssertion {
    private static let storage = Mutex<(@Sendable (NonFatalError) -> Void)?>(nil)

    /// Called with every failed non-fatal assertion, from the failing thread.
    /// Apps install this to log the failure in release builds.
    package static var handler: (@Sendable (NonFatalError) -> Void)? {
        get { storage.withLock { $0 } }
        set { storage.withLock { $0 = newValue } }
    }

    /// Evaluates `condition`; if false, reports a ``NonFatalError`` to ``handler`` and returns false.
    ///
    /// Upstream also failed a debug assertion unconditionally. Kime fails the debug assertion only
    /// when no handler is installed, so that installing a handler (as tests do) makes the
    /// assertion observable instead of fatal.
    @discardableResult package static func check(
        _ condition: Bool,
        _ message: @autoclosure () -> String,
        file: StaticString = #fileID,
        line: UInt = #line
    ) -> Bool {
        if condition {
            return true
        }
        let message = message()
        if let handler {
            handler(NonFatalError(message: message, file: String(describing: file), line: line))
        } else {
            assertionFailure(message, file: file, line: line)
        }
        return false
    }
}
