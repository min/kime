import Synchronization

/// Records what selection copies instead of the real pasteboard (which can block a test process).
final class FakePasteboard: Sendable {
    let strings = Mutex<[String]>([])

    var last: String? {
        strings.withLock { $0.last }
    }
}
