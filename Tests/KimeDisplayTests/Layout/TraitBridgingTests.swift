@testable import KimeDisplay
import KimeLayout
import KimeUITestSupport
import Testing
import UIKit

// New tests for the UITraitCollection bridging that replaces upstream's ASTraitCollection object
// (`ASPrimitiveTraitCollectionFromUITraitCollection` / `ASPrimitiveTraitCollectionToUITraitCollection`)
// and for trait propagation on nodes (`setPrimitiveTraitCollection:`, `ASTraitCollectionPropagateDown`).
// Group: L.

/// A trait collection with every modelled trait set to a non-default value.
private func fullySpecifiedTraits() -> TraitCollection {
    var traits = TraitCollection()
    traits.horizontalSizeClass = .compact
    traits.verticalSizeClass = .regular
    traits.displayScale = 3
    traits.displayGamut = .p3
    traits.userInterfaceIdiom = .pad
    traits.layoutDirection = .rightToLeft
    traits.userInterfaceStyle = .dark
    traits.preferredContentSizeCategory = TraitCollection
        .ContentSizeCategory(rawValue: UIContentSizeCategory.extraLarge.rawValue)
    traits.userInterfaceLevel = .elevated
    traits.accessibilityContrast = .high
    traits.legibilityWeight = .bold
    return traits
}

/// The UIKit equivalent of `fullySpecifiedTraits()`.
@MainActor private func fullySpecifiedUITraits() -> UITraitCollection {
    UITraitCollection { @MainActor traits in
        traits.horizontalSizeClass = .compact
        traits.verticalSizeClass = .regular
        traits.displayScale = 3
        traits.displayGamut = .P3
        traits.userInterfaceIdiom = .pad
        traits.layoutDirection = .rightToLeft
        traits.userInterfaceStyle = .dark
        traits.preferredContentSizeCategory = .extraLarge
        traits.userInterfaceLevel = .elevated
        traits.accessibilityContrast = .high
        traits.legibilityWeight = .bold
    }
}

/// Records `asyncTraitCollectionDidChange(previous:)`.
private final class TraitRecordingNode: Node {
    nonisolated let previousTraits = CallRecorder<TraitCollection>()

    override func asyncTraitCollectionDidChange(previous: TraitCollection) {
        previousTraits.append(previous)
        super.asyncTraitCollectionDidChange(previous: previous)
    }
}

@Suite @MainActor struct TraitBridgingTests {
    // new: TraitCollection(uiTraitCollection:) reads every modelled trait
    @Test func initFromUITraitCollectionReadsEveryTrait() {
        let traits = TraitCollection(uiTraitCollection: fullySpecifiedUITraits())
        #expect(traits.horizontalSizeClass == .compact)
        #expect(traits.verticalSizeClass == .regular)
        #expect(traits.displayScale == 3)
        #expect(traits.displayGamut == .p3)
        #expect(traits.userInterfaceIdiom == .pad)
        #expect(traits.layoutDirection == .rightToLeft)
        #expect(traits.userInterfaceStyle == .dark)
        #expect(traits.preferredContentSizeCategory.rawValue == UIContentSizeCategory.extraLarge.rawValue)
        #expect(traits.userInterfaceLevel == .elevated)
        #expect(traits.accessibilityContrast == .high)
        #expect(traits.legibilityWeight == .bold)
        #expect(traits.containerSize == .zero)
    }

    // new: uiTraitCollection writes every modelled trait
    @Test func uiTraitCollectionWritesEveryTrait() {
        let ui = fullySpecifiedTraits().uiTraitCollection
        #expect(ui.horizontalSizeClass == .compact)
        #expect(ui.verticalSizeClass == .regular)
        #expect(ui.displayScale == 3)
        #expect(ui.displayGamut == .P3)
        #expect(ui.userInterfaceIdiom == .pad)
        #expect(ui.layoutDirection == .rightToLeft)
        #expect(ui.userInterfaceStyle == .dark)
        #expect(ui.preferredContentSizeCategory == .extraLarge)
        #expect(ui.userInterfaceLevel == .elevated)
        #expect(ui.accessibilityContrast == .high)
        #expect(ui.legibilityWeight == .bold)
    }

    // new: TraitCollection → UITraitCollection → TraitCollection is the identity
    @Test func roundTripFromTraitCollection() {
        let traits = fullySpecifiedTraits()
        #expect(TraitCollection(uiTraitCollection: traits.uiTraitCollection) == traits)
    }

    // new: UITraitCollection → TraitCollection → UITraitCollection keeps every modelled trait
    @Test func roundTripFromUITraitCollection() {
        let original = fullySpecifiedUITraits()
        let roundTripped = TraitCollection(uiTraitCollection: original).uiTraitCollection
        #expect(roundTripped.horizontalSizeClass == original.horizontalSizeClass)
        #expect(roundTripped.verticalSizeClass == original.verticalSizeClass)
        #expect(roundTripped.displayScale == original.displayScale)
        #expect(roundTripped.displayGamut == original.displayGamut)
        #expect(roundTripped.userInterfaceIdiom == original.userInterfaceIdiom)
        #expect(roundTripped.layoutDirection == original.layoutDirection)
        #expect(roundTripped.userInterfaceStyle == original.userInterfaceStyle)
        #expect(roundTripped.preferredContentSizeCategory == original.preferredContentSizeCategory)
        #expect(roundTripped.userInterfaceLevel == original.userInterfaceLevel)
        #expect(roundTripped.accessibilityContrast == original.accessibilityContrast)
        #expect(roundTripped.legibilityWeight == original.legibilityWeight)
    }

    // new: unspecified traits stay unspecified in both directions
    @Test func unspecifiedStaysUnspecified() {
        #expect(TraitCollection(uiTraitCollection: UITraitCollection()) == TraitCollection.default)

        let ui = TraitCollection.default.uiTraitCollection
        #expect(ui.horizontalSizeClass == .unspecified)
        #expect(ui.verticalSizeClass == .unspecified)
        #expect(ui.displayScale == 0)
        #expect(ui.displayGamut == .unspecified)
        #expect(ui.userInterfaceIdiom == .unspecified)
        #expect(ui.layoutDirection == .unspecified)
        #expect(ui.userInterfaceStyle == .unspecified)
        #expect(ui.preferredContentSizeCategory == .unspecified)
        #expect(ui.userInterfaceLevel == .unspecified)
        #expect(ui.accessibilityContrast == .unspecified)
        #expect(ui.legibilityWeight == .unspecified)
    }

    // new: a partially specified collection keeps the unspecified traits unspecified
    @Test func partiallySpecifiedRoundTrip() {
        var traits = TraitCollection()
        traits.userInterfaceStyle = .dark
        traits.horizontalSizeClass = .regular
        let roundTripped = TraitCollection(uiTraitCollection: traits.uiTraitCollection)
        #expect(roundTripped == traits)
        #expect(roundTripped.verticalSizeClass == .unspecified)
        #expect(roundTripped.legibilityWeight == .unspecified)
    }

    // new: containerSize has no UIKit equivalent and is dropped by the conversion
    @Test func containerSizeIsDropped() {
        var traits = fullySpecifiedTraits()
        traits.containerSize = CGSize(width: 320, height: 480)

        let roundTripped = TraitCollection(uiTraitCollection: traits.uiTraitCollection)
        #expect(roundTripped.containerSize == .zero)

        var expected = traits
        expected.containerSize = .zero
        #expect(roundTripped == expected)
    }

    // new: setting a node's traitCollection calls asyncTraitCollectionDidChange(previous:) only
    // when the value changes
    @Test func settingTraitCollectionNotifiesOnlyOnChange() {
        let node = TraitRecordingNode()
        #expect(node.traitCollection == TraitCollection.default)

        let traits = fullySpecifiedTraits()
        node.traitCollection = traits
        #expect(node.traitCollection == traits)
        #expect(node.previousTraits.values == [TraitCollection.default])

        node.traitCollection = traits
        #expect(node.previousTraits.count == 1, "setting an equal value does not notify")

        var other = traits
        other.userInterfaceStyle = .light
        node.traitCollection = other
        #expect(node.previousTraits.values == [TraitCollection.default, traits])
    }

    // new: setting traitCollection off the main thread notifies on that thread
    @Test func settingTraitCollectionOffMainNotifies() {
        let node = TraitRecordingNode()
        let traits = fullySpecifiedTraits()
        runOnBackgroundThread {
            node.traitCollection = traits
        }
        #expect(node.previousTraits.values == [TraitCollection.default])
        #expect(node.traitCollection == traits)
    }

    // new: adding a subnode propagates the supernode's traits down its subtree
    @Test func addingSubnodePropagatesTraits() {
        let traits = fullySpecifiedTraits()
        let supernode = Node()
        supernode.traitCollection = traits

        let child = TraitRecordingNode()
        let grandchild = TraitRecordingNode()
        child.add(subnode: grandchild)
        #expect(grandchild.traitCollection == TraitCollection.default)

        supernode.add(subnode: child)
        #expect(child.traitCollection == traits)
        #expect(grandchild.traitCollection == traits)
        #expect(child.previousTraits.values == [TraitCollection.default])
        #expect(grandchild.previousTraits.values == [TraitCollection.default])
    }
}
