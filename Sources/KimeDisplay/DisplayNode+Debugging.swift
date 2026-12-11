import KimeCore
import KimeLayout
import UIKit

extension Node: CustomStringConvertible, CustomDebugStringConvertible, DescriptionProvider,
    DebugDescriptionProvider, DebugNameProvider {
    /// The node and its subtree, one indented line per node.
    nonisolated public var recursiveDescription: String {
        recursiveDescription(indent: "")
    }

    nonisolated private func recursiveDescription(indent: String) -> String {
        var subtree = indent + descriptionForRecursiveDescription + "\n"
        for subnode in subnodes {
            subtree += subnode.recursiveDescription(indent: indent + " | ")
        }
        return subtree
    }

    /// Debug name, accessibility identifier, window frame and view controller (on main),
    /// alpha, frame, interface state, and backing view/layer info.
    nonisolated var basePropertiesForDebugDescription: [DescriptionProperty] {
        var result: [DescriptionProperty] = []
        if let debugName, !debugName.isEmpty {
            result.append(DescriptionProperty("debugName", ObjectDescription.quotedIfMultiword(debugName) ?? debugName))
        }
        if let identifier = accessibilityIdentifier, !identifier.isEmpty {
            result.append(DescriptionProperty("axId", ObjectDescription.quotedIfMultiword(identifier) ?? identifier))
        }

        let (view, layer, isLayerBacked, viewClass, layerClass, hasViewBlock, hasLayerBlock) = withLock {
            (
                storage._view,
                storage._layer,
                storage._flags.layerBacked,
                storage._viewClass,
                storage._layerClass,
                storage._viewBlock != nil,
                storage._layerBlock != nil
            )
        }

        if MainThread.isCurrent {
            MainActor.assumeIsolated {
                let (view, layer) = withLock { (storage._view, storage._layer) }
                if let layer, let window = Self.window(of: layer) {
                    result.append(DescriptionProperty("frameInWindow", layer.convert(layer.bounds, to: window.layer)))
                }
                if let viewController = view?.closestViewController {
                    result.append(DescriptionProperty("viewController", ObjectDescription.tiny(viewController)))
                }
            }
        }

        result.append(DescriptionProperty("alpha", alpha))
        result.append(DescriptionProperty("frame", frame))
        result.append(DescriptionProperty("interfaceState", interfaceState.description))

        if let view {
            result.append(DescriptionProperty("view", ObjectDescription.tiny(view)))
        } else if let layer {
            result.append(DescriptionProperty("layer", ObjectDescription.tiny(layer)))
        } else if hasViewBlock {
            result.append(DescriptionProperty("viewBlock", "<block>"))
        } else if hasLayerBlock {
            result.append(DescriptionProperty("layerBlock", "<block>"))
        } else if !isLayerBacked {
            result.append(DescriptionProperty("viewClass", String(describing: viewClass)))
        } else {
            result.append(DescriptionProperty("layerClass", String(describing: layerClass)))
        }
        return result
    }

    /// Ascii-art name: the type name plus `debugName`.
    nonisolated public var asciiArtName: String {
        debugName.map { "\(type(of: self)) (\($0))" } ?? String(describing: type(of: self))
    }

    /// Ascii-art box of the node.
    nonisolated public var asciiArtString: String {
        LayoutContainerAsciiArt.string(children: [], parentName: asciiArtName)
    }
}

extension NodeLayer {
    /// The layer description, including its associated node.
    open override var debugDescription: String {
        description
    }
}
