import Dispatch
import Synchronization

/// Holds the active configuration and reports experiment activation to its hooks. Framework components
/// use ``shared`` by default and can accept a separate manager.
public final class KimeConfigurationManager: Sendable {
    /// The manager the framework uses.
    public static let shared = KimeConfigurationManager()

    private struct State {
        var configuration: KimeConfiguration
        var frameworkInitialized = false
    }

    private let state: Mutex<State>
    /// Features activated at least once since creation or the last reset.
    private let activated = Atomic<UInt>(0)
    /// `state.configuration.experimentalFeatures`, mirrored (written under the state lock) so that
    /// ``activate(feature:)`` needs neither the lock nor a copy of the configuration (it runs several
    /// times per interface-state change).
    private let enabledFeatures: Atomic<UInt>
    /// Serial queue on which activation hooks are invoked.
    private let notificationQueue = DispatchQueue(label: "Kime.KimeConfigurationManager.notify")

    /// Creates a manager with `configuration`.
    public init(configuration: KimeConfiguration = .default) {
        state = Mutex(State(configuration: configuration))
        enabledFeatures = Atomic(configuration.experimentalFeatures.rawValue)
    }

    /// The active configuration.
    public var configuration: KimeConfiguration {
        state.withLock { $0.configuration }
    }

    /// Replaces the configuration. Call before the framework is used; installing after a feature
    /// has been activated fails a debug assertion (activation results may already be cached by
    /// callers).
    public func install(configuration: KimeConfiguration) {
        assert(
            activated.load(ordering: .relaxed) == 0,
            "Install the configuration before the framework activates any experimental feature"
        )
        state.withLock {
            $0.configuration = configuration
            enabledFeatures.store(configuration.experimentalFeatures.rawValue, ordering: .relaxed)
        }
    }

    /// Returns whether a feature is enabled. Its first activation asynchronously notifies the
    /// activation hook regardless of the result. Pass exactly one feature.
    public func activate(feature: ExperimentalFeatures) -> Bool {
        assert(feature.rawValue.nonzeroBitCount == 1, "Cannot activate multiple features at once with this method.")
        // Fast path, once activated: one relaxed load each, no lock and no read-modify-write on the
        // shared counter.
        if activated.load(ordering: .relaxed) & feature.rawValue == 0 {
            notifyActivation(of: feature)
        }
        return enabledFeatures.load(ordering: .relaxed) & feature.rawValue != 0
    }

    /// Records the first activation of `feature` and notifies the hook (exactly once per
    /// feature, even if several threads activate it at the same time).
    private func notifyActivation(of feature: ExperimentalFeatures) {
        // Call out whether or not the feature is enabled: A/B testing needs control users too.
        let previouslyActivated = activated.bitwiseOr(feature.rawValue, ordering: .relaxed).oldValue
        let newlyActivated = ExperimentalFeatures(rawValue: feature.rawValue & ~previouslyActivated)
        if !newlyActivated.isEmpty, let handler = configuration.onExperimentalFeaturesActivated {
            notificationQueue.async {
                handler(newlyActivated)
            }
        }
    }

    /// Notifies the hook that the framework initialized. Must be called once; a second call
    /// fails a debug assertion and is ignored.
    @MainActor package func frameworkDidInitialize() {
        let handler: (@MainActor @Sendable () -> Void)?? = state.withLock { state in
            if state.frameworkInitialized {
                return .none
            }
            state.frameworkInitialized = true
            return .some(state.configuration.onFrameworkInitialized)
        }
        guard let handler else {
            assertionFailure("Framework initialized twice.")
            return
        }
        handler?()
    }

    /// Test hook (`+test_resetWithConfiguration:`): installs `configuration` (or the default) and
    /// forgets which features were activated.
    package func resetForTesting(with configuration: KimeConfiguration?) {
        state.withLock {
            let newConfiguration = configuration ?? .default
            $0.configuration = newConfiguration
            enabledFeatures.store(newConfiguration.experimentalFeatures.rawValue, ordering: .relaxed)
        }
        activated.store(0, ordering: .relaxed)
    }
}
