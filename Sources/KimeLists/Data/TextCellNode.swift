import KimeDisplay
import KimeLayout
import KimeNodes
import KimeText
import Synchronization
import UIKit

/// A simple label-style cell node.
open class TextCellNode: CellNode {
    nonisolated public static let defaultFontSize: CGFloat = 18
    nonisolated public static let defaultHorizontalPadding: CGFloat = 15
    nonisolated public static let defaultVerticalPadding: CGFloat = 11

    nonisolated public static var defaultTextAttributes: [NSAttributedString.Key: Any] {
        [.font: UIFont.systemFont(ofSize: defaultFontSize)]
    }

    nonisolated public static var defaultTextInsets: UIEdgeInsets {
        UIEdgeInsets(
            top: defaultVerticalPadding, left: defaultHorizontalPadding,
            bottom: defaultVerticalPadding, right: defaultHorizontalPadding
        )
    }

    struct TextCellState: Sendable {
        var text: String?
        var attributesCarrier: AttributedText
        var textInsets: UIEdgeInsets
    }

    nonisolated public let textNode: TextNode
    nonisolated let textCellState: Mutex<TextCellState>

    nonisolated public convenience override init() {
        self.init(textAttributes: Self.defaultTextAttributes, textInsets: Self.defaultTextInsets)
    }

    nonisolated public init(textAttributes: [NSAttributedString.Key: Any], textInsets: UIEdgeInsets) {
        textCellState = Mutex(TextCellState(
            text: nil,
            attributesCarrier: Self.carrier(for: textAttributes),
            textInsets: textInsets
        ))
        textNode = TextNode()
        super.init()
        managesSubnodes = true
    }

    nonisolated public var text: String? {
        get { textCellState.withLock { $0.text } }
        set {
            updateTextState { state in
                guard state.text != newValue else { return false }
                state.text = newValue
                return true
            }
        }
    }

    nonisolated public var textAttributes: [NSAttributedString.Key: Any] {
        get { textCellState.withLock { $0.attributesCarrier }.attributedString.attributes(at: 0, effectiveRange: nil) }
        set {
            let carrier = Self.carrier(for: newValue)
            updateTextState { state in
                guard state.attributesCarrier != carrier else { return false }
                state.attributesCarrier = carrier
                return true
            }
        }
    }

    nonisolated public var textInsets: UIEdgeInsets {
        get { textCellState.withLock { $0.textInsets } }
        set {
            let changed = textCellState.withLock { state -> Bool in
                guard state.textInsets != newValue else { return false }
                state.textInsets = newValue
                return true
            }
            if changed {
                setNeedsLayout()
            }
        }
    }

    nonisolated open override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        let insets = textInsets
        return InsetLayout(
            insets: LayoutInsets(top: insets.top, left: insets.left, bottom: insets.bottom, right: insets.right),
            child: textNode
        )
    }

    nonisolated private func updateTextState(_ mutate: (inout TextCellState) -> Bool) {
        let update: AttributedText?? = textCellState.withLock { state in
            guard mutate(&state) else { return .none }
            return .some(state.text.map {
                AttributedText(
                    string: $0,
                    attributes: state.attributesCarrier.attributedString.attributes(at: 0, effectiveRange: nil)
                )
            })
        }
        if case .some(let attributedText) = update {
            textNode.attributedText = attributedText
            setNeedsLayout()
        }
    }

    nonisolated private static func carrier(for attributes: [NSAttributedString.Key: Any]) -> AttributedText {
        AttributedText(string: " ", attributes: attributes)
    }
}
