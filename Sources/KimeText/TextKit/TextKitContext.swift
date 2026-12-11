import Synchronization
import UIKit

// Upstream: TextKit/ASTextKitContext.h/.mm

/// The TextKit stack used to lay out one string: layout manager, text storage and text container.
struct TextKitStack {
    var layoutManager: NSLayoutManager
    var textStorage: NSTextStorage
    var textContainer: NSTextContainer
}

/// Thread-safe owner of a TextKit-1 component stack.
///
/// TextKit objects are not thread-safe, even for reads. The context is their sole owner and every
/// access goes through `withLockedComponents`, which serialises it with the context's lock.
/// Creating the stack takes a process-wide lock as well, because concurrent TextKit initialisation
/// crashes (rdar://18448377).
package final class TextKitContext: Sendable {
    private let stack: Mutex<TextKitStack>

    /// Held while any context creates its TextKit stack.
    private static let initializationLock = Mutex<Void>(())

    /// Builds the stack: a `TextKitLayoutManager` not using font leading, a text storage holding
    /// `attributedString` (with `tintColor` as foreground color when the string's first character
    /// has none), and a container of `constrainedSize` with zero line fragment padding.
    package init(
        attributedString: AttributedText?,
        tintColor: UIColor?,
        lineBreakMode: NSLineBreakMode,
        maximumNumberOfLines: Int,
        exclusionPaths: [TextPath],
        constrainedSize: CGSize
    ) {
        let stack = Self.initializationLock.withLock { _ -> TextKitStack in
            let textStorage = NSTextStorage()
            let layoutManager = TextKitLayoutManager()
            layoutManager.usesFontLeading = false
            textStorage.addLayoutManager(layoutManager)

            // Setting the string after adding the layout manager (rather than initialising the text
            // storage with it) fixes CJK layout issues (facebook/AsyncDisplayKit#2894).
            if let attributedString = attributedString?.attributedString, attributedString.length > 0 {
                textStorage.setAttributedString(attributedString)
                // Apply the tint color when the string defines no foreground color.
                let fullRange = NSRange(location: 0, length: attributedString.length)
                if attributedString.attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil, let tintColor {
                    textStorage.addAttributes([.foregroundColor: tintColor], range: fullRange)
                }
            }

            let textContainer = NSTextContainer(size: constrainedSize)
            // Lay the text out up to the very edges of the container.
            textContainer.lineFragmentPadding = 0
            textContainer.lineBreakMode = lineBreakMode
            textContainer.maximumNumberOfLines = maximumNumberOfLines
            textContainer.exclusionPaths = exclusionPaths.map { UIBezierPath(cgPath: $0.cgPath) }
            layoutManager.addTextContainer(textContainer)
            return TextKitStack(layoutManager: layoutManager, textStorage: textStorage, textContainer: textContainer)
        }
        self.stack = Mutex(stack)
    }

    /// Runs `body` with exclusive access to the TextKit components.
    ///
    /// `body` must not call out to client code (deadlock risk) and must not let the components
    /// escape.
    package func withLockedComponents<Result: Sendable, Failure: Error>(
        _ body: (
            _ layoutManager: NSLayoutManager,
            _ textStorage: NSTextStorage,
            _ textContainer: NSTextContainer
        ) throws(Failure) -> Result
    ) throws(Failure) -> Result {
        try stack.withLock { stack throws(Failure) -> Result in
            try body(stack.layoutManager, stack.textStorage, stack.textContainer)
        }
    }
}
