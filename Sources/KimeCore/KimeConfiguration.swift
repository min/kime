/// Framework configuration. Install it with ``KimeConfigurationManager/install(configuration:)`` before using Kime.
public struct KimeConfiguration: Sendable {
    /// The schema version this build understands.
    public static let currentSchemaVersion = 1

    /// The experimental features to enable.
    public var experimentalFeatures: ExperimentalFeatures

    /// Called on a private serial queue when the framework first evaluates an experimental feature
    /// (whether enabled or not, so A/B experiments activate control users too).
    public var onExperimentalFeaturesActivated: (@Sendable (ExperimentalFeatures) -> Void)?

    /// Called once on the main actor when the framework initializes.
    public var onFrameworkInitialized: (@MainActor @Sendable () -> Void)?

    /// Creates a configuration with the given features and lifecycle hooks.
    public init(
        experimentalFeatures: ExperimentalFeatures = [],
        onExperimentalFeaturesActivated: (@Sendable (ExperimentalFeatures) -> Void)? = nil,
        onFrameworkInitialized: (@MainActor @Sendable () -> Void)? = nil
    ) {
        self.experimentalFeatures = experimentalFeatures
        self.onExperimentalFeaturesActivated = onExperimentalFeaturesActivated
        self.onFrameworkInitialized = onFrameworkInitialized
    }

    /// Reads the integer `version` and array of `experimental_features` strings from a configuration
    /// dictionary. Unknown feature names are ignored. A differing schema version logs a warning and the
    /// dictionary is still read.
    public init(dictionary: [String: Any]) {
        let version = dictionary["version"] as? Int ?? 0
        if version != Self.currentSchemaVersion {
            Log.node.warning(
                "Kime warning: configuration schema is old version (\(version) vs \(Self.currentSchemaVersion))"
            )
        }
        let names = dictionary["experimental_features"] as? [String] ?? []
        self.init(experimentalFeatures: ExperimentalFeatures(names: names))
    }

    /// The configuration used when none is installed. No experiments are enabled.
    public static var `default`: KimeConfiguration {
        KimeConfiguration()
    }
}
