@testable import KimeDisplay
import KimeLayout
import KimeUITestSupport
import Testing
import UIKit

// new: a layer has no trait collection of its own, so a layer-backed node resolves a dynamic background
// colour for the node's traits, whether the colour was set before or after the layer was loaded.

@Suite @MainActor struct LayerBackedBackgroundColorTests {
    private var darkTraits: TraitCollection {
        var traits = TraitCollection()
        traits.userInterfaceStyle = .dark
        return traits
    }

    private var lightTraits: TraitCollection {
        var traits = TraitCollection()
        traits.userInterfaceStyle = .light
        return traits
    }

    // new: set before the layer loads (the pending state), for both styles whatever the current one is
    @Test func colourSetBeforeLoadIsResolvedForTheNodesTraits() {
        for traits in [darkTraits, lightTraits] {
            let node = Node()
            node.isLayerBacked = true
            node.traitCollection = traits
            node.backgroundColor = .separator
            node.frame = CGRect(x: 0, y: 0, width: 10, height: 1)
            #expect(node.layer.backgroundColor == UIColor.separator.resolved(for: traits).cgColor)
        }
    }

    // new: set once loaded
    @Test func colourSetAfterLoadIsResolvedForTheNodesTraits() {
        let node = Node()
        node.isLayerBacked = true
        node.traitCollection = darkTraits
        _ = node.layer
        node.backgroundColor = .separator
        #expect(node.layer.backgroundColor == UIColor.separator.resolved(for: darkTraits).cgColor)
    }

    // new: a pending `nil` clears nothing it should not, and a plain colour is applied as it is
    @Test func plainAndMissingColoursLoadAsTheyAre() {
        let plain = Node()
        plain.isLayerBacked = true
        plain.traitCollection = darkTraits
        plain.backgroundColor = .red
        #expect(plain.layer.backgroundColor == UIColor.red.cgColor)

        let none = Node()
        none.isLayerBacked = true
        none.traitCollection = darkTraits
        #expect(none.layer.backgroundColor == nil)
    }
}
