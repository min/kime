@testable import KimeCore
import Testing

/// The features upstream's test enumerates (AS_ENABLE_TEXTNODE on), in bit order.
private let features: [ExperimentalFeatures] = [
    .textNode,
    .interfaceStateCoalescing,
    .layerDefaults,
    .collectionTeardown,
    .framesetterCache,
    .skipClearData,
    .didEnterPreloadSkipAutomaticLayout,
    .dispatchApply,
    .drawingGlobal,
    .optimizeDataControllerPipeline,
    .disableGlobalTextKitLock,
    .mainThreadOnlyDataController,
    .rangeUpdateOnChangesetUpdate,
]

private let names = [
    "exp_text_node",
    "exp_interface_state_coalesce",
    "exp_infer_layer_defaults",
    "exp_collection_teardown",
    "exp_framesetter_cache",
    "exp_skip_clear_data",
    "exp_did_enter_preload_skip_asm_layout",
    "exp_dispatch_apply",
    "exp_drawing_global",
    "exp_optimize_data_controller_pipeline",
    "exp_disable_global_textkit_lock",
    "exp_main_thread_only_data_controller",
    "exp_range_update_on_changeset_update",
]

private var allFeatures: ExperimentalFeatures {
    features.reduce(into: []) { $0.formUnion($1) }
}

@Suite struct ConfigurationTests {
    // upstream: ASConfigurationTests.testExperimentalFeatureConfig
    // Adapted: uses a private KimeConfigurationManager instead of resetting the shared one, so it can
    // run in parallel with other tests. Upstream's "exactly two callbacks" (assertForOverFulfill)
    // is checked by re-activating both features and then awaiting a third, distinct callback:
    // the notification queue is serial, so any duplicate would arrive first.
    @Test(.timeLimit(.minutes(1))) func experimentalFeatureConfig() async {
        let (activations, continuation) = AsyncStream<ExperimentalFeatures>.makeStream()
        let manager = KimeConfigurationManager(
            configuration: KimeConfiguration(
                experimentalFeatures: .layerDefaults,
                onExperimentalFeaturesActivated: { features in
                    continuation.yield(features)
                }
            )
        )
        var callbacks = activations.makeAsyncIterator()

        // Activating the enabled experiment works, and calls back.
        #expect(manager.activate(feature: .layerDefaults))
        // Activating a disabled experiment fails, but still calls back.
        #expect(!manager.activate(feature: .textNode))
        #expect(await callbacks.next() == .layerDefaults)
        #expect(await callbacks.next() == .textNode)

        // No further callbacks for features already activated.
        #expect(manager.activate(feature: .layerDefaults))
        #expect(!manager.activate(feature: .textNode))
        #expect(!manager.activate(feature: .dispatchApply))
        #expect(await callbacks.next() == .dispatchApply)
    }

    // upstream: ASConfigurationTests.testMappingNamesToFlags
    @Test func mappingNamesToFlags() {
        // Throw in a bad bit.
        let featuresWithBadBit = allFeatures.union(ExperimentalFeatures(rawValue: 1 << 22))
        #expect(featuresWithBadBit.names == names)
    }

    // upstream: ASConfigurationTests.testMappingFlagsFromNames
    @Test func mappingFlagsFromNames() {
        // Throw in a bad name.
        #expect(ExperimentalFeatures(names: names + ["__invalid_name"]) == allFeatures)
    }

    // upstream: ASConfigurationTests.testFlagMatchName
    @Test func flagMatchName() {
        for (feature, name) in zip(features, names) {
            #expect(ExperimentalFeatures(names: [name]) == feature)
        }
    }

    // upstream: ASConfigurationTests.testNameMatchFlag
    @Test func nameMatchFlag() {
        for (feature, name) in zip(features, names) {
            #expect(feature.names == [name])
        }
    }

    // new: `all` maps to every name, in bit order (upstream ASExperimentalFeaturesGetNames fast path)
    @Test func allMapsToAllNames() {
        #expect(ExperimentalFeatures.all.names == ExperimentalFeatures.allNames)
        #expect(ExperimentalFeatures.allNames.count == 18)
        #expect(ExperimentalFeatures.allNames.last == "exp_resolve_background_color_with_node_traits")
        #expect(ExperimentalFeatures.resolveBackgroundColorWithNodeTraits.names == [ExperimentalFeatures.allNames[17]])
    }

    // new: dictionary initialiser reads experimental_features, even from another schema version
    @Test func dictionaryInitialiser() {
        let current = KimeConfiguration(dictionary: [
            "version": 1,
            "experimental_features": ["exp_dispatch_apply", "exp_text_node", "bogus"],
        ])
        #expect(current.experimentalFeatures == [.dispatchApply, .textNode])
        #expect(current.onExperimentalFeaturesActivated == nil)

        let old = KimeConfiguration(dictionary: ["version": 0, "experimental_features": ["exp_drawing_global"]])
        #expect(old.experimentalFeatures == .drawingGlobal)

        #expect(KimeConfiguration(dictionary: [:]).experimentalFeatures == [])
        #expect(KimeConfiguration(dictionary: ["experimental_features": "not an array"]).experimentalFeatures == [])
    }

    // new: the default configuration enables nothing
    @Test func defaultConfiguration() {
        #expect(KimeConfiguration.default.experimentalFeatures == [])
        let manager = KimeConfigurationManager()
        #expect(!manager.activate(feature: .interfaceStateCoalescing))
    }

    // new: resetForTesting installs a configuration and forgets activations
    @Test(.timeLimit(.minutes(1))) func resetForTesting() async {
        let (activations, continuation) = AsyncStream<ExperimentalFeatures>.makeStream()
        let manager = KimeConfigurationManager()
        #expect(!manager.activate(feature: .drawingGlobal))
        manager.resetForTesting(with: KimeConfiguration(
            experimentalFeatures: .drawingGlobal,
            onExperimentalFeaturesActivated: { features in
                continuation.yield(features)
            }
        ))
        var callbacks = activations.makeAsyncIterator()
        #expect(manager.activate(feature: .drawingGlobal))
        #expect(await callbacks.next() == .drawingGlobal)

        manager.resetForTesting(with: nil)
        #expect(!manager.activate(feature: .drawingGlobal))
        #expect(manager.configuration.experimentalFeatures == [])
    }

    // new: install replaces the configuration before first use
    @Test func install() {
        let manager = KimeConfigurationManager()
        manager.install(configuration: KimeConfiguration(experimentalFeatures: .skipClearData))
        #expect(manager.configuration.experimentalFeatures == .skipClearData)
        #expect(manager.activate(feature: .skipClearData))
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // new: activating several features at once fails a debug assertion
        @Test func activatingSeveralFeaturesTraps() async {
            await #expect(processExitsWith: .failure) {
                _ = KimeConfigurationManager().activate(feature: [.textNode, .layerDefaults])
            }
        }
    #endif
}
