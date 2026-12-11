/// Experimental behaviours that can be switched on through ``KimeConfiguration``.
///
/// Each flag has a stable string name used in configuration dictionaries; bit `i` corresponds to
/// ``allNames``[i].
public struct ExperimentalFeatures: OptionSet, Sendable, Hashable {
    public let rawValue: UInt

    public init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    public static let textNode = ExperimentalFeatures(rawValue: 1 << 0) // exp_text_node
    public static let interfaceStateCoalescing = ExperimentalFeatures(rawValue: 1 << 1) // exp_interface_state_coalesce
    public static let layerDefaults = ExperimentalFeatures(rawValue: 1 << 2) // exp_infer_layer_defaults
    public static let collectionTeardown = ExperimentalFeatures(rawValue: 1 << 3) // exp_collection_teardown
    public static let framesetterCache = ExperimentalFeatures(rawValue: 1 << 4) // exp_framesetter_cache
    public static let skipClearData = ExperimentalFeatures(rawValue: 1 << 5) // exp_skip_clear_data
    public static let didEnterPreloadSkipAutomaticLayout =
        ExperimentalFeatures(rawValue: 1 << 6) // exp_did_enter_preload_skip_asm_layout
    public static let dispatchApply = ExperimentalFeatures(rawValue: 1 << 7) // exp_dispatch_apply
    public static let drawingGlobal = ExperimentalFeatures(rawValue: 1 << 8) // exp_drawing_global
    public static let optimizeDataControllerPipeline =
        ExperimentalFeatures(rawValue: 1 << 9) // exp_optimize_data_controller_pipeline
    public static let disableGlobalTextKitLock =
        ExperimentalFeatures(rawValue: 1 << 10) // exp_disable_global_textkit_lock
    public static let mainThreadOnlyDataController =
        ExperimentalFeatures(rawValue: 1 << 11) // exp_main_thread_only_data_controller
    public static let rangeUpdateOnChangesetUpdate =
        ExperimentalFeatures(rawValue: 1 << 12) // exp_range_update_on_changeset_update
    public static let noTextRendererCache = ExperimentalFeatures(rawValue: 1 << 13) // exp_no_text_renderer_cache
    public static let lockTextRendererCache = ExperimentalFeatures(rawValue: 1 << 14) // exp_lock_text_renderer_cache
    public static let hierarchyDisplayDidFinishIsRecursive =
        ExperimentalFeatures(rawValue: 1 << 15) // exp_hierarchy_display_did_finish_is_recursive
    public static let checkBatchFetchingOnScroll =
        ExperimentalFeatures(rawValue: 1 << 16) // exp_check_batch_fetching_on_scroll
    public static let resolveBackgroundColorWithNodeTraits =
        ExperimentalFeatures(rawValue: 1 << 17) // exp_resolve_background_color_with_node_traits

    /// Every flag, including bits with no feature yet.
    public static let all = ExperimentalFeatures(rawValue: 0xFFFF_FFFF)

    /// The configuration name of each feature, in bit order.
    public static let allNames: [String] = [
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
        "exp_no_text_renderer_cache",
        "exp_lock_text_renderer_cache",
        "exp_hierarchy_display_did_finish_is_recursive",
        "exp_check_batch_fetching_on_scroll",
        "exp_resolve_background_color_with_node_traits",
    ]

    /// The names of the features in this set, in bit order; bits without a name are ignored.
    public var names: [String] {
        Self.allNames.indices.compactMap { bit in
            rawValue & (1 << bit) != 0 ? Self.allNames[bit] : nil
        }
    }

    /// The features named in `names`; unknown names are ignored.
    public init(names: some Sequence<String>) {
        var rawValue: UInt = 0
        for name in names {
            if let bit = Self.allNames.firstIndex(of: name) {
                rawValue |= 1 << bit
            }
        }
        self.init(rawValue: rawValue)
    }
}
