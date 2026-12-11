import KimeCore
import KimeDisplay
import KimeLayout
import KimeText
import Synchronization
import UIKit

/// The keyboard and input traits of an editable text node, held until its text view exists.
public struct TextInputTraits: Sendable, Hashable {
    public var autocapitalizationType: UITextAutocapitalizationType = .sentences
    public var autocorrectionType: UITextAutocorrectionType = .default
    public var spellCheckingType: UITextSpellCheckingType = .default
    public var keyboardType: UIKeyboardType = .default
    public var keyboardAppearance: UIKeyboardAppearance = .default
    public var returnKeyType: UIReturnKeyType = .default
    public var enablesReturnKeyAutomatically = false
    public var isSecureTextEntry = false

    public init() {}
}

/// A node that supports text editing through a `UITextView`, with a placeholder. Never layer-backed.
open class EditableTextNode: Node {
    // MARK: - Stored state

    struct State: Sendable {
        var shouldBeginEditing: (@MainActor @Sendable (EditableTextNode) -> Bool)?
        var onBeginEditing: (@MainActor @Sendable (EditableTextNode) -> Void)?
        var shouldChangeText: (@MainActor @Sendable (EditableTextNode, NSRange, String) -> Bool)?
        var onSelectionChange: (@MainActor @Sendable (EditableTextNode, NSRange, NSRange, Bool) -> Void)?
        var onTextChange: (@MainActor @Sendable (EditableTextNode) -> Void)?
        var onEndEditing: (@MainActor @Sendable (EditableTextNode) -> Void)?
        var textInputTraits = TextInputTraits()
        /// Typing attributes carried as the attributes of a one-character string.
        var typingAttributes: AttributedText?
        var textContainerInset: UIEdgeInsets = .zero
        var lineLimit = 0
        var isScrollEnabled = true
        var isDisplayingPlaceholder = true
        var selectedRange = NSRange(location: 0, length: 0)
        var textSnapshot: AttributedText?
        var placeholderSnapshot: AttributedText?
        /// Whether `didLoad()` created the text views. From then on UIKit owns both stacks on main.
        var hasTextViews = false
        var isPreservingSelection = false
        var selectionChangedForEditedText = false
        var textChangeHandlerEnqueued = false
        var previousSelectedRange = NSRange(location: 0, length: 0)
    }

    nonisolated let editableStorage = Mutex(State())
    nonisolated package let textKitComponents: TextKitComponents
    nonisolated package let placeholderTextKitComponents: TextKitComponents
    nonisolated let wordKerner = TextNodeWordKerner()
    var textViewDelegateProxy: TextViewDelegateProxy?

    // MARK: - Initialisation

    nonisolated public override init() {
        textKitComponents = TextKitComponents(attributedSeedString: nil, textContainerSize: .zero)
        placeholderTextKitComponents = TextKitComponents(attributedSeedString: nil, textContainerSize: .zero)
        super.init()
        configureComponents()
    }

    nonisolated package init(textKitComponents: TextKitComponents, placeholderTextKitComponents: TextKitComponents) {
        self.textKitComponents = textKitComponents
        self.placeholderTextKitComponents = placeholderTextKitComponents
        super.init()
        configureComponents()
    }

    nonisolated private func configureComponents() {
        let wordKerner = wordKerner
        let text = textKitComponents.withLockedComponents { layoutManager, textStorage, _ in
            layoutManager.delegate = wordKerner
            return AttributedText(attributedString: textStorage)
        }
        let placeholder = placeholderTextKitComponents.withLockedComponents { layoutManager, textStorage, _ in
            layoutManager.delegate = wordKerner
            return AttributedText(attributedString: textStorage)
        }
        editableStorage.withLock {
            $0.textSnapshot = text
            $0.placeholderSnapshot = placeholder
        }
    }

    // MARK: - Configuration

    nonisolated public var shouldBeginEditing: (@MainActor @Sendable (EditableTextNode) -> Bool)? {
        get { editableStorage.withLock { $0.shouldBeginEditing } }
        set { editableStorage.withLock { $0.shouldBeginEditing = newValue } }
    }

    nonisolated public var onBeginEditing: (@MainActor @Sendable (EditableTextNode) -> Void)? {
        get { editableStorage.withLock { $0.onBeginEditing } }
        set { editableStorage.withLock { $0.onBeginEditing = newValue } }
    }

    nonisolated public var shouldChangeText: (@MainActor @Sendable (EditableTextNode, NSRange, String) -> Bool)? {
        get { editableStorage.withLock { $0.shouldChangeText } }
        set { editableStorage.withLock { $0.shouldChangeText = newValue } }
    }

    nonisolated public var onSelectionChange: (@MainActor @Sendable (EditableTextNode, NSRange, NSRange, Bool)
        -> Void)? {
        get { editableStorage.withLock { $0.onSelectionChange } }
        set { editableStorage.withLock { $0.onSelectionChange = newValue } }
    }

    nonisolated public var onTextChange: (@MainActor @Sendable (EditableTextNode) -> Void)? {
        get { editableStorage.withLock { $0.onTextChange } }
        set { editableStorage.withLock { $0.onTextChange = newValue } }
    }

    nonisolated public var onEndEditing: (@MainActor @Sendable (EditableTextNode) -> Void)? {
        get { editableStorage.withLock { $0.onEndEditing } }
        set { editableStorage.withLock { $0.onEndEditing = newValue } }
    }

    nonisolated public var isScrollEnabled: Bool {
        get { editableStorage.withLock { $0.isScrollEnabled } }
        set {
            editableStorage.withLock { $0.isScrollEnabled = newValue }
            updateTextViews { textView, _ in textView?.isScrollEnabled = newValue }
        }
    }

    @MainActor public var textView: UITextView {
        _ = view
        guard let textView = textKitComponents.textView else {
            preconditionFailure("The UITextView must be created in EditableTextNode.didLoad()")
        }
        return textView
    }

    nonisolated public var typingAttributes: [NSAttributedString.Key: Any]? {
        get {
            guard let carrier = editableStorage.withLock({ $0.typingAttributes }),
                  carrier.length > 0 else { return nil }
            return carrier.attributedString.attributes(at: 0, effectiveRange: nil)
        }
        set {
            let carrier = newValue.map { AttributedText(string: " ", attributes: $0) }
            let changed = editableStorage.withLock { state in
                guard state.typingAttributes != carrier else { return false }
                state.typingAttributes = carrier
                return true
            }
            guard changed else { return }
            updateTextViews { textView, _ in textView?.typingAttributes = Self.attributes(of: carrier) }
        }
    }

    nonisolated public var selectedRange: NSRange {
        get { editableStorage.withLock { $0.selectedRange } }
        set {
            editableStorage.withLock { $0.selectedRange = newValue }
            updateTextViews { textView, _ in textView?.selectedRange = newValue }
        }
    }

    nonisolated public var isDisplayingPlaceholder: Bool {
        editableStorage.withLock { $0.isDisplayingPlaceholder }
    }

    nonisolated public var attributedPlaceholderText: AttributedText? {
        get {
            let (hasTextViews, snapshot) = editableStorage.withLock { ($0.hasTextViews, $0.placeholderSnapshot) }
            if hasTextViews {
                return snapshot
            }
            return placeholderTextKitComponents
                .withLockedComponents { _, textStorage, _ in AttributedText(attributedString: textStorage) }
        }
        set {
            let text = newValue ?? .empty
            let (changed, hasTextViews) = editableStorage.withLock { state -> (Bool, Bool) in
                guard state.placeholderSnapshot != text else { return (false, state.hasTextViews) }
                state.placeholderSnapshot = text
                return (true, state.hasTextViews)
            }
            guard changed else { return }
            if hasTextViews {
                updateTextViews { textView, placeholderView in
                    placeholderView?.textStorage.setAttributedString(text.attributedString)
                    textView?.accessibilityHint = newValue?.string
                }
            } else {
                placeholderTextKitComponents.withLockedComponents { _, textStorage, _ in
                    textStorage.setAttributedString(text.attributedString)
                }
            }
            setNeedsLayout()
        }
    }

    /// The typed text; nil while the placeholder is displayed. Setting it does not notify the delegate.
    nonisolated public var attributedText: AttributedText? {
        get {
            let (isDisplayingPlaceholder, hasTextViews, snapshot) = editableStorage.withLock {
                ($0.isDisplayingPlaceholder, $0.hasTextViews, $0.textSnapshot)
            }
            if isDisplayingPlaceholder {
                return nil
            }
            if hasTextViews {
                return snapshot
            }
            return textKitComponents
                .withLockedComponents { _, textStorage, _ in AttributedText(attributedString: textStorage) }
        }
        set {
            if editableStorage.withLock({ $0.hasTextViews }) {
                if MainThread.isCurrent {
                    MainActor.assumeIsolated { setTextViewText(newValue) }
                } else {
                    let display = newValue ?? .empty
                    editableStorage.withLock {
                        $0.textSnapshot = display
                        $0.isDisplayingPlaceholder = display.length == 0
                    }
                    setNeedsLayout()
                    MainThread.perform { self.setTextViewText(newValue) }
                }
                return
            }

            let display = newValue ?? .empty
            let changed = textKitComponents.withLockedComponents { _, textStorage, _ in
                guard AttributedText(attributedString: textStorage) != display else { return false }
                textStorage.setAttributedString(display.attributedString)
                return true
            }
            guard changed else { return }
            editableStorage.withLock {
                $0.textSnapshot = display
                $0.isDisplayingPlaceholder = display.length == 0
            }
            setNeedsLayout()
        }
    }

    @MainActor public var textInputMode: UITextInputMode? {
        textKitComponents.textView?.textInputMode
    }

    nonisolated public var textContainerInset: UIEdgeInsets {
        get { editableStorage.withLock { $0.textContainerInset } }
        set {
            editableStorage.withLock { $0.textContainerInset = newValue }
            updateTextViews { textView, placeholderView in
                textView?.textContainerInset = newValue
                placeholderView?.textContainerInset = newValue
            }
        }
    }

    nonisolated public var lineLimit: Int {
        get { editableStorage.withLock { $0.lineLimit } }
        set {
            editableStorage.withLock { $0.lineLimit = newValue }
            setNeedsLayout()
        }
    }

    @MainActor public func frame(range: NSRange) -> CGRect {
        let textView = textView
        let layoutManager = textView.layoutManager
        let textContainer = textView.textContainer
        guard range.location >= 0, NSMaxRange(range) <= textView.textStorage.length else {
            assertionFailure("Invalid range \(range)")
            return .zero
        }
        layoutManager.ensureLayout(for: textContainer)
        let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let textRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
        return textView.convert(textRect, to: view)
    }

    // MARK: - Text input traits

    nonisolated public var textInputTraits: TextInputTraits {
        get {
            let (hasTextViews, stored) = editableStorage.withLock { ($0.hasTextViews, $0.textInputTraits) }
            guard hasTextViews, MainThread.isCurrent else { return stored }
            return MainActor.assumeIsolated {
                guard let textView = textKitComponents.textView else { return stored }
                return Self.traits(of: textView)
            }
        }
        set {
            editableStorage.withLock { $0.textInputTraits = newValue }
            updateTextViews { textView, _ in
                if let textView {
                    Self.apply(newValue, to: textView)
                }
            }
        }
    }

    nonisolated public var autocapitalizationType: UITextAutocapitalizationType {
        get { textInputTraits.autocapitalizationType }
        set { textInputTraits.autocapitalizationType = newValue }
    }

    nonisolated public var autocorrectionType: UITextAutocorrectionType {
        get { textInputTraits.autocorrectionType }
        set { textInputTraits.autocorrectionType = newValue }
    }

    nonisolated public var spellCheckingType: UITextSpellCheckingType {
        get { textInputTraits.spellCheckingType }
        set { textInputTraits.spellCheckingType = newValue }
    }

    nonisolated public var keyboardType: UIKeyboardType {
        get { textInputTraits.keyboardType }
        set { textInputTraits.keyboardType = newValue }
    }

    nonisolated public var keyboardAppearance: UIKeyboardAppearance {
        get { textInputTraits.keyboardAppearance }
        set { textInputTraits.keyboardAppearance = newValue }
    }

    nonisolated public var returnKeyType: UIReturnKeyType {
        get { textInputTraits.returnKeyType }
        set { textInputTraits.returnKeyType = newValue }
    }

    nonisolated public var enablesReturnKeyAutomatically: Bool {
        get { textInputTraits.enablesReturnKeyAutomatically }
        set { textInputTraits.enablesReturnKeyAutomatically = newValue }
    }

    nonisolated public var isSecureTextEntry: Bool {
        get { textInputTraits.isSecureTextEntry }
        set { textInputTraits.isSecureTextEntry = newValue }
    }

    // MARK: - Overrides

    @MainActor open override func didLoad() {
        super.didLoad()
        let state = editableStorage.withLock { state -> State in
            state.hasTextViews = true
            return state
        }

        let placeholderView = placeholderTextKitComponents.makeTextView(frame: .zero)
        placeholderView.isUserInteractionEnabled = false
        placeholderView.accessibilityElementsHidden = true
        configure(placeholderView, isEditableTextView: false, state: state)

        let textView = textKitComponents.makeTextView(frame: .zero)
        textView.isScrollEnabled = state.isScrollEnabled
        let proxy = TextViewDelegateProxy(node: self)
        textViewDelegateProxy = proxy
        textView.delegate = proxy
        #if !os(tvOS)
            textView.isEditable = true
        #endif
        textView.typingAttributes = Self.attributes(of: state.typingAttributes)
        textView.accessibilityHint = placeholderView.textStorage.string
        configure(textView, isEditableTextView: true, state: state)

        updateDisplayingPlaceholder()
    }

    nonisolated open override func size(fitting: CGSize) -> CGSize {
        let state = editableStorage.withLock { $0 }
        let inset = state.textContainerInset
        let maximumLines = state.lineLimit
        let textSize: CGSize
        if state.hasTextViews {
            let text = (state.isDisplayingPlaceholder ? state.placeholderSnapshot : state.textSnapshot) ?? .empty
            textSize = EditableTextSizing.size(
                of: text,
                constrainedWidth: fitting.width,
                maximumNumberOfLines: maximumLines,
                wordKerner: wordKerner
            )
        } else {
            let components = state.isDisplayingPlaceholder ? placeholderTextKitComponents : textKitComponents
            textSize = maximumLines > 0
                ? components.size(forConstrainedWidth: fitting.width, maximumNumberOfLines: maximumLines)
                : components.size(forConstrainedWidth: fitting.width)
        }
        let width = (textSize.width + inset.left + inset.right).rounded(.up)
        let height = (textSize.height + inset.top + inset.bottom).rounded(.up)
        return CGSize(width: min(width, fitting.width), height: min(height, fitting.height))
    }

    @MainActor open override func layout() {
        super.layout()
        guard let textView = textKitComponents.textView else { return }
        textView.frame = bounds
        placeholderTextKitComponents.textView?.frame = bounds
        textView.layoutManager.invalidateLayout(
            forCharacterRange: NSRange(location: 0, length: textView.textStorage.length),
            actualCharacterRange: nil
        )
        textView.setContentOffset(.zero, animated: false)
    }

    nonisolated open override var backgroundColor: UIColor? {
        get { super.backgroundColor }
        set {
            super.backgroundColor = newValue
            let isDisplayingPlaceholder = isDisplayingPlaceholder
            updateTextViews { textView, placeholderView in
                if !isDisplayingPlaceholder {
                    textView?.backgroundColor = newValue
                }
                placeholderView?.backgroundColor = newValue
            }
        }
    }

    nonisolated open override var isLayerBacked: Bool {
        get { super.isLayerBacked }
        set {
            assert(
                !newValue,
                "Cannot set isLayerBacked on EditableTextNode: it must be view-backed so touches reach its UITextView"
            )
            super.isLayerBacked = newValue
        }
    }

    nonisolated open override var supportsLayerBacking: Bool {
        false
    }

    @MainActor open override var isFirstResponder: Bool {
        textKitComponents.textView?.isFirstResponder ?? false
    }

    @MainActor open override var canBecomeFirstResponder: Bool {
        textKitComponents.textView?.canBecomeFirstResponder ?? false
    }

    @MainActor open override func becomeFirstResponder() -> Bool {
        textKitComponents.textView?.becomeFirstResponder() ?? false
    }

    @MainActor open override var canResignFirstResponder: Bool {
        textKitComponents.textView?.canResignFirstResponder ?? false
    }

    @MainActor open override func resignFirstResponder() -> Bool {
        textKitComponents.textView?.resignFirstResponder() ?? false
    }

    nonisolated open override var defaultAccessibilityLabel: String? {
        let (isDisplayingPlaceholder, text, placeholder) = editableStorage.withLock {
            ($0.isDisplayingPlaceholder, $0.textSnapshot, $0.placeholderSnapshot)
        }
        return isDisplayingPlaceholder ? placeholder?.string : text?.string
    }

    // MARK: - Internal (UITextViewDelegate handling, on main)

    @MainActor func textViewDidChangeSelection(_ textView: UITextView) {
        let toSelectedRange = textView.selectedRange
        let (typingAttributes, isPreservingSelection) = editableStorage.withLock { state in
            state.selectedRange = toSelectedRange
            return (state.typingAttributes, state.isPreservingSelection)
        }
        textView.typingAttributes = Self.attributes(of: typingAttributes)
        guard !isPreservingSelection else { return }

        let fromSelectedRange = editableStorage.withLock { state in
            state.selectionChangedForEditedText = false
            let from = state.previousSelectedRange
            state.previousSelectedRange = toSelectedRange
            return from
        }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let dueToEditing = self.editableStorage.withLock { $0.selectionChangedForEditedText }
                self.onSelectionChange?(self, fromSelectedRange, toSelectedRange, dueToEditing)
            }
        }
    }

    @MainActor func textViewDidChange(_ textView: UITextView) {
        let text = AttributedText(attributedString: textView.attributedText ?? NSAttributedString())
        let shouldEnqueue = editableStorage.withLock { state -> Bool in
            state.textSnapshot = text
            state.selectionChangedForEditedText = true
            guard !state.textChangeHandlerEnqueued else { return false }
            state.textChangeHandlerEnqueued = true
            return true
        }
        updateDisplayingPlaceholder()
        invalidateLayout()
        guard shouldEnqueue else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.editableStorage.withLock { $0.textChangeHandlerEnqueued = false }
                self.onTextChange?(self)
            }
        }
    }

    @MainActor func updateDisplayingPlaceholder() {
        let isDisplayingPlaceholder = editableStorage.withLock { state in
            state.isDisplayingPlaceholder = (state.textSnapshot?.length ?? 0) == 0
            return state.isDisplayingPlaceholder
        }
        placeholderTextKitComponents.textView?.isHidden = !isDisplayingPlaceholder
        guard let textView = textKitComponents.textView else { return }
        textView.isOpaque = isDisplayingPlaceholder ? false : isOpaque
        textView.backgroundColor = isDisplayingPlaceholder ? nil : backgroundColor
    }

    // MARK: - Helpers

    @MainActor func setTextViewText(_ text: AttributedText?) {
        guard let textView = textKitComponents.textView else { return }
        let display = text ?? .empty
        if AttributedText(attributedString: textView.attributedText ?? NSAttributedString()) == display {
            editableStorage.withLock { $0.textSnapshot = display }
            updateDisplayingPlaceholder()
            return
        }
        let selectedRange = textView.selectedRange
        let preserveSelectedRange = selectedRange.location != textView.textStorage.length
        textView.attributedText = display.attributedString
        editableStorage.withLock { $0.textSnapshot = display }
        setNeedsLayout()
        updateDisplayingPlaceholder()
        if preserveSelectedRange {
            editableStorage.withLock { $0.isPreservingSelection = true }
            textView.selectedRange = selectedRange
            editableStorage.withLock { $0.isPreservingSelection = false }
        }
    }

    @MainActor func configure(_ textView: UITextView, isEditableTextView: Bool, state: State) {
        let transparent = isEditableTextView && state.isDisplayingPlaceholder
        textView.backgroundColor = transparent ? nil : backgroundColor
        textView.isOpaque = transparent ? false : isOpaque
        textView.textContainerInset = state.textContainerInset
        Self.apply(state.textInputTraits, to: textView)
        view.addSubview(textView)
    }

    nonisolated func updateTextViews(_ body: @escaping @MainActor @Sendable (
        _ textView: UITextView?,
        _ placeholderView: UITextView?
    ) -> Void) {
        guard editableStorage.withLock({ $0.hasTextViews }) else { return }
        let textKitComponents = textKitComponents
        let placeholderTextKitComponents = placeholderTextKitComponents
        MainThread.perform {
            body(textKitComponents.textView, placeholderTextKitComponents.textView)
        }
    }

    nonisolated static func attributes(of carrier: AttributedText?) -> [NSAttributedString.Key: Any] {
        guard let carrier, carrier.length > 0 else { return [:] }
        return carrier.attributedString.attributes(at: 0, effectiveRange: nil)
    }

    @MainActor static func apply(_ traits: TextInputTraits, to textView: UITextView) {
        textView.autocapitalizationType = traits.autocapitalizationType
        textView.autocorrectionType = traits.autocorrectionType
        textView.spellCheckingType = traits.spellCheckingType
        textView.keyboardType = traits.keyboardType
        textView.keyboardAppearance = traits.keyboardAppearance
        textView.returnKeyType = traits.returnKeyType
        textView.enablesReturnKeyAutomatically = traits.enablesReturnKeyAutomatically
        textView.isSecureTextEntry = traits.isSecureTextEntry
    }

    @MainActor static func traits(of textView: UITextView) -> TextInputTraits {
        var traits = TextInputTraits()
        traits.autocapitalizationType = textView.autocapitalizationType
        traits.autocorrectionType = textView.autocorrectionType
        traits.spellCheckingType = textView.spellCheckingType
        traits.keyboardType = textView.keyboardType
        traits.keyboardAppearance = textView.keyboardAppearance
        traits.returnKeyType = textView.returnKeyType
        traits.enablesReturnKeyAutomatically = textView.enablesReturnKeyAutomatically
        traits.isSecureTextEntry = textView.isSecureTextEntry
        return traits
    }
}

/// Sizes a copy of an editable text node's text off main once UIKit owns its stack.
enum EditableTextSizing {
    static func size(
        of text: AttributedText,
        constrainedWidth: CGFloat,
        maximumNumberOfLines: Int,
        wordKerner: TextNodeWordKerner
    ) -> CGSize {
        let layoutManager = NSLayoutManager()
        layoutManager.delegate = wordKerner
        let textStorage = NSTextStorage(attributedString: text.attributedString)
        textStorage.addLayoutManager(layoutManager)
        let textContainer = NSTextContainer(size: CGSize(width: constrainedWidth, height: .greatestFiniteMagnitude))
        textContainer.lineFragmentPadding = 0
        layoutManager.addTextContainer(textContainer)
        layoutManager.ensureLayout(for: textContainer)
        let usedRect = layoutManager.usedRect(for: textContainer)
        guard maximumNumberOfLines > 0 else { return usedRect.size }

        let glyphRange = layoutManager.glyphRange(for: textContainer)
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
        return CGSize(width: usedRect.width, height: max(height, rect.origin.y + rect.size.height).rounded(.up))
    }
}

/// Forwards `UITextViewDelegate` callbacks to its editable text node.
@MainActor final class TextViewDelegateProxy: NSObject, UITextViewDelegate {
    weak var node: EditableTextNode?

    init(node: EditableTextNode) {
        self.node = node
    }

    func textViewShouldBeginEditing(_ textView: UITextView) -> Bool {
        guard let node else { return true }
        return node.shouldBeginEditing?(node) ?? true
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        if let node {
            node.onBeginEditing?(node)
        }
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard let node else { return true }
        return node.shouldChangeText?(node, range, text) ?? true
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        node?.textViewDidChangeSelection(textView)
    }

    func textViewDidChange(_ textView: UITextView) {
        node?.textViewDidChange(textView)
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        if let node {
            node.onEndEditing?(node)
        }
    }
}
