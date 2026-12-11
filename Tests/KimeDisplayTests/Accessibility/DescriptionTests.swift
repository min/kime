@testable import KimeDisplay
import Testing
import UIKit

// New tests for the node description formats (upstream ASDisplayNode.mm "Debugging":
// `description` = ASObjectDescriptionMake(self, propertiesForDescription), `debugDescription` with
// propertiesForDebugDescription, `_recursiveDescriptionHelperWithIndent:` with " | " per level;
// ASDisplayNode+Layout.mm `asciiArtName`). Expected strings follow upstream's formatting.
//
// Group: A (accessibility and extras).

private func descriptionHex(_ object: AnyObject) -> String {
    String(UInt(bitPattern: ObjectIdentifier(object)), radix: 16)
}

@Suite @MainActor struct DescriptionTests {
    // new: description is `<TypeName: 0x…>` with no properties
    @Test func plainDescription() {
        let node = Node()
        let description = node.description
        #expect(description.hasPrefix("<Node: 0x"))
        #expect(description.hasSuffix(">"))
        #expect(description.contains(descriptionHex(node)))
        #expect(!description.contains(";"))
    }

    // new: debugName appears as a bare value, quoted when it has several words
    @Test func descriptionIncludesDebugName() {
        let node = Node()
        node.debugName = "troll"
        #expect(node.description.hasSuffix("; troll>"))

        node.debugName = "big troll"
        #expect(node.description.hasSuffix("; \"big troll\">"))
        #expect(!node.description.contains("debugName"))
    }

    // new: the accessibility identifier follows the debug name in description
    @Test func descriptionIncludesAccessibilityIdentifier() {
        let node = Node()
        node.debugName = "name"
        node.accessibilityIdentifier = "axid"
        #expect(node.description.hasSuffix("; name; axid>"))
    }

    // new: debugDescription has keyed debugName, frame and interface state
    @Test func debugDescriptionProperties() {
        let node = Node()
        node.debugName = "big troll"
        node.frame = CGRect(x: 0, y: 0, width: 100, height: 123)
        let description = node.debugDescription
        #expect(description.hasPrefix("<Node: 0x"))
        #expect(description.contains("debugName = \"big troll\""))
        #expect(description.contains("frame = (0 0; 100 123)"))
        #expect(description.contains("interfaceState = { No state }"))
    }

    // new: a loaded view-backed node names its view, a loaded layer-backed node its layer
    @Test func debugDescriptionNamesViewOrLayer() {
        let viewNode = Node()
        let view = viewNode.view
        #expect(viewNode.debugDescription.contains("view = <NodeView: 0x"))
        #expect(viewNode.debugDescription.contains(descriptionHex(view)))
        #expect(!viewNode.debugDescription.contains("layer = "))

        let layerNode = Node()
        layerNode.isLayerBacked = true
        let layer = layerNode.layer
        #expect(layerNode.debugDescription.contains("layer = <NodeLayer: 0x"))
        #expect(layerNode.debugDescription.contains(descriptionHex(layer)))
        #expect(!layerNode.debugDescription.contains("view = "))
    }

    // new: recursiveDescription prints one debugDescription line per node, indented
    // with " | " per level, each line ending in a newline
    @Test func recursiveDescriptionIndentation() {
        let parent = Node()
        let child = Node()
        child.isLayerBacked = true
        child.debugName = "child"
        let grandchild = Node()
        grandchild.isLayerBacked = true
        let sibling = Node()
        parent.add(subnode: child)
        child.add(subnode: grandchild)
        parent.add(subnode: sibling)

        let expected = parent.debugDescription + "\n"
            + " | " + child.debugDescription + "\n"
            + " |  | " + grandchild.debugDescription + "\n"
            + " | " + sibling.debugDescription + "\n"
        #expect(parent.recursiveDescription == expected)
    }

    // new: asciiArtName is the type name, followed by the debug name in parentheses when set
    @Test func asciiArtNameIncludesDebugName() {
        let node = Node()
        #expect(node.asciiArtName.hasSuffix("Node"))
        #expect(!node.asciiArtName.contains("("))

        node.debugName = "big troll"
        #expect(node.asciiArtName.hasSuffix("Node (big troll)"))
        #expect(node.asciiArtString.contains("big troll"))
    }
}
