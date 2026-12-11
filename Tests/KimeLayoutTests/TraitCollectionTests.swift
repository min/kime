import CoreGraphics
@testable import KimeLayout
import Testing

/// No upstream test file covers ASPrimitiveTraitCollection; these cover ASTraitCollection.mm behaviour.
@Suite struct TraitCollectionTests {
    // new: ASPrimitiveTraitCollectionMakeDefault values
    @Test func defaults() {
        let traits = TraitCollection.default
        #expect(traits.userInterfaceIdiom == .unspecified)
        #expect(traits.forceTouchCapability == .unknown)
        #expect(traits.displayScale == 0)
        #expect(traits.horizontalSizeClass == .unspecified)
        #expect(traits.verticalSizeClass == .unspecified)
        #expect(traits.containerSize == .zero)
        #expect(traits.displayGamut == .unspecified)
        #expect(traits.preferredContentSizeCategory == .unspecified)
        #expect(traits.layoutDirection == .unspecified)
        #expect(traits.userInterfaceStyle == .unspecified)
        #expect(traits.userInterfaceLevel == .unspecified)
        #expect(traits.accessibilityContrast == .unspecified)
        #expect(traits.legibilityWeight == .unspecified)
    }

    // new: equality compares every field (ASPrimitiveTraitCollectionIsEqualToASPrimitiveTraitCollection)
    @Test func equality() {
        var a = TraitCollection()
        var b = TraitCollection()
        #expect(a == b)
        a.containerSize = CGSize(width: 320, height: 480)
        #expect(a != b)
        b.containerSize = CGSize(width: 320, height: 480)
        #expect(a == b)
        b.legibilityWeight = .bold
        #expect(a != b)
    }

    // new: raw values match UIKit's so KimeDisplay can bridge by raw value
    @Test func rawValuesMatchUIKit() {
        #expect(TraitCollection.SizeClass.regular.rawValue == 2)
        #expect(TraitCollection.UserInterfaceIdiom.pad.rawValue == 1)
        #expect(TraitCollection.DisplayGamut.p3.rawValue == 1)
        #expect(TraitCollection.UserInterfaceStyle.dark.rawValue == 2)
        #expect(TraitCollection.LayoutDirection.rightToLeft.rawValue == 1)
    }

    // new: description names the traits (NSStringFromASPrimitiveTraitCollection)
    @Test func descriptionMentionsTraits() {
        var traits = TraitCollection()
        traits.userInterfaceIdiom = .phone
        #expect(traits.description.contains("Phone"))
    }
}
