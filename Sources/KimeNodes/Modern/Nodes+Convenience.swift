import KimeDisplay
import KimeText
import UIKit

// Convenience initialisers for the common nodes. They only set existing properties, so everything
// they do can also be written out with the designated `init()` and setters.

public extension TextNode {
    /// A text node showing `text` with an optional font, colour, alignment and line limit
    /// (0, the default, means no limit).
    nonisolated convenience init(
        text: String,
        font: UIFont? = nil,
        color: UIColor? = nil,
        alignment: NSTextAlignment? = nil,
        lineLimit: Int = 0
    ) {
        self.init()
        attributedText = AttributedText(string: text, font: font, color: color, alignment: alignment)
        if lineLimit != 0 {
            self.lineLimit = lineLimit
        }
    }

    /// A text node showing `attributedText`, with an optional line limit (0 means no limit).
    nonisolated convenience init(attributedText: AttributedText, lineLimit: Int = 0) {
        self.init()
        self.attributedText = attributedText
        if lineLimit != 0 {
            self.lineLimit = lineLimit
        }
    }

    /// A text node showing a Swift `AttributedString`, with an optional line limit.
    nonisolated convenience init(swiftAttributedString: AttributedString, lineLimit: Int = 0) {
        self.init(attributedText: AttributedText(swiftAttributedString: swiftAttributedString), lineLimit: lineLimit)
    }

    /// Sets the text to `text` with an optional font and colour.
    nonisolated func set(text: String, font: UIFont? = nil, color: UIColor? = nil) {
        attributedText = AttributedText(string: text, font: font, color: color)
    }
}

public extension ImageNode {
    /// An image node showing `image`.
    nonisolated convenience init(image: UIImage?) {
        self.init()
        self.image = image
    }
}

public extension ControlNode {
    /// Calls `handler` on the main actor when the control is tapped (`.touchUpInside`; on tvOS,
    /// `.primaryActionTriggered`). Returns the token for `remove(token:)`.
    @discardableResult
    nonisolated func onTap(handler: @escaping @MainActor @Sendable (ControlNode) -> Void) -> ControlActionToken {
        #if os(tvOS)
            let event: ControlNode.Event = .primaryActionTriggered
        #else
            let event: ControlNode.Event = .touchUpInside
        #endif
        return add(events: event) { sender, _ in handler(sender) }
    }
}

public extension ButtonNode {
    /// A button with a title for the normal state and, optionally, a tap handler.
    nonisolated convenience init(
        title: String,
        font: UIFont? = nil,
        color: UIColor? = nil,
        action: (@MainActor @Sendable (ButtonNode) -> Void)? = nil
    ) {
        self.init()
        set(title: title, font: font, color: color, state: .normal)
        if let action {
            onTap { sender in
                if let button = sender as? ButtonNode {
                    action(button)
                }
            }
        }
    }
}
