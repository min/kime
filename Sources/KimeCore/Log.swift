import os
import Synchronization

/// The framework's loggers, one per category (upstream `ASLog`).
///
/// Messages are logged at the appropriate system level (mostly `debug`, which the system discards
/// in production). ``disable()`` silences every category at runtime.
package enum Log {
    static let subsystem = "Kime"

    private static let enabled = Atomic<Bool>(true)
    private static let disabledLogger = Logger(.disabled)

    private static let nodeLogger = Logger(subsystem: subsystem, category: "Node")
    private static let layoutLogger = Logger(subsystem: subsystem, category: "Layout")
    private static let displayLogger = Logger(subsystem: subsystem, category: "Display")
    private static let collectionLogger = Logger(subsystem: subsystem, category: "Collection")
    private static let imageLoadingLogger = Logger(subsystem: subsystem, category: "ImageLoading")

    /// Disables all framework logging (`ASDisableLogging`).
    package static func disable() {
        enabled.store(false, ordering: .relaxed)
    }

    /// Restores logging disabled by ``disable()`` (`ASEnableLogging`).
    package static func enable() {
        enabled.store(true, ordering: .relaxed)
    }

    /// Whether logging is enabled.
    package static var isEnabled: Bool {
        enabled.load(ordering: .relaxed)
    }

    package static var node: Logger {
        isEnabled ? nodeLogger : disabledLogger
    }

    package static var layout: Logger {
        isEnabled ? layoutLogger : disabledLogger
    }

    package static var display: Logger {
        isEnabled ? displayLogger : disabledLogger
    }

    package static var collection: Logger {
        isEnabled ? collectionLogger : disabledLogger
    }

    package static var imageLoading: Logger {
        isEnabled ? imageLoadingLogger : disabledLogger
    }
}
