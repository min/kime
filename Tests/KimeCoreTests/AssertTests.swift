import Foundation
@testable import KimeCore
import Testing

/// Installs a recording handler, checks a failing and a passing non-fatal assertion, restores the
/// previous handler, and returns whether exactly the failing one was reported.
private func nonFatalAssertionReportsToInstalledHandler() -> Bool {
    let reported = Recorder<NonFatalError>()
    let previous = NonFatalAssertion.handler
    NonFatalAssertion.handler = { reported.append($0) }
    defer { NonFatalAssertion.handler = previous }
    let passed = NonFatalAssertion.check(false, "boom")
    let alsoPassed = NonFatalAssertion.check(true, "fine")
    return !passed && alsoPassed && reported.values.map(\.message) == ["boom"]
}

/// Assertion helpers (upstream ASAssert), untested upstream.
@Suite struct AssertTests {
    // new: assertMainThread passes on main
    @Test @MainActor func assertMainThreadOnMain() {
        assertMainThread()
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // new: assertMainThread traps off main
        @Test func assertMainThreadTrapsOffMain() async {
            await #expect(processExitsWith: .failure) {
                runOnNewThread { assertMainThread() }
            }
        }
    #endif

    // new: suppression lets assertMainThread pass off main, nests, and ends with its scope
    @Test func suppressedMainThreadAssertions() {
        runOnNewThread {
            #expect(!MainThreadAssertions.areDisabled)
            MainThreadAssertions.withDisabled {
                MainThreadAssertions.withDisabled {
                    #expect(MainThreadAssertions.areDisabled)
                }
                #expect(MainThreadAssertions.areDisabled)
                assertMainThread()
            }
            #expect(!MainThreadAssertions.areDisabled)
        }
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // new: assertNotMainThread traps on main even with suppression
        @Test func assertNotMainThreadTrapsOnMain() async {
            await #expect(processExitsWith: .failure) {
                await MainActor.run {
                    MainThreadAssertions.withDisabled { assertNotMainThread() }
                }
            }
        }
    #endif

    #if os(macOS) // exit tests are unavailable on iOS
        // new: a failed non-fatal assertion reports to the handler and returns false; a passing one does not
        @Test func nonFatalAssertionReportsToHandler() async {
            // Runs in a child process so that installing the global handler cannot affect other tests.
            // Under Thread Sanitizer exit-test children abort before running, so it runs in-process
            // there, restoring the previous handler afterwards.
            if isRunningUnderThreadSanitizer {
                #expect(nonFatalAssertionReportsToInstalledHandler())
            } else {
                await #expect(processExitsWith: .success) {
                    exit(nonFatalAssertionReportsToInstalledHandler() ? 0 : 1)
                }
            }
        }
    #endif

    #if os(macOS) // exit tests are unavailable on iOS
        // new: with no handler installed, a failed non-fatal assertion fails a debug assertion
        @Test func nonFatalAssertionWithoutHandlerTrapsInDebug() async {
            await #expect(processExitsWith: .failure) {
                NonFatalAssertion.handler = nil
                NonFatalAssertion.check(false, "boom")
            }
        }
    #endif
}
