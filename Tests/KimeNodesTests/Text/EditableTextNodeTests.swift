import Foundation
import KimeDisplay
import KimeLayout
@testable import KimeNodes
import KimeText
import KimeUITestSupport
import Testing
import UIKit

// Group: T (text). Upstream: Tests/ASEditableTextNodeTests.mm.

@Suite @MainActor struct EditableTextNodeTests {
    let editableTextNode: EditableTextNode

    init() {
        editableTextNode = EditableTextNode()
        editableTextNode.attributedText = textTestLoremIpsum(didotSmallCaps: false)
    }

    // upstream: ASEditableTextNodeTests.testAllocASEditableTextNode
    @Test func allocEditableTextNode() {
        let node = EditableTextNode()
        #expect(type(of: node) == EditableTextNode.self)
    }

    // upstream: ASEditableTextNodeTests.testUITextInputTraitDefaults
    @Test func textInputTraitDefaults() {
        let node = EditableTextNode()

        // The pending traits (upstream `_ASTextInputTraitsPendingState`).
        #expect(node.autocapitalizationType == .sentences)
        #expect(node.autocorrectionType == .default)
        #expect(node.spellCheckingType == .default)
        #expect(node.keyboardType == .default)
        #expect(node.keyboardAppearance == .default)
        #expect(node.returnKeyType == .default)
        #expect(node.enablesReturnKeyAutomatically == false)
        #expect(node.isSecureTextEntry == false)

        #expect(node.textView.autocapitalizationType == .sentences)
        #expect(node.textView.autocorrectionType == .default)
        #expect(node.textView.spellCheckingType == .default)
        #expect(node.textView.keyboardType == .default)
        #expect(node.textView.keyboardAppearance == .default)
        #expect(node.textView.returnKeyType == .default)
        #expect(node.textView.enablesReturnKeyAutomatically == false)
        #expect(node.textView.isSecureTextEntry == false)
    }

    // upstream: ASEditableTextNodeTests.testUITextInputTraitsSetTraitsBeforeViewLoaded
    @Test func textInputTraitsSetBeforeViewLoaded() {
        // UITextView ignores the first three traits below when secure entry is on, so secure entry is
        // tested on a second node.
        let node = EditableTextNode()
        node.autocapitalizationType = .words
        node.autocorrectionType = .yes
        node.spellCheckingType = .yes
        node.keyboardType = .twitter
        node.keyboardAppearance = .dark
        node.returnKeyType = .go
        node.enablesReturnKeyAutomatically = true

        #expect(node.textView.autocapitalizationType == .words)
        #expect(node.textView.autocorrectionType == .yes)
        #expect(node.textView.spellCheckingType == .yes)
        #expect(node.textView.keyboardType == .twitter)
        #expect(node.textView.keyboardAppearance == .dark)
        #expect(node.textView.returnKeyType == .go)
        #expect(node.textView.enablesReturnKeyAutomatically == true)

        let secureNode = EditableTextNode()
        secureNode.isSecureTextEntry = true
        #expect(secureNode.textView.isSecureTextEntry == true)
    }

    // upstream: ASEditableTextNodeTests.testUITextInputTraitsChangeTraitAfterViewLoaded
    @Test func textInputTraitsChangedAfterViewLoaded() {
        let node = EditableTextNode()
        node.textView.autocapitalizationType = .words
        node.textView.autocorrectionType = .yes
        node.textView.spellCheckingType = .yes
        node.textView.keyboardType = .twitter
        node.textView.keyboardAppearance = .dark
        node.textView.returnKeyType = .go
        node.textView.enablesReturnKeyAutomatically = true

        #expect(node.textView.autocapitalizationType == .words)
        #expect(node.textView.autocorrectionType == .yes)
        #expect(node.textView.spellCheckingType == .yes)
        #expect(node.textView.keyboardType == .twitter)
        #expect(node.textView.keyboardAppearance == .dark)
        #expect(node.textView.returnKeyType == .go)
        #expect(node.textView.enablesReturnKeyAutomatically == true)

        let secureNode = EditableTextNode()
        secureNode.textView.isSecureTextEntry = true
        #expect(secureNode.textView.isSecureTextEntry == true)
    }

    // upstream: ASEditableTextNodeTests.testCalculatedSizeIsGreaterThanOrEqualToConstrainedSize
    @Test func calculatedSizeIsLessThanOrEqualToConstrainedSize() {
        for i in stride(from: 10, to: 500, by: 50) {
            let constrainedSize = CGSize(width: i, height: i)
            let calculatedSize = editableTextNode.measure(sizeRange: SizeRange(min: .zero, max: constrainedSize)).size
            #expect(calculatedSize.width <= constrainedSize.width)
            #expect(calculatedSize.height <= constrainedSize.height)
        }
    }

    // upstream: ASEditableTextNodeTests.testRecalculationOfSizeIsSameAsOriginallyCalculatedSize
    @Test func recalculationOfSizeIsSameAsOriginallyCalculatedSize() {
        for i in stride(from: 10, to: 500, by: 50) {
            let range = SizeRange(min: .zero, max: CGSize(width: i, height: i))
            let calculatedSize = editableTextNode.measure(sizeRange: range).size
            let recalculatedSize = editableTextNode.measure(sizeRange: range).size
            #expect(
                textTestSizesEqual(calculatedSize, recalculatedSize, within: 4),
                "Recalculated size \(recalculatedSize) should be same as original size \(calculatedSize)"
            )
        }
    }

    // upstream: ASEditableTextNodeTests.testRecalculationOfSizeIsSameAsOriginallyCalculatedFloatingPointSize
    @Test func recalculationOfSizeIsSameAsOriginallyCalculatedFloatingPointSize() {
        var i: CGFloat = 10
        while i < 500 {
            let range = SizeRange(min: .zero, max: CGSize(width: i, height: i))
            let calculatedSize = editableTextNode.measure(sizeRange: range).size
            let recalculatedSize = editableTextNode.measure(sizeRange: range).size
            #expect(
                textTestSizesEqual(calculatedSize, recalculatedSize, within: 11),
                "Recalculated size \(recalculatedSize) should be same as original size \(calculatedSize)"
            )
            i *= 1.3
        }
    }

    // upstream: ASDisplayNodeTests.testResponderMethodsBehavior
    // Adapted: upstream compared the window's private `firstResponder` with the text view (and with
    // nil after resigning). Without private API, ask UIKit's own `isFirstResponder` of the text view
    // and of the node's view, the latter through `superIsFirstResponder` so that it bypasses
    // `NodeView`'s forwarding to the node (which would ask the text view again).
    @Test func responderMethodsBehavior() throws {
        let window = makeTestWindow()
        defer { window.isHidden = true }
        let textNode = EditableTextNode()

        // The node must be in a window, otherwise the responder answers are undefined. This also
        // creates the node's view.
        window.add(subnode: textNode)
        window.makeKeyAndVisible()

        #expect(textNode.canBecomeFirstResponder)
        #expect(textNode.becomeFirstResponder())
        #expect(textNode.textView.isFirstResponder)
        #expect(textNode.isFirstResponder)
        let view = try #require(textNode.view as? NodeView)
        #expect(!view.superIsFirstResponder)
        #expect(textNode.resignFirstResponder())

        // Once the node resigns, neither the text view nor the node's view is first responder.
        #expect(!textNode.textView.isFirstResponder)
        #expect(!view.superIsFirstResponder)
        #expect(!textNode.view.isFirstResponder)
        #expect(!textNode.isFirstResponder)
    }
}
