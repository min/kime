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

public extension TextNode {
    /// Creates a plain text node. A text style follows changes to the preferred content size.
    nonisolated convenience init(_ text: String, font: UIFont.TextStyle? = nil, color: UIColor? = nil) {
        self.init()
        self.text = text
        if let font { self.font(font) }
        if let color { foregroundColor(color) }
    }

    nonisolated convenience init(_ text: AttributedString) {
        self.init(swiftAttributedString: text)
    }

    /// Replacing plain text retains the first run's attributes. Use attributedText for mixed styles.
    nonisolated var text: String {
        get { attributedText?.string ?? "" }
        set { editPlainText { text, _ in text = newValue } }
    }

    /// Applies a Dynamic Type style to the full string.
    @discardableResult nonisolated func font(_ style: UIFont.TextStyle) -> Self {
        let font = UIFont.preferredFont(forTextStyle: style, compatibleWith: traitCollection.uiTraitCollection)
        editPlainText { _, attributes in
            attributes.font = font
            attributes.style = style
        }
        return self
    }

    @discardableResult nonisolated func font(_ font: UIFont) -> Self {
        editPlainText { _, attributes in
            attributes.font = font
            attributes.style = nil
        }
        return self
    }

    @discardableResult nonisolated func foregroundColor(_ color: UIColor) -> Self {
        editPlainText { _, attributes in attributes.color = color }
        return self
    }

    @discardableResult nonisolated func lineLimit(_ limit: Int) -> Self {
        lineLimit = limit
        return self
    }
}

public extension AsyncImageNode {
    nonisolated convenience init(url: URL?, placeholder: UIImage? = nil) {
        self.init()
        defaultImage = placeholder
        self.url = url
    }

    @discardableResult nonisolated func placeholder(_ image: UIImage?) -> Self {
        defaultImage = image
        return self
    }
}

public extension ButtonNode {
    nonisolated convenience init(_ title: String, action: (@MainActor @Sendable () -> Void)? = nil) {
        self.init(title: title)
        if let action { onTap { _ in action() } }
    }

    nonisolated func setTitle(_ title: String, for state: UIControl.State = .normal) {
        set(title: title, state: state)
    }

    nonisolated func setImage(_ image: UIImage?, for state: UIControl.State = .normal) {
        set(image: image, state: state)
    }
}
