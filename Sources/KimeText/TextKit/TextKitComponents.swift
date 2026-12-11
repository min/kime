import Synchronization
import UIKit

/// A connected TextKit stack and optionally the `UITextView` displaying it.
package final class TextKitComponents: Sendable {
    private let stack: Mutex<TextKitStack>
    private let textViewStorage = Mutex<TextKitComponentsTextView?>(nil)

    package convenience init(attributedSeedString: AttributedText?, textContainerSize: CGSize) {
        let textStorage = attributedSeedString
            .map { NSTextStorage(attributedString: $0.attributedString) } ?? NSTextStorage()
        self.init(textStorage: textStorage, textContainerSize: textContainerSize, layoutManager: NSLayoutManager())
    }

    package init(
        textStorage: sending NSTextStorage,
        textContainerSize: CGSize,
        layoutManager: sending NSLayoutManager
    ) {
        textStorage.addLayoutManager(layoutManager)
        let textContainer = NSTextContainer(size: textContainerSize)
        textContainer.lineFragmentPadding = 0
        layoutManager.addTextContainer(textContainer)
        stack = Mutex(TextKitStack(
            layoutManager: layoutManager,
            textStorage: textStorage,
            textContainer: textContainer
        ))
    }

    @MainActor package var textView: TextKitComponentsTextView? {
        get { textViewStorage.withLock { $0 } }
        set { textViewStorage.withLock { $0 = newValue } }
    }

    @MainActor package func makeTextView(frame: CGRect) -> TextKitComponentsTextView {
        let handoff = stack.withLock { TextContainerHandoff(textContainer: $0.textContainer) }
        let textView = TextKitComponentsTextView(frame: frame, textContainer: handoff.textContainer)
        self.textView = textView
        return textView
    }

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

    package func size(forConstrainedWidth constrainedWidth: CGFloat) -> CGSize {
        let textViewWidth = textViewStorage.withLock { $0?.threadSafeBounds.width } ?? 0
        if textViewWidth == constrainedWidth {
            return withLockedComponents { layoutManager, _, textContainer in
                layoutManager.ensureLayout(for: textContainer)
                return layoutManager.usedRect(for: textContainer).size
            }
        }
        let sizing = TemporaryStack(string: textSnapshot(), constrainedWidth: constrainedWidth)
        return sizing.layoutManager.usedRect(for: sizing.textContainer).size
    }

    package func size(forConstrainedWidth constrainedWidth: CGFloat, maximumNumberOfLines: Int) -> CGSize {
        guard maximumNumberOfLines != 0 else { return size(forConstrainedWidth: constrainedWidth) }
        let sizing = TemporaryStack(string: textSnapshot(), constrainedWidth: constrainedWidth)
        let layoutManager = sizing.layoutManager
        let width = layoutManager.usedRect(for: sizing.textContainer).width

        let glyphRange = layoutManager.glyphRange(for: sizing.textContainer)
        var lineRange = NSRange(location: 0, length: 0)
        var rect = CGRect.zero
        var height: CGFloat = 0
        var lastOriginY: CGFloat = -1
        var numberOfLines = 0
        while lineRange.location < NSMaxRange(glyphRange) {
            rect = layoutManager.lineFragmentRect(forGlyphAt: lineRange.location, effectiveRange: &lineRange)
            if rect.minY > lastOriginY {
                numberOfLines += 1
                if numberOfLines == maximumNumberOfLines {
                    height = rect.maxY
                    break
                }
            }
            lastOriginY = rect.minY
            lineRange.location = max(NSMaxRange(lineRange), lineRange.location + 1)
        }
        return CGSize(width: width, height: max(height, rect.maxY).rounded(.up))
    }

    private func textSnapshot() -> AttributedText {
        withLockedComponents { _, textStorage, _ in AttributedText(attributedString: textStorage) }
    }
}

private struct TextContainerHandoff: @unchecked Sendable {
    let textContainer: NSTextContainer
}

private struct TemporaryStack {
    let layoutManager = NSLayoutManager()
    let textContainer: NSTextContainer
    let textStorage: NSTextStorage

    init(string: AttributedText, constrainedWidth: CGFloat) {
        textStorage = NSTextStorage(attributedString: string.attributedString)
        textStorage.addLayoutManager(layoutManager)
        textContainer = NSTextContainer(size: CGSize(width: constrainedWidth, height: .greatestFiniteMagnitude))
        textContainer.lineFragmentPadding = 0
        layoutManager.addTextContainer(textContainer)
        layoutManager.ensureLayout(for: textContainer)
    }
}

package final class TextKitComponentsTextView: UITextView {
    private let threadSafeBoundsStorage = Mutex<CGRect>(.zero)
    private var isDeallocating = false

    package override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        threadSafeBoundsStorage.withLock { $0 = bounds }
    }

    @available(*, unavailable) package required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    isolated deinit { isDeallocating = true }

    package nonisolated var threadSafeBounds: CGRect {
        threadSafeBoundsStorage.withLock { $0 }
    }

    package override var frame: CGRect {
        didSet { threadSafeBoundsStorage.withLock { $0 = bounds } }
    }

    package override var bounds: CGRect {
        didSet { threadSafeBoundsStorage.withLock { $0 = bounds } }
    }

    package override var contentOffset: CGPoint {
        get { super.contentOffset }
        set {
            guard !isDeallocating else { return }
            super.contentOffset = newValue
        }
    }
}
