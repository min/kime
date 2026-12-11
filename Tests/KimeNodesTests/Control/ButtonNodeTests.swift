@testable import KimeNodes
import KimeText
import Testing
import UIKit

// Group: C (controls).
// Upstream: Tests/ASButtonNodeTests.mm.

@Suite @MainActor struct ButtonNodeTests {
    // upstream: ASButtonNodeTests.testAccessibility
    @Test func accessibility() {
        // Setup a button with some title.
        let buttonNode = ButtonNode()
        let title = "foo"
        buttonNode.set(title: title, font: nil, color: nil, state: .normal)

        // Verify accessibility properties.
        #expect(buttonNode.accessibilityTraits == .button, "Should have button accessibility trait")
        #expect(
            buttonNode.defaultAccessibilityTraits == .button,
            "Default accessibility traits should return button accessibility trait"
        )
        #expect(buttonNode.accessibilityLabel == title, "Accessibility label is incorrectly set")
        #expect(buttonNode.defaultAccessibilityLabel == title, "Default accessibility label incorrectly returned")

        // Disable the button and verify that accessibility traits has been updated correctly.
        buttonNode.isEnabled = false
        let disabledButtonTrait: UIAccessibilityTraits = [.button, .notEnabled]
        #expect(
            buttonNode.accessibilityTraits == disabledButtonTrait,
            "Should have disabled button accessibility trait"
        )
        #expect(
            buttonNode.defaultAccessibilityTraits == disabledButtonTrait,
            "Default accessibility traits should return disabled button accessibility trait"
        )
    }

    // upstream: ASButtonNodeTests.testAccessibilityWithoutATitle
    /// A button without a title but with an explicit accessibility label keeps that label when its
    /// state changes, instead of going back to the default label.
    @Test func accessibilityWithoutATitle() {
        let buttonNode = ButtonNode()
        buttonNode.accessibilityLabel = "My Test"
        // Make sure the title node is not nil.
        buttonNode.titleNode.placeholderColor = .white
        buttonNode.isSelected = true
        #expect(buttonNode.accessibilityLabel == "My Test")
    }

    // upstream: ASButtonNodeTests.testUpdateTitle
    @Test func updateTitle() {
        let title = AttributedText(string: "MyTitle")
        let buttonNode = ButtonNode()
        buttonNode.set(attributedTitle: title, state: .normal)
        #expect(buttonNode.attributedTitle(state: .normal) == title)
        #expect(buttonNode.titleNode.attributedText == title)
    }
}
