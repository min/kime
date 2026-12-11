#if !os(tvOS)
    import KimeDisplay
    import KimeNodes
    import UIKit

    final class MarkdownTextPosition: UITextPosition {
        let offset: Int
        init(offset: Int) {
            self.offset = offset; super.init()
        }

        override var description: String {
            "MarkdownTextPosition(\(offset))"
        }
    }

    final class MarkdownTextRange: UITextRange {
        let range: NSRange
        init(range: NSRange) {
            self.range = range; super.init()
        }

        convenience init(from lower: Int, to upper: Int) {
            self.init(range: NSRange(location: min(lower, upper), length: abs(upper - lower)))
        }

        override var start: UITextPosition {
            MarkdownTextPosition(offset: range.location)
        }

        override var end: UITextPosition {
            MarkdownTextPosition(offset: NSMaxRange(range))
        }

        override var isEmpty: Bool {
            range.length == 0
        }

        override var description: String {
            "MarkdownTextRange(\(range.location), \(range.length))"
        }
    }

    final class MarkdownTextSelectionRect: UITextSelectionRect {
        private let value: MarkdownSelectionController.SelectionRect
        init(_ value: MarkdownSelectionController.SelectionRect) {
            self.value = value; super.init()
        }

        override var rect: CGRect {
            value.rect
        }

        override var writingDirection: NSWritingDirection {
            .natural
        }

        override var containsStart: Bool {
            value.containsStart
        }

        override var containsEnd: Bool {
            value.containsEnd
        }

        override var isVertical: Bool {
            false
        }
    }

    /// Read-only `UITextInput` overlay that provides system text selection over a `MarkdownSelectionHost`.
    final class MarkdownTextInputView: UIView, UITextInput, UITextInteractionDelegate {
        let controller: MarkdownSelectionController
        let textInteraction = UITextInteraction(for: .nonEditable)
        var onCopy: (String) -> Void = { UIPasteboard.general.string = $0 }
        var shouldBeginInteraction: (CGPoint) -> Bool = { _ in true }
        weak var hostView: UIView?
        weak var inputDelegate: (any UITextInputDelegate)?
        var markedTextStyle: [NSAttributedString.Key: Any]?
        lazy var tokenizer: any UITextInputTokenizer = UITextInputStringTokenizer(textInput: self)

        init(controller: MarkdownSelectionController) {
            self.controller = controller
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            isOpaque = false
            isAccessibilityElement = false
            accessibilityElementsHidden = true
            textInteraction.textInput = self
            textInteraction.delegate = self
        }

        @available(*, unavailable) required init?(coder: NSCoder) {
            fatalError("MarkdownTextInputView does not support NSCoding")
        }

        func install(in hostView: UIView) {
            self.hostView = hostView
            if superview !== hostView {
                hostView.addSubview(self)
            }
            frame = .zero
            guard textInteraction.view !== hostView else { return }
            textInteraction.view?.removeInteraction(textInteraction)
            hostView.addInteraction(textInteraction)
        }

        func uninstall() {
            if isFirstResponder {
                resignFirstResponder()
            }
            textInteraction.view?.removeInteraction(textInteraction)
            removeFromSuperview()
        }

        func hostDidLayout() {
            guard let hostView, controller.isActive else { return }
            let subviews = hostView.subviews
            guard let firstSystemView = subviews.firstIndex(where: { $0.node == nil && $0 !== self }),
                  subviews[firstSystemView...].contains(where: { $0.node != nil }) else { return }
            for subview in subviews where subview.node == nil && subview !== self {
                hostView.bringSubviewToFront(subview)
            }
        }

        private var selectionDisplay: UITextSelectionDisplayInteraction? {
            hostView?.interactions.lazy.compactMap { $0 as? UITextSelectionDisplayInteraction }.first
        }

        func select(_ range: NSRange?) {
            inputDelegate?.selectionWillChange(self)
            controller.select(range)
            inputDelegate?.selectionDidChange(self)
            if controller.selectedRange != nil, window != nil, !isFirstResponder {
                becomeFirstResponder()
            }
            refreshSelectionDisplay()
        }

        func refreshSelectionDisplay() {
            guard let display = selectionDisplay else { return }
            if controller.selectedRange != nil, isFirstResponder, !display.isActivated {
                display.isActivated = true
            }
            display.setNeedsSelectionUpdate()
        }

        override var canBecomeFirstResponder: Bool {
            true
        }

        var isEditable: Bool {
            false
        }

        var hasText: Bool {
            true
        }

        var markedTextRange: UITextRange? {
            nil
        }

        var beginningOfDocument: UITextPosition {
            MarkdownTextPosition(offset: 0)
        }

        var endOfDocument: UITextPosition {
            MarkdownTextPosition(offset: controller.index.length)
        }

        var textInputView: UIView {
            hostView ?? self
        }

        @discardableResult override func resignFirstResponder() -> Bool {
            let resigned = super.resignFirstResponder()
            guard resigned, controller.selectedRange != nil else { return resigned }
            controller.select(nil)
            selectionDisplay?.setNeedsSelectionUpdate()
            return resigned
        }

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            switch action {
            case #selector(copy(_:)): (controller.selectedRange?.length ?? 0) > 0
            case #selector(selectAll(_:)): canSelectAll
            case #selector(cut(_:)), #selector(paste(_:)), #selector(delete(_:)): false
            default: super.canPerformAction(action, withSender: sender)
            }
        }

        private var canSelectAll: Bool {
            if let selectedRange = controller.selectedRange {
                let length = controller.index.length
                return length > 0 && selectedRange != NSRange(location: 0, length: length)
            }
            guard !controller.hasIndex else { return controller.index.length > 0 }
            let segments = controller.host?.selectionBlocks().lazy.flatMap(\.segments).filter { $0.role == .content }
            return segments?.prefix(2).enumerated().contains {
                $0.offset == 1 || $0.element.target.text.length > 0
            } ?? false
        }

        override func copy(_ sender: Any?) {
            guard let text = controller.selectedText, !text.isEmpty else { return }
            onCopy(text)
        }

        override func selectAll(_ sender: Any?) {
            select(NSRange(location: 0, length: controller.index.length))
        }

        func interactionShouldBegin(_ interaction: UITextInteraction, at point: CGPoint) -> Bool {
            if let range = controller.selectedRange, range.length > 0,
               [range.location, NSMaxRange(range)].contains(where: {
                   controller.caretRect(at: $0)?.insetBy(dx: -24, dy: -16).contains(point) == true
               }) {
                return true
            }
            return shouldBeginInteraction(point)
        }

        func insertText(_ text: String) {}
        func deleteBackward() {}
        func replace(_ range: UITextRange, withText text: String) {}
        func setMarkedText(_ markedText: String?, selectedRange: NSRange) {}
        func unmarkText() {}
        func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}

        var selectedTextRange: UITextRange? {
            get { controller.selectedRange.map { MarkdownTextRange(range: $0) } }
            set { controller.select((newValue as? MarkdownTextRange)?.range, isUserInitiated: true) }
        }

        func text(in range: UITextRange) -> String? {
            (range as? MarkdownTextRange).map { controller.index.text(in: $0.range) }
        }

        func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
            guard let from = fromPosition as? MarkdownTextPosition,
                  let to = toPosition as? MarkdownTextPosition else { return nil }
            return MarkdownTextRange(from: from.offset, to: to.offset)
        }

        func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
            guard let position = position as? MarkdownTextPosition else { return nil }
            let target = position.offset + offset
            guard target >= 0, target <= controller.index.length else { return nil }
            return MarkdownTextPosition(offset: target)
        }

        func position(
            from position: UITextPosition,
            in direction: UITextLayoutDirection,
            offset: Int
        ) -> UITextPosition? {
            guard let pos = position as? MarkdownTextPosition else { return nil }
            switch direction {
            case .left, .right: return self.position(from: pos, offset: direction == .left ? -offset : offset)
            case .up, .down:
                let lines = direction == .up ? -offset : offset
                return controller.offset(from: pos.offset, lines: lines).map { MarkdownTextPosition(offset: $0) }
            @unknown default: return nil
            }
        }

        func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
            let lhs = (position as? MarkdownTextPosition)?.offset ?? 0
            let rhs = (other as? MarkdownTextPosition)?.offset ?? 0
            return lhs < rhs ? .orderedAscending : (lhs > rhs ? .orderedDescending : .orderedSame)
        }

        func offset(from: UITextPosition, to toPosition: UITextPosition) -> Int {
            ((toPosition as? MarkdownTextPosition)?.offset ?? 0) - ((from as? MarkdownTextPosition)?.offset ?? 0)
        }

        func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
            guard let range = range as? MarkdownTextRange else { return nil }
            return direction == .left || direction == .up ? range.start : range.end
        }

        func characterRange(byExtending position: UITextPosition, in direction: UITextLayoutDirection) -> UITextRange? {
            guard let position = position as? MarkdownTextPosition else { return nil }
            let backward = direction == .left || direction == .up
            return composedRange(at: position.offset, backward: backward)
        }

        func baseWritingDirection(
            for position: UITextPosition,
            in direction: UITextStorageDirection
        ) -> NSWritingDirection {
            .natural
        }

        func firstRect(for range: UITextRange) -> CGRect {
            (range as? MarkdownTextRange).flatMap { controller.firstRect(for: $0.range) } ?? .null
        }

        func caretRect(for position: UITextPosition) -> CGRect {
            (position as? MarkdownTextPosition).flatMap { controller.caretRect(at: $0.offset) } ?? .null
        }

        func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
            (range as? MarkdownTextRange)
                .map { controller.selectionRects(for: $0.range).map(MarkdownTextSelectionRect.init) } ?? []
        }

        func closestPosition(to point: CGPoint) -> UITextPosition? {
            controller.closestOffset(to: point).map(MarkdownTextPosition.init)
        }

        func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? {
            (range as? MarkdownTextRange)
                .flatMap { controller.closestOffset(to: point, within: $0.range) }
                .map(MarkdownTextPosition.init)
        }

        func characterRange(at point: CGPoint) -> UITextRange? {
            controller.closestOffset(to: point).map { composedRange(at: $0, backward: false, exact: true) }
        }

        private func composedRange(at rawOffset: Int, backward: Bool, exact: Bool = false) -> MarkdownTextRange {
            let string = controller.index.string as NSString
            let length = string.length
            let offset = min(max(rawOffset, 0), length)
            if backward {
                guard offset > 0 else { return MarkdownTextRange(from: 0, to: 0) }
                return MarkdownTextRange(
                    from: string.rangeOfComposedCharacterSequence(at: offset - 1).location,
                    to: offset
                )
            }
            guard offset < length else { return MarkdownTextRange(from: length, to: length) }
            let seq = string.rangeOfComposedCharacterSequence(at: offset)
            return exact ? MarkdownTextRange(range: seq) : MarkdownTextRange(from: offset, to: NSMaxRange(seq))
        }
    }
#endif
